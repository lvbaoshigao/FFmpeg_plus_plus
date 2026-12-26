"""Check the media handlers through the public FFI with real files and codecs."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile

from plugin_media_analysis_e2e import Backend, require


class MediaBackend(Backend):
    def __init__(self, library):
        self.warnings = {}
        super().__init__(library)

    def poll(self):
        value = super().poll()
        if value and value.get("type") == "audit":
            self.warnings[value["task_id"]] = value["warnings"]
        return value


def verify(args, backend, root):
    backend.call("paths", "set_paths", dict(ffmpeg=args.ffmpeg, ffprobe=args.ffprobe, temp_dir=str(root)))

    # Reject the whole update before changing the working FFmpeg path. Later
    # jobs must still run with the original tools after a malformed temp_dir.
    bad_paths = dict(action="set_paths", id="invalid-paths", params=dict(ffmpeg=str(root / "missing"), temp_dir=False))
    require(backend.lib.ffmpegpp_request(json.dumps(bad_paths).encode()) == -1, "bad paths accepted")
    require(not backend.response("invalid-paths")["success"], "bad paths succeeded")

    def video(path):
        info = subprocess.check_output([args.ffprobe, "-v", "error", "-count_frames", "-select_streams", "v:0",
                                        "-show_entries", "stream=width,pix_fmt,nb_read_frames", "-of", "json", str(path)])
        return json.loads(info)["streams"][0]

    # A plain single quote is a normal part of a filename, including in an
    # absolute directory component. Both handlers use ffconcat temporary lists.
    folder = root / "O'Brien"
    folder.mkdir()
    original = folder / "夜景 'A'.mkv"
    subprocess.run([args.ffmpeg, "-v", "error", "-f", "lavfi", "-i",
                    "color=blue:size=64x48:rate=2:duration=1,format=yuv420p10le",
                    "-f", "lavfi", "-i", "anullsrc=sample_rate=8000:channel_layout=mono:duration=1",
                    "-c:v", "ffv1", "-c:a", "pcm_s16le", str(original)], check=True)
    image = folder / "Still 'B'.ppm"
    image.write_bytes(b"P6\n64 48\n255\n" + b"\x00\x00\xff" * (64 * 48))
    for action, source, frames in [("concat", original, 4), ("image_sequence", image, 2)]:
        output = root / (action + ".mkv")
        result = backend.call(action, action, dict(files=[str(source)] * 2, output=str(output),
                                                  options=dict(video_codec="ffv1")))
        require(result["success"], str(result))
        require(int(video(output)["nb_read_frames"]) == frames, action + " produced the wrong number of frames")

    audio = root / "audio.wav"
    result = backend.call("audio", "transcode", dict(input=str(original), output=str(audio),
                                                     options=dict(video_codec="none", audio_codec="copy")))
    require(result["success"] and audio.stat().st_size > 0, str(result))
    require(not any("10-bit" in line for line in backend.warnings.get("audio", [])), "audio extraction warned on video")

    for name, options, expected in [("copy", dict(video_codec="copy"), "yuv420p10le"),
                                    ("expand", dict(video_codec="ffv1", pix_fmt="gray16le"), "gray16le"),
                                    ("reduce", dict(video_codec="ffv1", pix_fmt="yuv420p"), "yuv420p")]:
        output = root / (name + ".mkv")
        result = backend.call(name, "transcode", dict(input=str(original), output=str(output), options=options))
        require(result["success"], str(result))
        require(video(output)["pix_fmt"] == expected, "unexpected output format for " + name)
        warned = any("10-bit" in line for line in backend.warnings.get(name, []))
        require(warned == (name == "reduce"), "incorrect depth warning for " + name)

    # Keep the selected video track's bit depth, even when the first stream is
    # a smaller 8-bit preview. An explicit user conversion still takes priority.
    multi = root / "multi.mkv"
    subprocess.run([args.ffmpeg, "-v", "error", "-f", "lavfi", "-i", "color=red:size=32x32:rate=2:duration=1",
                    "-i", str(original), "-map", "0:v", "-map", "1:v", "-c:v", "ffv1", "-disposition:v:0", "0",
                    "-disposition:v:1", "default", str(multi)], check=True)
    for name, options, expected in [("auto", {}, "yuv420p10le"), ("explicit", {"pix_fmt": "yuv420p"}, "yuv420p")]:
        output = root / (name + ".mkv")
        result = backend.call(name, "transcode", dict(input=str(multi), output=str(output),
                                                       options=dict(video_codec="ffv1", **options)))
        require(result["success"], str(result))
        stream = video(output)
        require(stream["width"] == 64 and stream["pix_fmt"] == expected, "wrong multi-track format: " + str(stream))

    # Compare decoded bytes: a forced YUV420P conversion would discard both
    # transparency and the exact RGB values, and shrink odd image dimensions.
    transparent = root / "alpha.pam"
    pixels = b"\x12\x23\x34\x45" * (63 * 47)
    transparent.write_bytes(b"P7\nWIDTH 63\nHEIGHT 47\nDEPTH 4\nMAXVAL 255\nTUPLTYPE RGB_ALPHA\nENDHDR\n" + pixels)
    for action, params in [("transcode", dict(input=str(transparent))),
                           ("image_sequence", dict(files=[str(transparent)] * 2))]:
        output = root / ("alpha-" + action + ".mkv")
        result = backend.call("alpha-" + action, action, dict(output=str(output), options=dict(video_codec="ffv1"), **params))
        require(result["success"], str(result))
        decoded = subprocess.check_output([args.ffmpeg, "-v", "error", "-i", str(output), "-frames:v", "1",
                                           "-pix_fmt", "rgba", "-f", "rawvideo", "-"])
        require(decoded == pixels, action + " changed lossless RGBA pixels")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--library", required=True)
    parser.add_argument("--ffmpeg", required=True)
    parser.add_argument("--ffprobe", required=True)
    args = parser.parse_args()
    backend = MediaBackend(args.library)
    try:
        with tempfile.TemporaryDirectory(prefix="ffmpegpp-media-") as directory:
            verify(args, backend, Path(directory))
    finally:
        backend.close()

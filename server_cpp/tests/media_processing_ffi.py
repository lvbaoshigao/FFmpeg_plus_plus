"""Check the media handlers through the public FFI with real files and codecs."""
import argparse
import json
from fractions import Fraction
from pathlib import Path
import subprocess
import tempfile

from plugin_media_analysis_e2e import Backend, require


class MediaBackend(Backend):
    def __init__(self, library):
        self.warnings = {}
        self.totals = {}
        super().__init__(library)

    def poll(self):
        value = super().poll()
        if value and value.get("type") == "audit":
            self.warnings[value["task_id"]] = value["warnings"]
        if value and value.get("type") == "progress" and "total_time" in value:
            self.totals.setdefault(value["task_id"], value["total_time"])
        return value


def check_image_graph(backend, root):
    # Even with one dimension omitted, the generic scaling parameters and
    # per-operation random ranges must round-trip through existing v2 files.
    path = str(root / 'image.fppx')
    fields = [
        ('start', dict(file_media_type='image')),
        ('mediaScale', dict(media_type='image', scale_mode='absolute', target_w=14, fit='contain')),
        ('imageRotate', dict(rotate_mode='random', random_min=0, random_max=90)),
        ('imageScale', dict(scale_mode='random', random_min=0.5, random_max=2)),
        ('imageBrightness', dict(brightness_mode='range', range_min=-0.1, range_max=0.1)),
        ('imageNoise', dict(noise_mode='random', noise_type='u', random_min=5, random_max=10)),
        ('imageSharpen', dict(sharpen_mode='random', random_min=1, random_max=2)),
        ('imageDenoise', dict(denoise_mode='random', random_min=1, random_max=5)),
        ('imageChannelExtract', dict(channel='g', extract_method='isolate')),
        ('output', {}),
    ]
    graph = dict(nodes=[dict(id=str(i), type=op, params=p) for i, (op, p) in enumerate(fields)],
                 connections=[{'id': f'e{i}', 'from': str(i), 'to': str(i+1)} for i in range(len(fields)-1)])
    saved = backend.call('image-save', 'fppx2_export', dict(path=path, format_version=2, graph=graph))
    require(saved['success'], str(saved))
    loaded = backend.call('image-load', 'fppx2_import', dict(path=path))
    require(loaded['success'], str(loaded))
    restored = loaded['data']['graph']['nodes']
    require([(n['type'], n['params']) for n in restored] == fields, str(loaded))


def verify(args, backend, root):
    check_image_graph(backend, root)
    backend.call("paths", "set_paths", dict(ffmpeg=args.ffmpeg, ffprobe=args.ffprobe, temp_dir=str(root)))

    # Reject the whole update before changing the working FFmpeg path. Later
    # jobs must still run with the original tools after a malformed temp_dir.
    bad_paths = dict(action="set_paths", id="invalid-paths", params=dict(ffmpeg=str(root / "missing"), temp_dir=False))
    require(backend.lib.ffmpegpp_request(json.dumps(bad_paths).encode()) == -1, "bad paths accepted")
    require(not backend.response("invalid-paths")["success"], "bad paths succeeded")

    def video(path):
        info = subprocess.check_output([args.ffprobe, "-v", "error", "-count_frames", "-select_streams", "v:0",
                                        "-show_entries", "stream=width,pix_fmt,nb_read_frames,avg_frame_rate", "-of", "json", str(path)])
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

    # The 4.4 concat demuxer cannot set the image demuxer rate. Verify the
    # input-rate fallback does not quantize the sequence to 25 fps or drop frames.
    help_text = subprocess.check_output([args.ffmpeg, "-hide_banner", "-h", "full"], stderr=subprocess.STDOUT)
    modern = b"-fps_mode" in help_text
    output = root / "fast-sequence.mkv"
    result = backend.call("fast", "image_sequence", dict(files=[str(image)] * 12, framerate=60,
                                                           output=str(output), options=dict(video_codec="ffv1")))
    require(result["success"], str(result))
    stream = video(output)
    require(int(stream["nb_read_frames"]) == 12 and Fraction(stream["avg_frame_rate"]) == 60, str(stream))
    require(("-fps_mode" if modern else "-vsync") in result["data"]["command"], "wrong sequence sync option")

    clip = root / "compress.mkv"
    subprocess.run([args.ffmpeg, "-v", "error", "-f", "lavfi", "-i", "testsrc2=s=128x96:r=25:d=1",
                    "-c:v", "mpeg4", "-b:v", "600k", str(clip)], check=True)
    compressed = root / "compressed.mkv"
    result = backend.call("compress", "media_compress", dict(input=str(clip), output=str(compressed)))
    require(result["success"], str(result))
    require(("-fps_mode:0" if modern else "-vsync") in result["data"]["command"], "wrong compression sync option")
    require(int(video(compressed)["nb_read_frames"]) == 25, "compression changed frame count")

    # Trim and speed changes must use the output timeline for progress. A failed
    # seek may leave a nonempty container header even though no frames exist.
    timeline = root / "timeline.mkv"
    subprocess.run([args.ffmpeg, "-v", "error", "-f", "lavfi", "-i", "color=s=64x48:r=2:d=4",
                    "-c:v", "ffv1", str(timeline)], check=True)
    output = root / "trimmed.mkv"
    for name, options in [("clip", dict(start_time=1, end_time=3)),
                          ("speed-qt", dict(vf_filters=["setpts=PTS/2"])),
                          ("speed-mobile", dict(vf_filters=["setpts=0.5*PTS"]))]:
        reply = backend.call(name, "transcode", dict(input=str(timeline), output=str(output),
                                                    options=dict(video_codec="ffv1", **options)))
        require(reply["success"], str(reply))
        require(backend.totals.get(name) == "00:00:02", str(backend.totals))
        if name == "clip":
            require(int(video(output)["nb_read_frames"]) == 4, "incorrect clip length")
    # An explicit null selects the default codec, just like an omitted field.
    # Check the initial progress even on builds that lack the default libx264.
    result = backend.call("default-codec", "transcode", dict(input=str(timeline), output=str(output),
                                                             options=dict(video_codec=None)))
    require(backend.totals.get("default-codec") == "00:00:04", str(result))
    output.write_bytes(b"previous output")
    for name, options in [("past-end", dict(start_time=10)), ("empty", dict(end_time=0)),
                          ("no-overwrite", dict(overwrite=False))]:
        reply = backend.call(name, "transcode", dict(input=str(timeline), output=str(output),
                                                    options=dict(video_codec="ffv1", **options)))
        require(not reply["success"] and output.read_bytes() == b"previous output", str(reply))
    require(not list(root.glob("fppx-tmp-*")), "failed clip left a temporary output")

    # Minimal FFmpeg builds may omit the optional libass subtitle filter.
    filters = subprocess.check_output([args.ffmpeg, "-hide_banner", "-filters"], stderr=subprocess.STDOUT)
    if any(b"subtitles" in line.split() and b"V->V" in line.split() for line in filters.splitlines()):
        subtitle = root / "caption.srt"
        subtitle.write_text("1\n00:00:01,000 --> 00:00:02,000\nCaption\n", encoding="utf-8")
        for overwrite in [False, True]:
            name = "subtitle-" + str(overwrite)
            result = backend.call(name, "subtitle", dict(input=str(timeline), output=str(output),
                subtitle_options=dict(subtitle_file=str(subtitle)),
                video_options=dict(video_codec="ffv1", start_time=1, end_time=3, overwrite=overwrite)))
            require(result["success"] == overwrite, str(result))
            if not overwrite:
                require(output.read_bytes() == b"previous output", "subtitle replaced an existing file")
            else:
                require(int(video(output)["nb_read_frames"]) == 4, "subtitle ignored the clip range")
                require(backend.totals.get(name) == "00:00:02", str(backend.totals))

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

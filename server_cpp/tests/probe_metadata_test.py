"""Exercise media metadata and list inputs through real FFmpeg/FFI requests."""
import ctypes
from fractions import Fraction
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def main():
    library, ffmpeg, ffprobe = sys.argv[1:]
    backend = ctypes.CDLL(library)
    backend.ffmpegpp_init.restype = ctypes.c_int
    backend.ffmpegpp_request.argtypes = [ctypes.c_char_p]
    backend.ffmpegpp_request.restype = ctypes.c_int
    backend.ffmpegpp_poll.restype = ctypes.c_void_p
    backend.ffmpegpp_free.argtypes = [ctypes.c_void_p]
    backend.ffmpegpp_shutdown.restype = None

    def request(request_id, action, params):
        message = json.dumps({"id": request_id, "action": action, "params": params}).encode()
        assert backend.ffmpegpp_request(message) == 0, "request rejected"
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            pointer = backend.ffmpegpp_poll()
            if not pointer:
                time.sleep(0.001)
                continue
            try:
                result = json.loads(ctypes.string_at(pointer))
            finally:
                backend.ffmpegpp_free(pointer)
            if result.get("id") == request_id:
                assert result.get("success"), result
                return result["data"]
        raise AssertionError(f"reply timed out: {request_id}")

    with tempfile.TemporaryDirectory(prefix="ffmpegpp-probe-metadata-") as directory:
        root = Path(directory)
        subtitles = root / "captions.srt"
        subtitles.write_text("1\n00:00:00,000 --> 00:00:00,500\nhello\n", encoding="utf-8")
        media = root / "captions.mkv"
        subprocess.run([
            ffmpeg, "-v", "error", "-nostdin", "-f", "lavfi", "-i", "color=size=16x16:duration=1",
            "-f", "srt", "-i", str(subtitles), "-map", "0:v", "-map", "1:s", "-c:v", "ffv1", "-c:s", "srt",
            "-metadata:s:s:0", "language=zho", "-metadata:s:s:0", "title=Chinese captions", "-y", str(media),
        ], check=True, capture_output=True, timeout=15)
        assert backend.ffmpegpp_init() == 0
        try:
            request("metadata-paths", "set_paths", {"ffmpeg": ffmpeg, "ffprobe": ffprobe})
            result = request("metadata-probe", "probe", {"filepath": str(media)})
            subtitle = result["subtitles"][0]
            assert subtitle["language"] == "zho", subtitle
            assert subtitle["title"] == "Chinese captions", subtitle
            print("real ffprobe subtitle language/title preserved through FFI")

            request("list-temp-dir", "set_paths", {"temp_dir": str(root)})
            # Relative names belong to the caller directory, even though FFmpeg
            # resolves ffconcat entries relative to its private list file.
            caller_directory = root / "caller's media"
            caller_directory.mkdir()
            original_directory = Path.cwd()
            try:
                os.chdir(caller_directory)
                relative_media = Path("relative-input.mkv")
                relative_media.write_bytes(media.read_bytes())
                combined = request("relative-concat", "concat", {
                    "files": [str(relative_media), str(relative_media)],
                    "output": str(root / "combined.mkv"),
                })
                assert Path(combined["output_path"]).is_file(), combined

                frames = []
                for index in range(3):
                    frame = Path(f"frame-{index}.ppm")
                    frame.write_bytes(b"P6\n16 16\n255\n" + bytes([index * 100, 0, 0]) * 256)
                    frames.append(str(frame))
                for frame_rate in (2, 30, 60, 30000 / 1001):
                    output = root / f"sequence-{frame_rate}.mp4"
                    request(f"image-sequence-{frame_rate}", "image_sequence", {
                        "files": frames, "framerate": frame_rate, "output": str(output),
                    })
                    details = json.loads(subprocess.run([
                        ffprobe, "-v", "error", "-select_streams", "v:0",
                        "-show_entries", "stream=nb_frames,avg_frame_rate,duration:frame=best_effort_timestamp_time",
                        "-of", "json", str(output),
                    ], check=True, capture_output=True, text=True, timeout=10).stdout)
                    stream = details["streams"][0]
                    assert int(stream["nb_frames"]) == len(frames), details
                    assert abs(float(Fraction(stream["avg_frame_rate"])) - frame_rate) < 1e-5, details
                    assert abs(float(stream["duration"]) - len(frames) / frame_rate) < 1e-5, details
                    times = [float(frame["best_effort_timestamp_time"]) for frame in details["frames"]]
                    assert all(abs(time - index / frame_rate) < 1e-5
                               for index, time in enumerate(times)), details
            finally:
                os.chdir(original_directory)
            print("relative list inputs and exact image sequence frame count/timing preserved through FFI")
        finally:
            backend.ffmpegpp_shutdown()


if __name__ == "__main__":
    main()

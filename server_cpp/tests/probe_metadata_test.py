"""Exercise subtitle metadata through the real ffprobe/FFI request path."""
import ctypes
import json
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
        finally:
            backend.ffmpegpp_shutdown()


if __name__ == "__main__":
    main()

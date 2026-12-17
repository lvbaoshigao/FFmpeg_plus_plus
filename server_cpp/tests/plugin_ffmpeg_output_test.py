"""Check plugin FFmpeg argv and staged output publication through the real FFI worker."""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from plugin_media_analysis_e2e import Backend, until


class PluginOutputTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        directory = tempfile.TemporaryDirectory(prefix="ffmpegpp-plugin-output-")
        cls.addClassCleanup(directory.cleanup)
        cls.root = Path(directory.name).resolve()
        cls.source = cls.root / "input.mkv"
        subprocess.run([args.ffmpeg, "-v", "error", "-nostdin", "-f", "lavfi", "-i",
                        "color=s=64x64:r=10:d=0.5", "-f", "lavfi", "-i", "sine=d=0.5",
                        "-c:v", "mpeg4", "-c:a", "pcm_s16le", str(cls.source)], check=True)
        cls.backend = Backend(args.library)
        cls.addClassCleanup(cls.backend.close)

    def setUp(self):
        reply = self.backend.call("paths-" + self._testMethodName, "set_paths",
                                  dict(ffmpeg=args.ffmpeg, ffprobe=args.ffprobe))
        self.assertTrue(reply["success"], reply)

    def execute(self, name, output_type, arguments):
        output = self.root / name
        output.write_bytes(b"previous output")
        reply = self.backend.call(name, "plugin_ffmpeg", dict(
            input=str(self.source), output=str(output), input_type="video",
            output_type=output_type, arguments=arguments))
        return output, reply

    def assert_rejected(self, name, output_type, arguments, expected_error=None):
        output, reply = self.execute(name, output_type, arguments)
        self.assertFalse(reply["success"], reply)
        self.assertIn(expected_error or f"no {output_type} stream", reply.get("error", ""), reply)
        self.assertEqual(output.read_bytes(), b"previous output")
        # A failure reply can reach the queue just before the staging guard is destroyed.
        until(lambda: not list(self.root.glob("fppx-tmp-*")))

    def test_bitrate_and_mixed_streams(self):
        # The required video track is second, so validating just stream zero fails.
        output, reply = self.execute("mixed.mkv", "video", [
            "-map", "0:a", "-map", "0:v", "-c:v", "mpeg4", "-c:a", "pcm_s16le",
            "-b:v", "2.25m", "-b:a", "1m"])
        self.assertTrue(reply["success"], reply)
        command = reply["data"]["command"]
        self.assertEqual(command[command.index("-b:v") + 1], "2.25M")
        self.assertEqual(command[command.index("-b:a") + 1], "1M")
        self.assertEqual(reply["data"]["output_path"], str(output))
        self.assertEqual(reply["data"]["output_size"], output.stat().st_size)
        self.assertNotEqual(output.read_bytes(), b"previous output")

    def test_audio_only(self):
        _, reply = self.execute("audio.mka", "audio", ["-map", "0:a", "-c:a", "copy"])
        self.assertTrue(reply["success"], reply)

    def test_image(self):
        _, reply = self.execute("frame.png", "image", ["-map", "0:v", "-c:v", "png"])
        self.assertTrue(reply["success"], reply)

    def test_missing_video(self):
        self.assert_rejected("audio-only.mkv", "video", ["-map", "0:a", "-c:a", "copy"])

    def test_cover_art_is_not_video(self):
        original = self.source
        self.source = self.root / "cover.m4a"
        subprocess.run([args.ffmpeg, "-v", "error", "-nostdin", "-i", str(original),
                        "-c:a", "aac", "-c:v", "mjpeg", "-frames:v", "1", "-disposition:v",
                        "attached_pic", str(self.source)], check=True)
        self.assert_rejected("covered.mp4", "video", [
            "-map", "0:a", "-map", "0:v", "-c:a", "copy", "-c:v", "copy"])

    def test_missing_audio(self):
        # FFmpeg can map the complex filter's video output even with the host's -vn.
        self.assert_rejected("video-only.mka", "audio", [
            "-filter_complex", "[0:v]null[out]", "-map", "[out]", "-c:v", "mpeg4", "-f", "matroska"])

    @unittest.skipUnless(os.name == "posix", "requires an executable Python probe fixture")
    def test_cancel_during_validation(self):
        marker = self.root / "probing"
        probe = self.root / "blocking-probe"
        probe.write_text(f"#!{sys.executable}\nimport pathlib, signal, sys\n"
                         f"pathlib.Path({str(marker)!r}).write_text(sys.argv[-1])\nsignal.pause()\n")
        probe.chmod(0o700)
        self.backend.call("blocking-probe", "set_paths", dict(ffprobe=str(probe)))
        output = self.root / "cancel.mkv"
        output.write_bytes(b"previous output")
        self.backend.send("in-probe", "plugin_ffmpeg", dict(
            input=str(self.source), output=str(output), input_type="video", output_type="video",
            arguments=["-map", "0:v", "-c:v", "copy"]))
        until(lambda: marker.exists() and marker.stat().st_size > 0)
        staged = Path(marker.read_text())
        self.assertNotEqual(staged, output)
        self.assertEqual(output.read_bytes(), b"previous output")
        self.backend.call("cancel", "cancel", dict(task_ids=["in-probe"]))
        reply = self.backend.response("in-probe")
        self.assertFalse(reply["success"], reply)
        self.assertEqual(reply.get("error"), "任务已取消")
        self.assertEqual(output.read_bytes(), b"previous output")
        until(lambda: not staged.exists())

    def test_remove_metadata_strips_embedded_jpeg_exif(self):
        source = self.root / "metadata-input.jpg"
        output = self.root / "metadata-output.jpg"
        subprocess.run([args.ffmpeg, "-v", "error", "-nostdin", "-f", "lavfi", "-i",
                        "color=c=red:s=64x64", "-frames:v", "1", "-y", str(source)], check=True)
        encoded = source.read_bytes()
        exif = b"Exif\x00\x00GPS-private"
        app1 = b"\xff\xe1" + (len(exif) + 2).to_bytes(2, "big") + exif
        source.write_bytes(encoded[:2] + app1 + encoded[2:])
        output.write_bytes(b"previous output")
        reply = self.backend.call("strip-jpeg", "remove_metadata", dict(
            input=str(source), output=str(output), keep_chapters=False, remove_cover=False))
        self.assertTrue(reply["success"], reply)
        result = output.read_bytes()
        self.assertNotIn(b"Exif", result)
        self.assertNotIn(b"GPS-private", result)
        self.assertNotEqual(result, b"previous output")
        self.assertEqual(reply["data"]["output_size"], len(result))

    def test_unavailable_probe(self):
        self.backend.call("missing-probe", "set_paths", dict(ffprobe=str(self.root / "missing-ffprobe")))
        self.assert_rejected("unverified.mkv", "video", ["-map", "0:v", "-c:v", "copy"],
                             "cannot verify output streams")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--library", required=True)
    parser.add_argument("--ffmpeg", required=True)
    parser.add_argument("--ffprobe", required=True)
    args, remaining = parser.parse_known_args()
    unittest.main(argv=[__file__, *remaining])

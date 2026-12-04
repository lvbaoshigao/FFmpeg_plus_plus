#!/usr/bin/env python3
"""Real FFmpeg/FFI regression coverage for format-preserving volume compression."""
import ctypes
import hashlib
import json
import struct
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def main():
    library_path, ffmpeg, ffprobe = sys.argv[1:4]
    library = ctypes.CDLL(library_path)
    library.ffmpegpp_request.argtypes = [ctypes.c_char_p]
    library.ffmpegpp_poll.restype = ctypes.c_void_p
    library.ffmpegpp_free.argtypes = [ctypes.c_void_p]
    require(library.ffmpegpp_init() == 0, "backend initialization failed")
    counter = 0

    def request(action, params, timeout=45, cancel_on_progress=False):
        nonlocal counter
        counter += 1
        request_id = f"compress-test-{counter}"
        require(library.ffmpegpp_request(json.dumps({
            "id": request_id, "action": action, "params": params,
        }).encode()) == 0, "request rejected")
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            raw = library.ffmpegpp_poll()
            if not raw:
                time.sleep(0.005)
                continue
            try:
                result = json.loads(ctypes.string_at(raw))
            finally:
                library.ffmpegpp_free(raw)
            if cancel_on_progress and result.get('task_id') == request_id:
                require(library.ffmpegpp_request(json.dumps({
                    'id': request_id + '-cancel', 'action': 'cancel',
                    'params': {'task_ids': [request_id]},
                }).encode()) == 0, 'cancel request rejected')
                cancel_on_progress = False
            if result.get("id") == request_id:
                return result
        raise AssertionError(f"request timed out: {action}")

    def media(command):
        result = subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-threads", "2", *command],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
        require(result.returncode == 0, result.stderr.decode(errors="replace"))

    def probe(path):
        return json.loads(subprocess.check_output([
            ffprobe, "-v", "error", "-show_format", "-show_streams", "-of", "json", str(path),
        ], timeout=15))

    def digest(path):
        return hashlib.sha256(path.read_bytes()).hexdigest()

    try:
        with tempfile.TemporaryDirectory(prefix="ffmpegpp-compression-") as temporary:
            root = Path(temporary)
            require(request("set_paths", {"ffmpeg": ffmpeg, "ffprobe": ffprobe, "temp_dir": str(root)}).get("success"),
                    "could not configure media tools")
            video = root / "video.mp4"
            media(["-f", "lavfi", "-i", "testsrc2=size=160x96:rate=12:duration=2",
                   "-f", "lavfi", "-i", "sine=frequency=440:duration=2", "-c:v", "libx264",
                   "-crf", "8", "-preset", "ultrafast", "-c:a", "aac", "-b:a", "192k", str(video)])
            rotated = root / 'rotated.mp4'
            media(['-display_rotation:v:0', '90', '-i', str(video), '-map', '0', '-c', 'copy', str(rotated)])
            variable = root / 'variable.mp4'
            media(['-i', str(video), '-vf', "select='not(mod(n,3))+not(mod(n,5))'",
                   '-fps_mode', 'vfr', '-c:v', 'libx264', '-crf', '8', '-c:a', 'copy', str(variable)])
            sources = [video, rotated, variable]
            for extension in ("mkv", "mov"):
                target = root / ("video." + extension)
                media(["-i", str(video), "-map", "0", "-c", "copy", str(target)])
                sources.append(target)
            webm = root / "video.webm"
            media(["-i", str(video), "-c:v", "libvpx-vp9", "-deadline", "realtime", "-cpu-used", "8",
                   "-b:v", "500k", "-c:a", "libopus", str(webm)])
            sources.append(webm)
            for extension, codec, options in [
                ("mp3", "libmp3lame", ["-b:a", "320k"]),
                ("m4a", "aac", ["-b:a", "256k"]),
                ("flac", "flac", ["-compression_level", "0"]),
                ("opus", "libopus", ["-b:a", "192k"]),
                ("wav", "pcm_s16le", []),
            ]:
                target = root / ("audio." + extension)
                media(["-f", "lavfi", "-i", "sine=frequency=900:duration=2", "-c:a", codec, *options, str(target)])
                sources.append(target)
            for extension, options in [
                ("jpg", ["-q:v", "1"]), ("jpeg", ["-q:v", "1"]),
                ("png", ["-compression_level", "0"]),
                ("webp", ["-c:v", "libwebp", "-lossless", "1"]),
                ("tiff", ["-compression_algo", "raw"]),
                ("gif", []),
            ]:
                target = root / ("image." + extension)
                media(["-f", "lavfi", "-i", "testsrc2=size=160x96:rate=1", "-frames:v", "1", *options, str(target)])
                sources.append(target)
            # Keep every track and subtitle, including non-default audio.
            subtitle = root / "captions.srt"
            subtitle.write_text("1\n00:00:00,000 --> 00:00:01,500\ncompression test\n", encoding="utf-8")
            multitrack = root / "multitrack.mkv"
            media(["-i", str(video), "-i", str(subtitle), "-map", "0:v", "-map", "0:a", "-map", "0:a",
                   "-map", "1:0", "-c", "copy", "-metadata:s:a:1", "language=eng", str(multitrack)])
            sources.append(multitrack)
            covered = root / 'covered.mp3'
            media(['-i', str(root / 'audio.mp3'), '-i', str(root / 'image.jpg'),
                   '-map', '0:a', '-map', '1:v', '-c', 'copy', '-disposition:v', 'attached_pic', str(covered)])
            sources.append(covered)
            animated = root / 'animated.gif'
            media(['-f', 'lavfi', '-i', 'testsrc2=size=80x48:rate=3:duration=1', str(animated)])
            sources.append(animated)
            # ffprobe reports only the first page; single-frame encoding must not
            # silently discard linked pages (either endian) or nested sub-images.
            multipage_tiffs = []
            for endian, marker, subifd in (("<", b"II", False), (">", b"MM", False),
                                           ("<", b"II", True)):
                width, height = 160, 96
                page_size = width * height
                count = 10 if subifd else 9
                ifd_size = 2 + count * 12 + 4
                data_offset = 8 + 2 * ifd_size
                payload = bytearray(marker + struct.pack(endian + "HI", 42, 8))
                for page in range(2):
                    entries = [
                        (256, 4, width), (257, 4, height), (258, 3, 8),
                        (259, 3, 1), (262, 3, 1),
                        (273, 4, data_offset + page * page_size),
                        (277, 3, 1), (278, 4, height), (279, 4, page_size),
                    ]
                    if subifd:
                        entries.append((330, 4, 8 + ifd_size if page == 0 else 0))
                    payload.extend(struct.pack(endian + "H", count))
                    for tag, kind, value in entries:
                        payload.extend(struct.pack(endian + "HHI", tag, kind, 1))
                        payload.extend(struct.pack(endian + "H", value) + b"\0\0"
                                       if kind == 3 else struct.pack(endian + "I", value))
                    payload.extend(struct.pack(endian + "I",
                                               8 + ifd_size if page == 0 and not subifd else 0))
                payload.extend(bytes([20]) * page_size + bytes([220]) * page_size)
                variant = "subifd" if subifd else "le" if endian == "<" else "be"
                target = root / ("multipage-" + variant + ".tiff")
                target.write_bytes(payload)
                multipage_tiffs.append(target)
                sources.append(target)
            report = []
            for source in sources:
                before = digest(source)
                original = probe(source)
                output = root / ("compressed-" + source.name)
                result = request("media_compress", {"input": str(source), "output": str(output), "level": "strong"})
                require(result.get("success"), f"{source.name}: {result}")
                data = result["data"]
                require(digest(source) == before, "source changed")
                require(output.stat().st_size <= source.stat().st_size, "compression enlarged output")
                require(data["saved_bytes"] == source.stat().st_size - output.stat().st_size, "incorrect byte savings")
                require(data["output_size"] == output.stat().st_size, "incorrect output size")
                require(data["compressed"] == (output.stat().st_size < source.stat().st_size), "incorrect compression status")
                if source.name == "image.tiff":
                    require(data["compressed"], "ordinary single-page TIFF compression was disabled")
                if source in multipage_tiffs:
                    require(data["retained_original"], "multipage TIFF was flattened to its first page")
                if data["retained_original"]:
                    require(digest(output) == before, "fallback did not preserve original bytes")
                actual = probe(output)
                require(actual["format"]["format_name"] == original["format"]["format_name"], "file format changed")
                require(len(actual["streams"]) == len(original["streams"]), "lost media tracks")
                for expected, received in zip(original["streams"], actual["streams"]):
                    for key in ("codec_type", "codec_name", "width", "height", "channels", "sample_rate"):
                        if key in expected:
                            require(expected[key] == received.get(key), f"changed {key} for {source.name}")
                if source == rotated:
                    original_rotation = [item.get('rotation') for item in original['streams'][0].get('side_data_list', []) if 'rotation' in item]
                    actual_rotation = [item.get('rotation') for item in actual['streams'][0].get('side_data_list', []) if 'rotation' in item]
                    require(original_rotation and original_rotation == actual_rotation, 'rotation metadata changed')
                if source == variable:
                    def timestamps(path):
                        details = json.loads(subprocess.check_output([ffprobe, '-v', 'error', '-select_streams', 'v:0',
                            '-show_entries', 'frame=best_effort_timestamp_time', '-of', 'json', str(path)], timeout=15))
                        return [float(frame['best_effort_timestamp_time']) for frame in details['frames']]
                    before_times, after_times = timestamps(source), timestamps(output)
                    require(len(before_times) == len(after_times), 'VFR frame count changed')
                    require(all(abs(a-b) < 0.001 for a,b in zip(before_times, after_times)), 'VFR timing changed')
                report.append(f"{source.name}: {source.stat().st_size} -> {output.stat().st_size} bytes")
            require(any("video.mp4:" in row for row in report), "video coverage missing")
            # A higher-quality recompression of an already compact JPEG must fall back byte for byte.
            compact = root / 'compressed-image.jpg'
            no_gain = root / 'no-gain.jpg'
            retained = request('media_compress', {'input': str(compact), 'output': str(no_gain), 'level': 'light'})
            require(retained.get('success') and retained['data']['retained_original'], 'non-beneficial recompression was adopted')
            require(digest(compact) == digest(no_gain), 'no-gain fallback changed bytes')
            # All three degrees execute, and strong compresses this high bitrate MP3 more than light.
            sizes = []
            for degree in ("light", "balanced", "strong"):
                output = root / (degree + ".mp3")
                result = request("media_compress", {"input": str(root / "audio.mp3"), "output": str(output), "level": degree})
                require(result.get("success"), str(result))
                sizes.append(output.stat().st_size)
            require(sizes[0] > sizes[-1], "compression degree had no effect")
            # Source aliases, invalid degree and output formats fail before touching existing outputs.
            preserved = root / "preserved.mp4"
            preserved.write_bytes(b"keep existing destination")
            for params in [
                {"input": str(video), "output": str(video)},
                {"input": str(video), "output": str(root / "wrong.png")},
                {"input": str(video), "output": str(preserved), "level": "invalid"},
                {"input": str(root / "missing.mp4"), "output": str(preserved)},
            ]:
                result = request("media_compress", params)
                require(not result.get("success"), "invalid compression unexpectedly succeeded")
            require(preserved.read_bytes() == b"keep existing destination", "failed task changed destination")
            cancelled = request('media_compress', {'input': str(video), 'output': str(preserved)}, cancel_on_progress=True)
            require(not cancelled.get('success'), 'cancelled compression unexpectedly succeeded')
            require(preserved.read_bytes() == b'keep existing destination', 'cancelled task changed destination')
            # Newly registered compression nodes survive native FPPX export/import.
            for kind in ('video', 'audio', 'image'):
                config_path = root / (kind + '.fppx')
                graph = {
                    'nodes': [
                        {'id': '00000000-0000-4000-8000-000000000001', 'type': 'start', 'params': {'file_media_type': kind}, 'x': 0, 'y': 0},
                        {'id': '00000000-0000-4000-8000-000000000002', 'type': 'mediaCompress', 'params': {'media_type': kind, 'level': 'strong'}, 'x': 250, 'y': 0},
                        {'id': '00000000-0000-4000-8000-000000000003', 'type': 'output', 'params': {}, 'x': 500, 'y': 0},
                    ],
                    'connections': [
                        {'id': '00000000-0000-4000-8000-000000000004', 'from': '00000000-0000-4000-8000-000000000001', 'to': '00000000-0000-4000-8000-000000000002', 'fromPort': 0, 'toPort': 0},
                        {'id': '00000000-0000-4000-8000-000000000005', 'from': '00000000-0000-4000-8000-000000000002', 'to': '00000000-0000-4000-8000-000000000003', 'fromPort': 0, 'toPort': 0},
                    ],
                    'logicBlocks': [],
                }
                exported = request('fppx2_export', {'path': str(config_path), 'mode': 1, 'graph': graph})
                require(exported.get('success'), str(exported))
                imported = request('fppx_import', {'path': str(config_path)})
                require(imported.get('success'), str(imported))
                node = next(node for node in imported['data']['graph']['nodes'] if node['type'] == 'mediaCompress')
                require(node['params']['media_type'] == kind and node['params']['level'] == 'strong', 'compression config changed')
            # Invalid probe channel counts fail before narrowing or encoder launch.
            # In particular, INT_MAX also used to overflow 6000 * channels.
            malformed_probe = root / "invalid-channel-probe"
            for channels in (2147483647, 1e100, 1.5):
                metadata = {"format": {"format_name": "mp3", "duration": "2"}, "streams": [
                    {"index": 0, "codec_type": "audio", "codec_name": "mp3",
                     "bit_rate": "320000", "channels": channels},
                ]}
                malformed_probe.write_text("#!/bin/sh\nprintf '%s' '" + json.dumps(metadata) + "'\n")
                malformed_probe.chmod(0o700)
                require(request("set_paths", {"ffprobe": str(malformed_probe)}).get("success"), "cannot set malformed probe fixture")
                destination = root / "invalid-channel-output.mp3"
                destination.write_bytes(b"keep malformed destination")
                failure = request("media_compress", {"input": str(root / "audio.mp3"), "output": str(destination)})
                require(not failure.get("success") and "声道" in failure.get("error", ""), "invalid probe channels were accepted")
                require(destination.read_bytes() == b"keep malformed destination", "invalid channels changed destination")
            require(request("set_paths", {"ffprobe": ffprobe}).get("success"), "cannot restore probe tool")
            # An encoder failure must clean its private temporary and preserve the destination.
            missing_tool = str(root / "missing-ffmpeg")
            require(request("set_paths", {"ffmpeg": missing_tool}).get("success"), "cannot set missing tool fixture")
            failure = request("media_compress", {"input": str(video), "output": str(preserved)})
            require(not failure.get("success"), "encoder failure was hidden")
            require(preserved.read_bytes() == b"keep existing destination", "encoder failure changed destination")
            require(not list(root.glob(".fppx-export-*")), "compression leaked temporary files")
            print("\n".join(report))
            print(f"PASS: {len(sources)} real media fixtures; 3 degrees; fallback and failure preservation")
    finally:
        library.ffmpegpp_shutdown()


if __name__ == "__main__":
    main()

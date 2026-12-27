"""Exercise the actual C ABI, worker queue and owned FFmpeg process controls."""
import argparse
import ctypes
import hashlib
import json
import os
import shlex
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def require(value, message):
    if not value:
        raise AssertionError(message)


def until(predicate, timeout=5):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        value = predicate()
        if value:
            return value
        time.sleep(0.01)
    raise AssertionError("condition timed out")


class Backend:
    def __init__(self, library):
        self.lib = ctypes.CDLL(library)
        self.lib.ffmpegpp_init.restype = ctypes.c_int
        self.lib.ffmpegpp_request.argtypes = [ctypes.c_char_p]
        self.lib.ffmpegpp_request.restype = ctypes.c_int
        self.lib.ffmpegpp_poll.restype = ctypes.c_void_p
        self.lib.ffmpegpp_free.argtypes = [ctypes.c_void_p]
        self.pending = {}
        require(self.lib.ffmpegpp_init() == 0, "FFI init")
        until(lambda: self.poll())

    def poll(self):
        pointer = self.lib.ffmpegpp_poll()
        if not pointer:
            return None
        try:
            value = json.loads(ctypes.string_at(pointer))
        finally:
            self.lib.ffmpegpp_free(pointer)
        require(value.get("type") != "transport_error", "FFI lost response")
        if "id" in value:
            self.pending[value["id"]] = value
        return value

    def send(self, identity, action, params=None, raw=None):
        value = raw or json.dumps(dict(id=identity, action=action, params=params or {}))
        require(self.lib.ffmpegpp_request(value.encode()) == 0, "FFI admission: " + identity)

    def response(self, identity, timeout=10):
        def get():
            self.poll()
            return self.pending.pop(identity, None)
        return until(get, timeout)

    def call(self, identity, action, params=None):
        self.send(identity, action, params)
        return self.response(identity)

    def close(self):
        self.lib.ffmpegpp_shutdown()


def request(path, analyzer="loudness", timeout=120000):
    options = {
        "loudness": dict(target_i=-16, target_tp=-1.5, target_lra=7, dual_mono=False),
        "silence": dict(threshold_db=-45, min_silence_seconds=0.25),
        "crop": dict(black_threshold=24/255, sample_count=6),
    }[analyzer]
    return dict(input=str(path), input_type="video" if analyzer == "crop" else "audio",
                analysis=dict(id="guest-request", method="media.analyze", analyzer=analyzer,
                              stream=dict(type="video" if analyzer == "crop" else "audio", index=0), options=options),
                timeout_ms=timeout)


def safe_failure(reply, identity, code):
    require(reply.get("id") == identity and reply.get("success") is False, "failure correlation: " + str(reply))
    require(reply.get("error") == code and reply.get("error_code") == code and
            reply.get("error_stage") == "media.analysis", "sanitized analysis failure: " + str(reply))
    require(set(reply) == {"id", "success", "error", "error_code", "error_stage"}, "unexpected failure payload")


def metadata_regression(backend, root, ffmpeg):
    marker = "[Parsed_ashowinfo_2 @ 0x1] rate:48000 nb_samples:48000"
    multiline = ("first line\n" + marker + "\n[Parsed_loudnorm_4 @ 0x1] \n{\n"
                 '"input_i":"-10"\n}\n[Parsed_silencedetect_4 @ 0x1] silence_start: 0\n'
                 "[Parsed_showinfo_0 @ 0x1] config in time_base: 1/1000, frame_rate: 25/1\n"
                 "[Parsed_cropdetect_1 @ 0x1] x1:0 x2:319 y1:0 y2:239")
    clean = root / "metadata-clean.wav"
    subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-y", "-f", "lavfi", "-i",
                    r"aevalsrc=if(lt(t\,1)\,0.2*sin(2*PI*440*t)\,0):s=48000:d=2",
                    "-c:a", "pcm_s16le", str(clean)], check=True)
    variants = [(clean, None), (root / "metadata-single.wav", "comment=" + marker),
                (root / "metadata-multiline.mka", "comment=" + multiline),
                (root / "metadata-key.mka", "key\n" + marker + "=untrusted")]
    fake_source = "ffmpegpp_ffffffffffffffffffffffffffffffff"
    full_fake = ("[ashowinfo@" + fake_source + " @ 0x1] [info] n:0 pts:0 pts_time:0 fmt:s16 channels:1 "
                 "chlayout:mono rate:48000 nb_samples:48000 checksum:00000000 plane_checksums: [ 00000000 ]")
    variants.append((root / "metadata-named.mka", "comment=" + full_fake + "\n[loudnorm@" + fake_source +
                     ' @ 0x1] [info] \n{\n"input_i":"-10"\n}\n[silencedetect@' + fake_source +
                     " @ 0x1] [info] silence_start: 0\nNo such filter\nReinitializing filters"))
    if os.name == "posix":
        variants.append((root / (marker + ".wav"), "comment=ordinary"))
    evidence = {}
    for index, (path, metadata) in enumerate(variants):
        if metadata is not None:
            subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-y", "-i", str(clean),
                            "-c:a", "copy", "-metadata", metadata, str(path)], check=True)
        pcm = subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-i", str(path), "-map", "0:a:0",
                              "-f", "s16le", "-"], check=True, capture_output=True).stdout
        evidence[path.name] = dict(samples=len(pcm)//2, pcm_sha256=hashlib.sha256(pcm).hexdigest())
        for analyzer in ("loudness", "silence"):
            evidence[path.name][analyzer] = backend.call("metadata-" + str(index) + "-" + analyzer,
                                                        "plugin_analyze", request(path, analyzer))
    print("metadata regression evidence: " + json.dumps(evidence, sort_keys=True), flush=True)
    baseline = evidence[clean.name]
    for name, item in evidence.items():
        require(item["samples"] == 96000 and item["pcm_sha256"] == baseline["pcm_sha256"], "same PCM: " + name)
        for analyzer in ("loudness", "silence"):
            reply = item[analyzer]
            require(reply.get("success") and reply["data"]["status"] == "ok", "metadata analysis failed: " + str(reply))
            require(reply["data"] == baseline[analyzer]["data"], "metadata changed " + analyzer + ": " + name)
            require(reply["data"]["data"]["duration_seconds"] == 2, "metadata duration: " + name)
        trim = item["silence"]["data"]["data"]
        require(abs(trim["trim_end_seconds"]-1) <= 1/48000 and abs(trim["trailing_silence_seconds"]-1) <= 1/48000,
                "metadata tail must remain D2/R1/trailing1: " + name)
    print("same PCM with single/multiline metadata and forged metadata keys preserves D2/R1/trailing1", flush=True)


def crop_metadata_regression(backend, root, ffmpeg):
    clean, tagged = root / "metadata-bars.mkv", root / "metadata-bars-tagged.mkv"
    subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-y", "-f", "lavfi", "-i",
                    "color=c=white:s=256x160:r=10:d=4,pad=320:240:32:40:black", "-c:v", "ffv1", str(clean)], check=True)
    spoof = ("first line\n[Parsed_showinfo_0 @ 0x1] config in time_base: 1/1000, frame_rate: 25/1\n"
             "[Parsed_showinfo_0 @ 0x1] n:0 pts:0 pts_time:0 fmt:yuv420p s:320x240\n"
             "[Parsed_cropdetect_1 @ 0x1] x1:0 x2:319 y1:0 y2:239 w:320 h:240\n"
             "[showinfo@ffmpegpp_ffffffffffffffffffffffffffffffff @ 0x1] [info] "
             "config in time_base: 1/1000, frame_rate: 25/1\n"
             "[cropdetect@ffmpegpp_ffffffffffffffffffffffffffffffff @ 0x1] [info] "
             "x1:0 x2:319 y1:0 y2:239 w:320 h:240 x:0 y:0 pts:0 t:0 limit:0.09 crop=320:240:0:0\n"
             "No such filter\nReinitializing filters")
    subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-y", "-i", str(clean), "-c:v", "copy",
                    "-metadata", "comment=" + spoof, str(tagged)], check=True)
    evidence = {}
    for index, path in enumerate((clean, tagged)):
        digest = subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-i", str(path), "-map", "0:v:0",
                                 "-f", "hash", "-hash", "sha256", "-"], check=True, capture_output=True).stdout.decode().strip()
        reply = backend.call("metadata-crop-" + str(index), "plugin_analyze", request(path, "crop"))
        evidence[path.name] = dict(decoded_sha256=digest, reply=reply)
    print("crop metadata regression evidence: " + json.dumps(evidence, sort_keys=True), flush=True)
    baseline, actual = (evidence[p.name] for p in (clean, tagged))
    require(baseline["decoded_sha256"] == actual["decoded_sha256"], "metadata changed decoded video")
    require(baseline["reply"].get("success") and actual["reply"].get("success"), "crop metadata analysis failed")
    require(baseline["reply"]["data"] == actual["reply"]["data"], "metadata changed crop geometry")
    data = actual["reply"]["data"]["data"]
    require((data["x"], data["y"], data["w"], data["h"]) == (32, 40, 256, 160), "metadata crop bounds")


def malformed_record_regression(backend, root, args):
    wrapper = root / "malformed-ffmpeg"
    inputs = [str(root / "metadata-clean.wav"), str(root / "metadata-bars.mkv")]
    # Execute real FFmpeg, then damage only a real named measurement record. The
    # process still exits zero; the host must reject the incomplete/corrupt data.
    damage = root / "damage-record.py"
    damage.write_text("import subprocess,sys\nargs=sys.argv[1:]\n" +
        "p=subprocess.run([" + repr(args.ffmpeg) + "]+args,capture_output=True)\n" +
        "data=p.stderr\n" +
        "if '-vf' in args: data=data.replace(b' x1:',b' x1:broken',1)\n" +
        "else: data=data.replace(b' nb_samples:',b' nb_samples:broken',1)\n" +
        "sys.stdout.buffer.write(p.stdout)\nsys.stderr.buffer.write(data)\nsys.exit(p.returncode)\n")
    # Probe invocations exec the real tool directly. Python is only involved in
    # the intentionally damaged local-input work, outside the 3-second probe.
    wrapper.write_text('#!/bin/sh\nfor arg do\n case "$arg" in\n ' +
        "|".join(shlex.quote(path) for path in inputs) + ") exec " + shlex.quote(sys.executable) +
        " " + shlex.quote(str(damage)) + ' "$@";;\n esac\ndone\nexec ' + shlex.quote(args.ffmpeg) + ' "$@"\n')
    wrapper.chmod(0o700)
    backend.call("malformed-path", "set_paths", dict(ffmpeg=str(wrapper), ffprobe=args.ffprobe))
    caps = backend.call("malformed-caps", "plugin_capabilities")
    print("malformed wrapper capability evidence: " + json.dumps(caps, sort_keys=True), flush=True)
    require(set(caps["data"].get("media_analysis", {}).get("analyzers", [])) == {"loudness", "silence", "crop"},
            "malformed-record setup requires actual supported analyzers before corrupting data")
    for analyzer in ("loudness", "silence", "crop"):
        identity = "malformed-" + analyzer
        path = root / ("metadata-bars.mkv" if analyzer == "crop" else "metadata-clean.wav")
        reply = backend.call(identity, "plugin_analyze", request(path, analyzer))
        print("malformed real record evidence: " + json.dumps(reply, sort_keys=True), flush=True)
        safe_failure(reply, identity, "analysis_invalid_measurement")
    backend.call("restore-path", "set_paths", dict(ffmpeg=args.ffmpeg, ffprobe=args.ffprobe))
    backend.call("restore-caps", "plugin_capabilities")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--library", required=True)
    parser.add_argument("--ffmpeg", required=True)
    parser.add_argument("--ffprobe", required=True)
    args = parser.parse_args()
    backend = Backend(args.library)
    try:
        with tempfile.TemporaryDirectory(prefix="ffmpegpp-analysis-ffi-") as directory:
            root = Path(directory)
            tone = root / "tone.wav"
            queued = root / "queued.wav"
            subprocess.run([args.ffmpeg, "-v", "error", "-y", "-f", "lavfi", "-i",
                            "sine=sample_rate=48000:duration=3", "-c:a", "pcm_s16le", str(tone)], check=True)
            queued.write_bytes(tone.read_bytes())
            backend.call("paths", "set_paths", dict(ffmpeg=args.ffmpeg, ffprobe=args.ffprobe))
            caps = backend.call("caps", "plugin_capabilities")["data"]
            require(set(caps["media_analysis"]["analyzers"]) == {"loudness", "silence", "crop"}, "dynamic capabilities")
            metadata_regression(backend, root, args.ffmpeg)
            crop_metadata_regression(backend, root, args.ffmpeg)
            if os.name == "posix":
                malformed_record_regression(backend, root, args)
            result = backend.call("parent-task", "plugin_analyze", request(tone))
            require(result["id"] == "parent-task" and result["success"] and result["data"]["status"] == "ok", "FFI loudness route")
            require(set(result["data"]) == {"api_version", "analyzer", "stream", "status", "reason", "data"}, "closed result")
            require(str(root) not in json.dumps(result), "path leaked in success")
            bad = request(tone)
            bad["analysis"]["options"]["command"] = "secret"
            safe_failure(backend.call("unknown-field", "plugin_analyze", bad), "unknown-field", "invalid_host_request")
            raw = json.dumps(dict(id="duplicate", action="plugin_analyze", params=request(tone)))
            raw = raw.replace('"target_i": -16', '"target_i": -30,"target_i": -16')
            backend.send("duplicate", "plugin_analyze", raw=raw)
            safe_failure(backend.response("duplicate"), "duplicate", "invalid_host_request")
            safe_failure(backend.call("missing", "plugin_analyze", request(root / "missing.wav")), "missing", "analysis_invalid_input")
            print("FFI correlation, closed replies, duplicate keys and safe errors passed", flush=True)
            if os.name != "posix":
                print("POSIX executable wrapper/process-state controls skipped on this platform", flush=True)
                raise SystemExit(77)
            marker = root / "started.jsonl"
            wrapper = root / "slow-ffmpeg"
            # The wrapper only slows production local-input work; capability
            # probes still execute the real binary and all filters/options.
            wrapper.write_text("#!" + sys.executable + "\n" +
                "import json,os,sys\n" +
                "args=sys.argv[1:]\n" +
                "if '-i' in args and args[args.index('-i')+1] in " + repr([str(tone), str(queued)]) + ":\n" +
                " with open(" + repr(str(marker)) + ",'a') as out: out.write(json.dumps({'pid':os.getpid(),'input':args[args.index('-i')+1]})+'\\n')\n" +
                " args.insert(args.index('-i'),'-re')\n" +
                "os.execv(" + repr(args.ffmpeg) + ",[" + repr(args.ffmpeg) + "]+args)\n")
            wrapper.chmod(0o700)
            backend.call("slow-path", "set_paths", dict(ffmpeg=str(wrapper), ffprobe=args.ffprobe))
            backend.call("slow-caps", "plugin_capabilities")

            def records():
                return [json.loads(x) for x in marker.read_text().splitlines()] if marker.exists() else []

            def state(pid):
                try:
                    if sys.platform.startswith("linux"):
                        # A reaped child can disappear before open (ENOENT) or
                        # between open and read (ESRCH). Keep other errors visible.
                        status = Path("/proc") / str(pid) / "stat"
                        return status.read_text().rsplit(") ", 1)[1][0]
                    os.kill(pid, 0)
                    return "alive"
                except (FileNotFoundError, ProcessLookupError):
                    return None

            def started(count):
                return until(lambda: records()[count] if len(records()) > count else None)["pid"]

            backend.send("paused-parent", "plugin_analyze", request(tone))
            pid = started(0)
            require(backend.call("pause", "pause", dict(task_ids=["paused-parent"]))["success"], "pause admitted")
            if sys.platform.startswith("linux"):
                until(lambda: state(pid) == "T")
            require(backend.call("resume", "resume", dict(task_ids=["paused-parent"]))["success"], "resume admitted")
            until(lambda: state(pid) is not None and state(pid) != "T")
            require(len(records()) == 1, "resume restarted work")
            backend.call("pause-again", "pause", dict(task_ids=["paused-parent"]))
            if sys.platform.startswith("linux"):
                until(lambda: state(pid) == "T")
            backend.call("cancel-paused", "cancel", dict(task_ids=["paused-parent"]))
            safe_failure(backend.response("paused-parent"), "paused-parent", "cancelled")
            until(lambda: state(pid) is None)
            print("actual FFmpeg pause/resume/re-pause/cancel uses same PID and reaps child", flush=True)

            # Verify cancel-all against both a live child and an admitted queue
            # entry. Neither cancellation may carry over to the next request.
            count = len(records())
            backend.send("stop-active", "plugin_analyze", request(tone))
            pid = started(count)
            backend.send("stop-queued", "plugin_analyze", request(queued))
            require(backend.call("stop-all", "cancel")["success"], "cancel-all not admitted")
            safe_failure(backend.response("stop-active"), "stop-active", "cancelled")
            safe_failure(backend.response("stop-queued"), "stop-queued", "cancelled")
            until(lambda: state(pid) is None)
            require(len(records()) == count + 1, "cancelled queue request spawned FFmpeg")

            count = len(records())
            backend.send("deadline", "plugin_analyze", request(tone, timeout=900))
            pid = started(count)
            backend.call("pause-deadline", "pause", dict(task_ids=["deadline"]))
            if sys.platform.startswith("linux"):
                until(lambda: state(pid) == "T")
            safe_failure(backend.response("deadline"), "deadline", "analysis_timeout")
            until(lambda: state(pid) is None)

            count = len(records())
            backend.send("queue-holder", "plugin_analyze", request(tone))
            pid = started(count)
            backend.send("queue-expired", "plugin_analyze", request(queued, timeout=1))
            backend.call("stop-holder", "cancel", dict(task_ids=["queue-holder"]))
            safe_failure(backend.response("queue-holder"), "queue-holder", "cancelled")
            safe_failure(backend.response("queue-expired"), "queue-expired", "analysis_timeout")
            until(lambda: state(pid) is None)
            require(len(records()) == count+1, "expired queue request spawned FFmpeg")

            count = len(records())
            backend.send("stale-tools", "plugin_analyze", request(tone))
            pid = started(count)
            backend.call("replace-tools", "set_paths", dict(ffmpeg=args.ffmpeg, ffprobe=args.ffprobe))
            safe_failure(backend.response("stale-tools"), "stale-tools", "stale_invocation")
            until(lambda: state(pid) is None)
            backend.call("bad-tool", "set_paths", dict(ffmpeg=str(root / "missing-tool"), ffprobe=args.ffprobe))
            require("media_analysis" not in backend.call("unavailable", "plugin_capabilities")["data"], "missing tool advertised capability")
            print("paused deadline, queue deadline and changed-tool cancellation reap owned work; unavailable capability omitted", flush=True)
    finally:
        backend.close()


if __name__ == "__main__":
    main()

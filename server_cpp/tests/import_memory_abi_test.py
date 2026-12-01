#!/usr/bin/env python3
"""Measure and regress FPPX import admission through the real backend C ABI.

Usage: python3 tests/import_memory_abi_test.py /absolute/libffmpegpp.so --output /temporary/evidence
Each case runs in a fresh, resource-limited process. Linux RSS/HWM results describe
that Python+backend process, not GUI memory or a whole application process tree.
"""
import argparse
import csv
import ctypes
import gzip
import hashlib
import json
import os
from pathlib import Path
import resource
import signal
import struct
import subprocess
import sys
import time


def status(pid):
    values = {}
    try:
        for line in Path(f"/proc/{pid}/status").read_text().splitlines():
            key, _, value = line.partition(":")
            if key in {"VmRSS", "VmHWM", "VmSize", "Threads"}:
                values[key] = int(value.split()[0])
    except (FileNotFoundError, ProcessLookupError):
        pass
    return values


def envelope(payload, isize=None):
    compressed = bytearray(gzip.compress(payload, mtime=0))
    if isize is not None:
        compressed[-4:] = struct.pack("<I", isize)
    return b"FPPX" + bytes([1, 2, 3, 2, 1]) + struct.pack(">HI", 0, len(compressed)) + compressed


def child(library, root, case):
    lib = ctypes.CDLL(str(library))
    lib.ffmpegpp_init.restype = ctypes.c_int
    lib.ffmpegpp_request.argtypes = [ctypes.c_char_p]
    lib.ffmpegpp_request.restype = ctypes.c_int
    lib.ffmpegpp_poll.restype = ctypes.c_void_p
    lib.ffmpegpp_free.argtypes = [ctypes.c_void_p]
    lib.ffmpegpp_shutdown.restype = None
    assert lib.ffmpegpp_init() == 0

    def request(request_id, action, params):
        result = lib.ffmpegpp_request(json.dumps(dict(id=request_id, action=action, params=params)).encode())
        assert result == 0, (request_id, result)

    def collect(ids):
        wanted = set(ids)
        found = {}
        deadline = time.monotonic() + 10
        while wanted - found.keys() and time.monotonic() < deadline:
            pointer = lib.ffmpegpp_poll()
            if not pointer:
                time.sleep(0.001)
                continue
            try:
                message = json.loads(ctypes.string_at(pointer))
            finally:
                lib.ffmpegpp_free(pointer)
            if message.get("id") in wanted:
                assert message["id"] not in found, message
                found[message["id"]] = message
        assert found.keys() == wanted, (wanted, found)
        return found

    fixture = root / f"{case}.fppx"
    before = status(os.getpid())
    started = time.monotonic()
    result = {"case": case, "before_request": before}
    if case.startswith("forged-"):
        mib = int(case.split("-")[1])
        declared = mib * 1024**2 if mib else 3
        data = envelope(b"abc", declared)
        fixture.write_bytes(data)
        request("import", "fppx_legacy_import", {"path": str(fixture)})
        response = collect(["import"])["import"]
        assert response["success"] is False, response
        expected = "gzip 大小校验失败" if mib else "JSON 解析失败"
        assert expected in json.dumps(response, ensure_ascii=False), response
        result.update(input_bytes=len(data), declared_bytes=declared, response=response)
    else:
        # A real, bounded compressed configuration. It is deliberately large
        # enough to overlap request dispatch; native tests separately cancel at
        # deterministic file-read/inflate/JSON/PBKDF2 checkpoints.
        fixture.write_bytes(envelope(b'{"nodes":[],"padding":"' + b'x' * (4 * 1024**2) + b'"}'))
        ids = [f"import-{i}" for i in range(8 if case == "cancel-all" else 1)]
        for index, request_id in enumerate(ids):
            request(request_id, "fppx_import" if index % 2 else "fppx_legacy_import", {"path": str(fixture)})
        if case == "shutdown":
            shutdown_started = time.monotonic()
            lib.ffmpegpp_shutdown()
            result["shutdown_seconds"] = time.monotonic() - shutdown_started
            assert result["shutdown_seconds"] < 3, result
            result["responses"] = collect(ids)
            # Completion can win the race with shutdown; every outstanding
            # request must still produce a correlated terminal response.
            result["cancelled_count"] = sum(not response["success"] for response in result["responses"].values())
            result.update(after_reply=status(os.getpid()), rusage_peak_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss)
            print(json.dumps(result, ensure_ascii=False), flush=True)
            return
        request("cancel", "cancel", {"task_ids": ids} if case == "cancel-id" else {})
        responses = collect(ids + ["cancel"])
        for request_id in ids:
            response = responses[request_id]
            # An import that completed before cancel was submitted may succeed.
            # Native tests deterministically verify mid-stage cancellation.
            if not response["success"]:
                assert "取消" in json.dumps(response, ensure_ascii=False) or "内存预算" in json.dumps(response, ensure_ascii=False), response
        result["cancelled_count"] = sum(not responses[request_id]["success"] for request_id in ids)
        result["responses"] = responses
        fixture.write_bytes(envelope(b'{"nodes":[]}'))
        request("recovery", "fppx_import", {"path": str(fixture)})
        recovery = collect(["recovery"])["recovery"]
        assert recovery["success"], recovery
        result["recovery"] = recovery["success"]
    result.update(after_reply=status(os.getpid()), rusage_peak_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
                  elapsed_request_seconds=time.monotonic() - started)
    lib.ffmpegpp_shutdown()
    result["after_shutdown"] = status(os.getpid())
    print(json.dumps(result, ensure_ascii=False), flush=True)


def limits():
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    resource.setrlimit(resource.RLIMIT_AS, (2 * 1024**3, 2 * 1024**3))
    resource.setrlimit(resource.RLIMIT_CPU, (45, 45))


def measure(library, root):
    records = []
    for case in ("forged-0", "forged-32", "forged-128", "cancel-id", "cancel-all", "shutdown"):
        stdout = root / f"{case}.stdout.log"
        stderr = root / f"{case}.stderr.log"
        samples = root / f"{case}.rss.csv"
        with stdout.open("w") as out, stderr.open("w") as err, samples.open("w") as sample_file:
            env = dict(os.environ, TMPDIR=str(root), TEMP=str(root), TMP=str(root),
                       XDG_DATA_HOME=str(root / "data"), PYTHONDONTWRITEBYTECODE="1")
            command = [sys.executable, str(Path(__file__).resolve()), str(library), "--output", str(root), "--child", case]
            process = subprocess.Popen(command, stdout=out, stderr=err, stdin=subprocess.DEVNULL,
                                       env=env, start_new_session=True, preexec_fn=limits)
            writer = csv.DictWriter(sample_file, fieldnames=["seconds", "VmRSS", "VmHWM", "VmSize", "Threads"])
            writer.writeheader()
            started = time.monotonic()
            guard = None
            while True:
                now = time.monotonic()
                current = status(process.pid)
                writer.writerow(dict(seconds=round(now - started, 6), **current))
                if not guard and (now - started > 35 or current.get("VmRSS", 0) > 650 * 1024):
                    guard = "wall_timeout" if now - started > 35 else "rss_over_650MiB"
                    os.killpg(process.pid, signal.SIGKILL)
                pid, wait_status, usage = os.wait4(process.pid, os.WNOHANG)
                if pid:
                    process.returncode = os.waitstatus_to_exitcode(wait_status)
                    break
                time.sleep(0.01)
        record = dict(case=case, exit_code=process.returncode, guard=guard,
                      rss_peak_wait4_kib=usage.ru_maxrss, elapsed_seconds=time.monotonic() - started,
                      stdout=str(stdout), stderr=str(stderr), samples=str(samples))
        if stdout.stat().st_size:
            record["probe"] = json.loads(stdout.read_text().splitlines()[-1])
        records.append(record)
        print(json.dumps(record, ensure_ascii=False), flush=True)
        assert process.returncode == 0 and guard is None, record
    metadata = dict(library=str(library), library_sha256=hashlib.sha256(library.read_bytes()).hexdigest(),
                    platform=sys.platform, records=records,
                    limits=dict(address_space_bytes=2 * 1024**3, cpu_seconds=45, wall_seconds=35, rss_guard_kib=650 * 1024))
    (root / "results.json").write_text(json.dumps(metadata, ensure_ascii=False, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("library", type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--child", choices=["forged-0", "forged-32", "forged-128", "cancel-id", "cancel-all", "shutdown"])
    args = parser.parse_args()
    library = args.library.resolve(strict=True)
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=True)
    if args.child:
        child(library, root, args.child)
    else:
        if not sys.platform.startswith("linux"):
            parser.error("RSS measurement currently requires Linux /proc")
        measure(library, root)


if __name__ == "__main__":
    main()

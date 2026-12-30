#!/usr/bin/env python3
"""Identify compatible Actions compiler caches without persisting build trees."""
import hashlib
import os
from pathlib import Path
import subprocess
import sys


def command_output(*arguments):
    return subprocess.check_output(arguments, text=True, stderr=subprocess.STDOUT).strip()


def compiler_identity(environment):
    if environment["RUNNER_OS"] == "Windows":
        # setup_msvc.ps1 includes the selected compiler, toolset and Windows SDK.
        return environment["FPPX_MSVC_FINGERPRINT"]
    return "\n".join(command_output(environment.get(variable) or default, "--version")
                     for variable, default in (("CC", "cc"), ("CXX", "c++")))


def cache_prefix(scope, system, architecture, compiler, qt_version):
    identity = hashlib.sha256((compiler + "\n" + qt_version).encode()).hexdigest()[:20]
    return f"ffpp-cxx-v1-sccache0.23.0-{system}-{architecture}-{scope}-{identity}-"


def configure(scope, environment):
    prefix = cache_prefix(scope, environment["RUNNER_OS"], environment["RUNNER_ARCH"],
                          compiler_identity(environment), command_output("qmake", "-query", "QT_VERSION"))
    # A manual build can check out inputs.ref, which differs from github.sha.
    revision = command_output("git", "rev-parse", "HEAD")
    cache = (Path(environment["RUNNER_TEMP"]) / "ffpp-sccache").as_posix()
    with open(environment["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        output.write(f"prefix={prefix}\nrevision={revision}\n")
    with open(environment["GITHUB_ENV"], "a", encoding="utf-8") as output:
        output.write(f"SCCACHE_DIR={cache}\nSCCACHE_CACHE_SIZE=512M\n"
                     "SCCACHE_GHA_ENABLED=false\nSCCACHE_IGNORE_SERVER_IO_ERROR=1\n"
                     "SCCACHE_IDLE_TIMEOUT=0\n")
    print(f"Compiler cache family {prefix}\nSource revision {revision}")


if __name__ == "__main__":
    configure(sys.argv[1], os.environ)

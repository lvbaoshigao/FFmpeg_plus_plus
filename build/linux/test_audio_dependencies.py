"""Keep Linux playback dependencies present in both release paths.

These source-contract tests do not replace load/play/stop/dispose on Linux.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]


class AudioDependencyContract(unittest.TestCase):
    def test_every_linux_build_installs_mpv(self):
        workflows = {
            'build-release.yml': ('compile-linux-x64', 'compile-linux-arm64'),
            'debug-build.yml': ('debug-linux-x64', 'debug-linux-arm64'),
        }
        for name, jobs in workflows.items():
            source = (ROOT / '.github' / 'workflows' / name).read_text()
            for job in jobs:
                with self.subTest(workflow=name, job=job):
                    match = re.search(
                        rf'^  {re.escape(job)}:\n(.*?)(?=^  [a-zA-Z][\w-]*:|\Z)',
                        source, re.MULTILINE | re.DOTALL,
                    )
                    self.assertIsNotNone(match)
                    self.assertRegex(match.group(1), r'libmpv-dev\b')

    def test_every_deb_declares_runtime_library(self):
        for name in ('build-release.yml', 'debug-build.yml'):
            source = (ROOT / '.github' / 'workflows' / name).read_text()
            dependencies = re.findall(r'^\s+Depends: (.+)$', source, re.MULTILINE)
            with self.subTest(workflow=name):
                self.assertEqual(len(dependencies), 2)
                for line in dependencies:
                    self.assertIn('libmpv2 | libmpv1', line)

    def test_linux_keeps_system_allocator_before_plugins(self):
        source = (ROOT / 'ffmpegpp_gui' / 'linux' / 'CMakeLists.txt').read_text()
        self.assertIn('set(MIMALLOC_USE_STATIC_LIBS OFF CACHE BOOL', source)
        self.assertLess(source.index('set(MIMALLOC_USE_STATIC_LIBS OFF'),
                        source.index('include(flutter/generated_plugins.cmake)'))
        self.assertIn('unset(MIMALLOC_LIB CACHE)', source)


if __name__ == '__main__':
    unittest.main()

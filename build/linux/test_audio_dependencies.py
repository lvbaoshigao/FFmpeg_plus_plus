"""Keep Linux playback dependencies present in both release paths.

These source-contract tests do not replace load/play/stop/dispose on Linux.
"""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

from build_deb import build_deb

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

    @unittest.skipUnless(shutil.which('dpkg-deb'), 'requires dpkg-deb')
    def test_built_deb_keeps_optional_mpv_and_bundle_launcher(self):
        for arch, deb_arch in (('x64', 'amd64'), ('arm64', 'arm64')):
            with self.subTest(arch=arch), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                bundle = self._bundle(root)
                package = root / 'ffmpegpp.deb'
                build_deb(bundle, version='6.0.0-beta2', arch=arch, output=package, icon=None)
                fields = subprocess.check_output(
                    ['dpkg-deb', '--field', str(package)], text=True,
                )
                self.assertIn(f'Architecture: {deb_arch}\n', fields)
                self.assertIn('Version: 6.0.0-beta2\n', fields)
                dependencies = re.search(r'^Depends: (.+)$', fields, re.MULTILINE).group(1)
                self.assertIn('ffmpeg', dependencies)
                self.assertIn('libgtk-3-0', dependencies)
                self.assertNotIn('libmpv', dependencies)
                self.assertIn('Recommends: libmpv2 | libmpv1\n', fields)
                control = root / 'control'
                installed = root / 'installed'
                subprocess.run(['dpkg-deb', '--control', str(package), str(control)], check=True)
                subprocess.run(['dpkg-deb', '--extract', str(package), str(installed)], check=True)
                self.assertFalse((control / 'postinst').exists())
                launcher = installed / 'usr/bin/ffmpegpp'
                self.assertEqual(launcher.read_text(), '#!/bin/sh\nexec /opt/ffmpegpp/ffmpegpp "$@"\n')
                self.assertTrue(launcher.stat().st_mode & 0o111)
                desktop = installed / 'usr/share/applications/ffmpegpp.desktop'
                self.assertIn('Exec=/usr/bin/ffmpegpp\n', desktop.read_text())
                packaged = installed / 'opt/ffmpegpp'
                self.assertEqual((packaged / 'ffmpegpp').read_bytes(), (bundle / 'ffmpegpp').read_bytes())
                self.assertTrue((packaged / 'ffmpegpp').stat().st_mode & 0o111)
                self.assertTrue((packaged / 'lib/libffmpegpp.so').is_symlink())
                self.assertEqual((packaged / 'lib/libffmpegpp.so').read_bytes(), b'backend fixture')

    def test_package_builder_rejects_missing_bundle_launcher(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            bundle = self._bundle(root)
            (bundle / 'ffmpegpp').unlink()
            with self.assertRaisesRegex(FileNotFoundError, 'missing ffmpegpp$'):
                build_deb(bundle, version='6.0.0-beta2', arch='x64', output=root / 'bad.deb', icon=None)

    @staticmethod
    def _bundle(root):
        bundle = root / 'bundle with spaces'
        (bundle / 'lib').mkdir(parents=True)
        for name in ('ffmpegpp', 'ffmpegpp_gui'):
            program = bundle / name
            program.write_text('#!/bin/sh\nexit 0\n')
            program.chmod(0o755)
        (bundle / 'lib/libffmpegpp.so.6').write_bytes(b'backend fixture')
        (bundle / 'lib/libffmpegpp.so').symlink_to('libffmpegpp.so.6')
        return bundle

    def test_linux_jobs_verify_bundle_and_use_shared_deb_builder(self):
        expectations = {
            'build-release.yml': ('compile-linux-x64', 'compile-linux-arm64'),
            'debug-build.yml': ('debug-linux-x64', 'debug-linux-arm64'),
        }
        for name, jobs in expectations.items():
            source = (ROOT / '.github' / 'workflows' / name).read_text()
            for job in jobs:
                match = re.search(
                    rf'^  {re.escape(job)}:\n(.*?)(?=^  [a-zA-Z][\w-]*:\n|\Z)',
                    source, re.MULTILINE | re.DOTALL,
                )
                self.assertIsNotNone(match)
                block = match.group(1)
                arch = 'x64' if 'x64' in job else 'arm64'
                self.assertIn(
                    f'check_bundle.py --bundle output --arch {arch} --smoke',
                    block,
                )
            self.assertGreaterEqual(source.count('build/linux/build_deb.py'), 2)

    def test_linux_keeps_system_allocator_before_plugins(self):
        source = (ROOT / 'ffmpegpp_gui' / 'linux' / 'CMakeLists.txt').read_text()
        self.assertIn('set(MIMALLOC_USE_STATIC_LIBS OFF CACHE BOOL', source)
        self.assertLess(source.index('set(MIMALLOC_USE_STATIC_LIBS OFF'),
                        source.index('include(flutter/generated_plugins.cmake)'))
        self.assertIn('unset(MIMALLOC_LIB CACHE)', source)


if __name__ == '__main__':
    unittest.main()
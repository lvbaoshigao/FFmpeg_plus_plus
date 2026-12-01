"""Linux runner preview guard tests with real child processes, no GUI/audio.

All children are owned by these tests and are forcibly collected on failure.
"""
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]


def alive(pid):
    try:
        # Reparented zombies are exited, not media processes still doing work.
        state = Path(f'/proc/{pid}/stat').read_text().split(') ', 1)[1].split()[0]
        return state not in ('Z', 'X')
    except FileNotFoundError:
        return False


@unittest.skipUnless(sys.platform == 'linux', 'Linux parent-death supervision')
class PreviewChildGuardTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        compiler = os.environ.get('CXX') or shutil.which('c++')
        if not compiler:
            raise unittest.SkipTest('A C++ compiler is required')
        cls.temp = tempfile.TemporaryDirectory(prefix='ffmpegpp-preview-guard-')
        cls.base = Path(cls.temp.name)
        cls.binary = cls.base / 'preview-guard'
        source = cls.base / 'guard.cc'
        source.write_text(
            '#include "preview_child.h"\n'
            'int main(int argc,char** argv) {'
            ' return ffmpegpp_run_preview_child(argc,argv); }\n'
        )
        subprocess.run([compiler, '-std=c++17', '-Wall', '-Wextra', '-Werror',
                        '-I', str(ROOT / 'ffmpegpp_gui/linux/runner'),
                        str(source), '-o', str(cls.binary)],
                       check=True, timeout=30, capture_output=True)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def invoke(self, parent, executable, *arguments):
        return subprocess.run([str(self.binary), '--ffmpegpp-preview-child',
                               str(parent), executable, *arguments],
                              capture_output=True, timeout=5)

    def test_rejects_wrong_parent_before_exec(self):
        result = self.invoke(os.getpid() + 1000000, '/bin/true')
        self.assertEqual(result.returncode, 125)

    def test_rejects_relative_executable(self):
        self.assertEqual(self.invoke(os.getpid(), 'true').returncode, 125)

    def test_exec_owns_group_and_has_no_interactive_stdin(self):
        result = self.invoke(
            os.getpid(), sys.executable, '-c',
            'import json,os; print(json.dumps([os.getpid(),os.getpgrp(),os.getsid(0),os.read(0,1).decode()]))',
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        pid, group, session, stdin = json.loads(result.stdout)
        self.assertEqual((pid, pid, ''), (group, session, stdin))

    def test_abrupt_parent_exit_kills_media_child(self):
        with tempfile.TemporaryDirectory(dir=self.base) as folder:
            ready = Path(folder) / 'ready.json'
            launcher_code = (
                'import os,subprocess,sys,signal; '
                'p=subprocess.Popen([sys.argv[1],"--ffmpegpp-preview-child",str(os.getpid()),'
                'sys.executable,"-c",sys.argv[3],sys.argv[2]], stdin=subprocess.DEVNULL); '
                'signal.pause()'
            )
            child_code = (
                'import json,os,pathlib,signal,sys; '
                'pathlib.Path(sys.argv[1]).write_text(json.dumps({"pid":os.getpid(),"group":os.getpgrp()})); '
                'signal.pause()'
            )
            launcher = subprocess.Popen([sys.executable, '-c', launcher_code,
                                         str(self.binary), str(ready), child_code],
                                        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
            child_pid = None
            try:
                deadline = time.monotonic() + 5
                while not ready.exists() and launcher.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.01)
                self.assertTrue(ready.exists(), 'supervised child did not start')
                data = json.loads(ready.read_text())
                child_pid = data['pid']
                self.assertEqual(child_pid, data['group'])
                self.assertTrue(alive(child_pid))
                launcher.kill()
                launcher.wait(timeout=5)
                deadline = time.monotonic() + 3
                while alive(child_pid) and time.monotonic() < deadline:
                    time.sleep(0.01)
                self.assertFalse(alive(child_pid), 'media child survived its parent')
            finally:
                if launcher.poll() is None:
                    launcher.kill()
                launcher.communicate(timeout=5)
                if child_pid and alive(child_pid):
                    os.killpg(child_pid, signal.SIGKILL)


if __name__ == '__main__':
    unittest.main()

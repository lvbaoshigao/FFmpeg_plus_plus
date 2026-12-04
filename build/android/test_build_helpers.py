#!/usr/bin/env python3
"""Focused build-script tests. No Flutter, FFmpeg, or Android compilation."""
import base64
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parent
ROOT = SCRIPTS.parent.parent


def load_properties_helper():
    spec = importlib.util.spec_from_file_location('local_properties', SCRIPTS / 'configure_local_properties.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def load_signing_helper():
    spec = importlib.util.spec_from_file_location('signing_properties', SCRIPTS / 'write_keystore_properties.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class BuildHelpers(unittest.TestCase):
    def setUp(self):
        self.workspace = tempfile.TemporaryDirectory(prefix='ffmpegpp-build helpers-')
        self.addCleanup(self.workspace.cleanup)
        self.root = Path(self.workspace.name)
        self.env = os.environ.copy()
        self.env.update({
            'FFMPEGPP_ROOT': str(self.root),
            'FFMPEGPP_CACHE': str(self.root / 'cache'),
            'GRADLE_USER_HOME': str(self.root),
            'FFMPEGPP_RETRY_MAX_ATTEMPTS': '3',
            'FFMPEGPP_RETRY_BASE_DELAY': '0',
            'TMPDIR': str(self.root),
        })

    def fake_gradle(self, failures=0, code=37, message='HTTP 429 Too Many Requests'):
        state = self.root / 'attempts'
        arguments = self.root / 'gradle-arguments.json'
        self.env.update({'FAKE_ATTEMPTS': str(state), 'FAKE_ARGUMENTS': str(arguments)})
        script = self.root / 'fake-gradle'
        script.write_text('\n'.join([
            '#!' + sys.executable,
            'import json, os, sys',
            'from pathlib import Path',
            'state = Path(os.environ["FAKE_ATTEMPTS"])',
            'count = int(state.read_text()) + 1 if state.exists() else 1',
            'state.write_text(str(count))',
            'Path(os.environ["FAKE_ARGUMENTS"]).write_text(json.dumps(sys.argv[1:]))',
            f'if count <= {failures}:',
            f'    print({message!r}, flush=True)',
            f'    raise SystemExit({code})',
            'print("mock Gradle success")',
            '',
        ]))
        script.chmod(0o755)
        return script, state, arguments

    def retry(self, command, *args):
        return subprocess.run([
            'bash', '-c',
            'set -euo pipefail; source "$1"; shift; ffmpegpp_gradle_retry "$@"',
            '_', str(SCRIPTS / 'gradle_retry.sh'), str(command), *args,
        ], env=self.env, capture_output=True, text=True, timeout=15)

    def test_transient_failure_preserves_code_and_then_succeeds(self):
        script, state, arguments = self.fake_gradle(failures=1)
        result = self.retry(script, '--init-script', '/path with spaces/repository.gradle')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(state.read_text(), '2')
        self.assertIn('failed (rc=37)', result.stderr)
        self.assertNotIn('failed (rc=0)', result.stderr)
        self.assertEqual(json.loads(arguments.read_text()), ['--init-script', '/path with spaces/repository.gradle'])

    def test_nontransient_failure_is_not_retried(self):
        script, state, _ = self.fake_gradle(failures=5, code=23, message='e: Unknown Kotlin symbol')
        result = self.retry(script)
        self.assertEqual(result.returncode, 23)
        self.assertEqual(state.read_text(), '1')
        self.assertNotIn('retrying in', result.stderr)

    def test_exhausted_retries_preserve_the_last_exit(self):
        script, state, _ = self.fake_gradle(failures=5, code=41)
        result = self.retry(script)
        self.assertEqual(result.returncode, 41)
        self.assertEqual(state.read_text(), '3')
        self.assertEqual(result.stderr.count('retrying in'), 2)
        self.assertIn('last rc=41', result.stderr)

    def test_invalid_retry_configuration_fails_before_the_command(self):
        script, state, _ = self.fake_gradle()
        self.env['FFMPEGPP_RETRY_MAX_ATTEMPTS'] = '0'
        result = self.retry(script)
        self.assertEqual(result.returncode, 2)
        self.assertFalse(state.exists())

    def test_environment_preserves_flutter_action_cache_and_explicit_override(self):
        self.env['PUB_CACHE'] = str(self.root / 'action cache')
        command = ['bash', '-c', 'source "$1"; printf "%s" "$PUB_CACHE"', '_', str(SCRIPTS / 'env.sh')]
        result = subprocess.run(command, env=self.env, capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout, self.env['PUB_CACHE'])
        self.env['FFMPEGPP_PUB_CACHE'] = str(self.root / 'explicit cache')
        result = subprocess.run(command, env=self.env, capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout, self.env['FFMPEGPP_PUB_CACHE'])

    def test_all_entrypoint_runs_checked_in_scripts_without_executable_bits(self):
        script = self.root / 'build/build_all.sh'
        script.parent.mkdir()
        script.write_bytes((ROOT / 'build/build_all.sh').read_bytes())
        trace = self.root / 'build-order'
        self.env['BUILD_ALL_TRACE'] = str(trace)
        for relative, target in [('build_desktop.sh', 'desktop'), ('android/build_apk.sh', 'android')]:
            child = script.parent / relative
            child.parent.mkdir(exist_ok=True)
            child.write_text(f'#!/usr/bin/env bash\necho {target} >> "$BUILD_ALL_TRACE"\n')
            child.chmod(0o644)
        for mode, expected in [('desktop', ['desktop']), ('android', ['android']), ('all', ['desktop', 'android'])]:
            with self.subTest(mode=mode):
                trace.write_text('')
                result = subprocess.run(['bash', str(script), mode], env=self.env,
                                        capture_output=True, text=True, timeout=15)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(trace.read_text().splitlines(), expected)

    def test_linux_launcher_preserves_system_data_dirs_and_arguments(self):
        launcher = self.root / 'ffmpegpp'
        template = ROOT / 'ffmpegpp_gui/linux/runner/ffmpegpp_launcher.sh.in'
        launcher.write_text(template.read_text().replace('@BINARY_NAME@', 'capture-launch'))
        launcher.chmod(0o755)
        capture = self.root / 'capture-launch'
        capture.write_text('\n'.join([
            '#!' + sys.executable,
            'import json, os, sys',
            'print(json.dumps([os.environ["XDG_DATA_DIRS"], sys.argv[1:]]))',
            '',
        ]))
        capture.chmod(0o755)
        for configured in [None, '', '/custom/share:/other share']:
            with self.subTest(configured=configured):
                environment = self.env.copy()
                if configured is None:
                    environment.pop('XDG_DATA_DIRS', None)
                else:
                    environment['XDG_DATA_DIRS'] = configured
                args = ['file with spaces.mp4', '视频.mov']
                result = subprocess.run([str(launcher), *args], env=environment,
                                        capture_output=True, text=True, check=True)
                data_dirs, actual_args = json.loads(result.stdout)
                inherited = configured or '/usr/local/share:/usr/share'
                self.assertEqual(data_dirs, f'{self.root}/share:{inherited}')
                self.assertEqual(actual_args, args)

    def test_macos_build_uses_native_cpu_count_and_stages_backend(self):
        script = self.root / 'build/build_desktop.sh'
        script.parent.mkdir()
        script.write_bytes((ROOT / 'build/build_desktop.sh').read_bytes())
        tools = self.root / 'tools'
        tools.mkdir()
        commands = self.root / 'desktop-commands.jsonl'
        self.env.update({'PATH': str(tools) + os.pathsep + self.env['PATH'],
                         'DESKTOP_COMMANDS': str(commands)})
        common = [
            '#!' + sys.executable,
            'import json, os, sys',
            'from pathlib import Path',
            'root = Path(os.environ["FFMPEGPP_ROOT"])',
            'with open(os.environ["DESKTOP_COMMANDS"], "a") as log:',
            '    log.write(json.dumps([Path(sys.argv[0]).name, sys.argv[1:]]) + "\\n")',
        ]
        behaviors = {
            'cmake': [
                'if sys.argv[1] == "--build":',
                '    build = Path(sys.argv[2]); build.mkdir(parents=True, exist_ok=True)',
                '    (build / "libffmpegpp.dylib").write_text("backend fixture")',
            ],
            'sysctl': ['print(6)'],
            'nproc': ['raise SystemExit(99)'],
            'strip': [],
            'flutter': [
                'if sys.argv[1] == "build":',
                '    app = root / "ffmpegpp_gui/build/macos/Build/Products/Release/ffmpegpp_gui.app"',
                '    (app / "Contents/MacOS").mkdir(parents=True)',
                '    framework = app / "Contents/Frameworks/App.framework/App"',
                '    framework.parent.mkdir(parents=True); framework.write_text("AOT fixture")',
                '    config = root / "ffmpegpp_gui/macos/Flutter/ephemeral/Flutter-Generated.xcconfig"',
                '    config.parent.mkdir(parents=True); config.write_text("TRACK_WIDGET_CREATION=false\\n")',
            ],
        }
        for name, behavior in behaviors.items():
            executable = tools / name
            executable.write_text('\n'.join(common + behavior) + '\n')
            executable.chmod(0o755)
        (self.root / 'ffmpegpp_gui').mkdir()
        result = subprocess.run(['bash', str(script), 'macos'], env=self.env,
                                capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        calls = [json.loads(line) for line in commands.read_text().splitlines()]
        self.assertIn(['sysctl', ['-n', 'hw.ncpu']], calls)
        self.assertFalse(any(name == 'nproc' for name, _ in calls))
        build_calls = [args for name, args in calls if name == 'cmake' and args[0] == '--build']
        self.assertEqual(build_calls, [['--build', str(self.root / 'server_cpp/build_macos'), '-j6']])
        backend = self.root / 'ffmpegpp_gui/build/macos/Build/Products/Release/ffmpegpp_gui.app/Contents/MacOS/libffmpegpp.dylib'
        self.assertEqual(backend.read_text(), 'backend fixture')

    def package_config(self, packages):
        path = self.root / 'ffmpegpp_gui/.dart_tool/package_config.json'
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps({'packages': packages}))
        return path

    def test_split_picker_patches_only_the_legacy_android_implementation(self):
        facade = self.root / 'pub cache/file_picker-13.4.0'
        implementation = self.root / 'pub cache/android_file_picker-2.2.0'
        legacy = implementation / 'android/build.gradle.kts'
        legacy.parent.mkdir(parents=True)
        facade.mkdir(parents=True)
        legacy.write_text('android {\n    compileSdk = 34\n}\n')
        self.package_config([
            {'name': 'file_picker', 'rootUri': facade.as_uri()},
            {'name': 'android_file_picker', 'rootUri': implementation.as_uri()},
        ])
        command = ['bash', str(SCRIPTS / 'patch_pubcache.sh')]
        first = subprocess.run(command, env=self.env, capture_output=True, text=True, check=True)
        self.assertIn('compileSdk = 36', legacy.read_text())
        self.assertNotIn('WARN:', first.stderr)
        second = subprocess.run(command, env=self.env, capture_output=True, text=True, check=True)
        self.assertIn('needs no legacy patch', second.stdout)
        legacy.write_text('android {\n    compileSdk = 37\n}\n')
        subprocess.run(command, env=self.env, capture_output=True, check=True)
        self.assertIn('compileSdk = 37', legacy.read_text())

    def test_properties_preserve_version_and_unrelated_keys(self):
        android = self.root / 'android'
        flutter = self.root / 'Flutter SDK'
        sdk = self.root / 'Android SDK'
        android.mkdir()
        sdk.mkdir()
        (flutter / 'packages/flutter_tools/gradle').mkdir(parents=True)
        local = android / 'local.properties'
        local.write_text('sdk.dir=/old/sdk\nflutter.sdk=/old/flutter\nflutter.versionCode=42\nflutter.buildMode=release\n')
        load_properties_helper().configure(android, flutter, sdk)
        actual = local.read_text()
        self.assertIn(f'sdk.dir={sdk}', actual)
        self.assertIn(f'flutter.sdk={flutter}', actual)
        self.assertIn('flutter.versionCode=42', actual)
        self.assertEqual(actual.count('sdk.dir='), 1)
        self.assertEqual(actual.count('flutter.sdk='), 1)

    def prepare_apk_fixture(self, pub_code=0):
        app = self.root / 'ffmpegpp_gui'
        android = app / 'android'
        android.mkdir(parents=True)
        self.package_config([])
        dist = self.root / 'cache/dist'
        dist.mkdir(parents=True)
        for name in ['libffmpegpp.so', 'libffmpeg.so', 'libffprobe.so']:
            content = 'mock binary h264_mediacodec'
            if name == 'libffmpegpp.so':
                content += ' plugin_capabilities plugin_set_root plugin_invoke'
            (dist / name).write_text(content)
        flutter = self.root / 'Flutter SDK'
        (flutter / 'packages/flutter_tools/gradle').mkdir(parents=True)
        (flutter / 'bin').mkdir()
        executable = flutter / 'bin/flutter'
        executable.write_text(f'#!/usr/bin/env bash\nexit {pub_code}\n')
        executable.chmod(0o755)
        sdk = self.root / 'Android SDK'
        sdk.mkdir()
        self.env.update({'FLUTTER_BIN': str(flutter / 'bin'), 'ANDROID_HOME': str(sdk)})
        command, state, arguments = self.fake_gradle()
        wrapper = android / 'gradlew'
        wrapper.write_bytes(command.read_bytes())
        wrapper.chmod(0o755)
        return android, state, arguments

    def test_keystore_writer_escapes_java_properties_values_and_locks_permissions(self):
        helper = load_signing_helper()
        output = self.root / 'android/key.properties'
        keystore = self.root / 'runner temp/ffmpegpp-release.jks'
        payload = b'fake keystore fixture only'
        values = {
            'FFMPEGPP_ANDROID_KEYSTORE_BASE64': base64.b64encode(payload).decode('ascii'),
            'FFMPEGPP_ANDROID_KEYSTORE_PASSWORD': ' leading\\path\nsecond\tpart\rend\f!',
            'FFMPEGPP_ANDROID_KEY_ALIAS': ' alias:=#!\\雪',
            'FFMPEGPP_ANDROID_KEY_PASSWORD': 'value with spaces',
        }
        helper.write_signing_inputs(output, keystore, values)
        content = output.read_text(encoding='ascii')
        self.assertIn('keyAlias=\\ alias\\:\\=\\#\\!\\\\\\u96ea\n', content)
        self.assertIn('keyPassword=value with spaces\n', content)
        self.assertIn('storePassword=\\ leading\\\\path\\nsecond\\tpart\\rend\\f\\!\n', content)
        self.assertIn(f'storeFile={keystore.resolve()}\n', content)
        self.assertEqual(keystore.read_bytes(), payload)
        self.assertEqual(output.stat().st_mode & 0o777, 0o600)
        self.assertEqual(keystore.stat().st_mode & 0o777, 0o600)
        self.assertNotIn('secret', content.lower())

    def test_keystore_writer_rejects_missing_or_invalid_credentials(self):
        helper = load_signing_helper()
        output = self.root / 'android/key.properties'
        keystore = self.root / 'runner temp/ffmpegpp-release.jks'
        with self.assertRaisesRegex(ValueError, 'missing required'):
            helper.write_signing_inputs(output, keystore, {})
        with self.assertRaisesRegex(ValueError, 'valid base64'):
            helper.write_signing_inputs(output, keystore, {
                'FFMPEGPP_ANDROID_KEYSTORE_BASE64': 'not base64!',
                'FFMPEGPP_ANDROID_KEYSTORE_PASSWORD': 'store',
                'FFMPEGPP_ANDROID_KEY_ALIAS': 'alias',
                'FFMPEGPP_ANDROID_KEY_PASSWORD': 'key',
            })
        self.assertFalse(output.exists())
        self.assertFalse(keystore.exists())

    def test_release_workflow_requires_production_android_signing_secrets(self):
        workflow = (ROOT / '.github/workflows/build-release.yml').read_text()
        for secret in ('ANDROID_KEYSTORE_BASE64', 'ANDROID_KEYSTORE_PASSWORD',
                       'ANDROID_KEY_ALIAS', 'ANDROID_KEY_PASSWORD'):
            with self.subTest(secret=secret):
                self.assertIn(f'secrets.{secret}', workflow)
        self.assertIn('Configure Android release signing', workflow)
        self.assertIn('missing required Android release signing secret', workflow)
        self.assertIn('refusing to build an unsigned/debug-signed release', workflow)
        self.assertIn('build/android/write_keystore_properties.py', workflow)
        self.assertIn('Cleanup Android release signing inputs', workflow)
        self.assertIn('if: always()', workflow)
        self.assertIn('assembleRelease', (SCRIPTS / 'build_apk.sh').read_text())

    def test_android_x264_source_is_commit_and_checksum_pinned(self):
        script = (SCRIPTS / 'build_ffmpeg.sh').read_text()
        commit = '0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee'
        digest = 'd0967a1348c85dfde363bb52610403be898171493100561efa0dd05d5fd1ae50'
        self.assertIn(f'X264_COMMIT="{commit}"', script)
        self.assertIn(f'X264_SHA256="{digest}"', script)
        self.assertIn('fetch --sha256 "$X264_SHA256" x264.tar.gz', script)
        self.assertIn('X264_SOURCE_ID="$X264_COMMIT:$X264_SHA256"', script)
        self.assertIn('"$PREFIX/lib/libx264.a.ffmpegpp-source"', script)
        self.assertIn(f'videolan/x264/-/archive/$X264_COMMIT/x264-$X264_COMMIT.tar.gz', script)
        self.assertIn(f'mirror/x264/archive/$X264_COMMIT/x264-$X264_COMMIT.tar.gz', script)
        self.assertNotIn('videolan/x264/-/archive/master/', script)
        self.assertNotIn('mirror/x264/archive/refs/heads/master', script)
        self.assertIn('sha256_matches "$expected_sha256" "$out"', script)

    def test_android_ffmpeg_cache_tracks_the_linked_x264_source(self):
        script = (SCRIPTS / 'build_ffmpeg.sh').read_text()
        section = script.split('# ── 5. ffmpeg ──', 1)[1].split('# ── 6. 拷贝', 1)[0]
        # Exercise the actual guard with otherwise valid old FFmpeg artifacts.
        # fetch exits immediately, before any download/configure/compilation.
        with tempfile.TemporaryDirectory(prefix='ffmpegpp-ffmpeg-cache-') as temporary:
            root = Path(temporary)
            prefix = root / 'prefix'
            (prefix / 'bin').mkdir(parents=True)
            for name in ('ffmpeg', 'ffprobe'):
                (prefix / 'bin' / name).write_text('installed FFmpeg fixture')
            (root / 'dist').mkdir()
            for name in ('libffmpeg.so', 'libffprobe.so'):
                (root / 'dist' / name).write_text('libwebp h264_mediacodec')
            toolchain = root / 'toolchain'
            (toolchain / 'bin').mkdir(parents=True)
            readelf = toolchain / 'bin/llvm-readelf'
            readelf.write_text('#!/usr/bin/env bash\n'
                               'if [ "$1" = "-lW" ]; then\n'
                               '  echo "Requesting program interpreter: /system/bin/linker64"\n'
                               'fi\nexit 0\n')
            readelf.chmod(0o755)
            environment = self.env.copy()
            environment.update({'BUILD': str(root), 'PREFIX': str(prefix),
                                'TOOLCHAIN': str(toolchain), 'X264_SOURCE_ID': 'current-x264-source'})
            stamp = prefix / 'bin/ffmpeg.ffmpegpp-x264-source'
            for source_id, expected_code in ((None, 97), ('old-x264-source', 97),
                                              ('current-x264-source', 0)):
                with self.subTest(source_id=source_id):
                    if source_id is not None:
                        stamp.write_text(source_id + '\n')
                    result = subprocess.run([
                        'bash', '-c',
                        'set -euo pipefail; log() { echo "$*"; }; '
                        'fetch() { echo rebuild-required; exit 97; }; eval "$1"',
                        '_', section,
                    ], env=environment, capture_output=True, text=True, timeout=15)
                    self.assertEqual(result.returncode, expected_code, result.stdout + result.stderr)
                    self.assertIn('ffmpeg cached' if expected_code == 0 else 'rebuild-required',
                                  result.stdout)

    def test_apk_entrypoint_generates_paths_and_passes_the_init_policy(self):
        android, state, arguments = self.prepare_apk_fixture()
        result = subprocess.run(['bash', str(SCRIPTS / 'build_apk.sh')], env=self.env,
                                capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(state.read_text(), '1')
        args = json.loads(arguments.read_text())
        self.assertIn('-Ptarget-platform=android-arm64', args)
        self.assertEqual(args[args.index('--init-script') + 1], str(SCRIPTS / 'gradle-repositories.init.gradle'))
        self.assertIn('flutter.sdk=', (android / 'local.properties').read_text())

    def test_apk_rejects_missing_plugin_backend_before_gradle(self):
        _, state, _ = self.prepare_apk_fixture()
        (self.root / 'cache/dist/libffmpegpp.so').unlink()
        result = subprocess.run(['bash', str(SCRIPTS / 'build_apk.sh')], env=self.env,
                                capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 1)
        self.assertIn('build_ffmpeg.sh', result.stderr)
        self.assertFalse(state.exists())

    def test_apk_rejects_backend_with_disabled_plugin_runtime(self):
        _, state, _ = self.prepare_apk_fixture()
        backend = self.root / 'cache/dist/libffmpegpp.so'
        backend.write_text(
            'plugin_capabilities plugin_set_root plugin_invoke '
            'WAMR is unavailable in this backend build'
        )
        result = subprocess.run(['bash', str(SCRIPTS / 'build_apk.sh')], env=self.env,
                                capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 1)
        self.assertIn('关闭了插件支持', result.stderr)
        self.assertFalse(state.exists())

    def test_pub_failure_stops_before_gradle(self):
        _, state, _ = self.prepare_apk_fixture(pub_code=17)
        result = subprocess.run(['bash', str(SCRIPTS / 'build_apk.sh')], env=self.env,
                                capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 17, result.stdout + result.stderr)
        self.assertFalse(state.exists())


@unittest.skipUnless(os.environ.get('FFMPEGPP_TEST_GRADLE'), 'Set FFMPEGPP_TEST_GRADLE for the tiny Gradle composite fixture')
class GradleRepositories(unittest.TestCase):
    def test_mirror_first_in_root_and_included_builds(self):
        with tempfile.TemporaryDirectory(prefix='ffmpegpp-gradle-repos-') as temporary:
            root = Path(temporary)
            included = root / 'included'
            included.mkdir()
            (root / 'settings.gradle').write_text(
                "rootProject.name = 'root'\nincludeBuild('included')\ngradle.ext.fixtureSettings = settings\n")
            (included / 'settings.gradle').write_text(
                "rootProject.name = 'included'\n"
                "dependencyResolutionManagement { repositoriesMode.set(RepositoriesMode.PREFER_SETTINGS); repositories { mavenCentral() } }\n"
                "gradle.ext.fixtureSettings = settings\n")
            build = '''
                buildscript { repositories { mavenCentral() } }
                if (gradle.ext.fixtureSettings.dependencyResolutionManagement.repositoriesMode.get() == RepositoriesMode.PREFER_PROJECT) {
                    repositories { mavenCentral() }
                }
                tasks.register('verifyRepositories') {
                    doLast {
                        def config = gradle.ext.fixtureSettings
                        def expected = 'ffmpegppMavenCentralMirror'
                        assert config.pluginManagement.repositories.first().name == expected
                        assert config.pluginManagement.repositories.any { it.name == 'Gradle Central Plugin Repository' }
                        assert config.pluginManagement.repositories.any { it.name == 'Google' }
                        assert project.buildscript.repositories.first().name == expected
                        assert config.dependencyResolutionManagement.repositories.first().name == expected
                        if (config.dependencyResolutionManagement.repositoriesMode.get() == RepositoriesMode.PREFER_PROJECT) {
                            assert project.repositories.first().name == expected
                        }
                        println('VERIFIED ' + project.name)
                    }
                }
            '''
            (root / 'build.gradle').write_text(build)
            (included / 'build.gradle').write_text(build)
            result = subprocess.run([
                os.environ['FFMPEGPP_TEST_GRADLE'], '-p', str(root), '--no-daemon', '--offline',
                '--init-script', str(SCRIPTS / 'gradle-repositories.init.gradle'),
                'verifyRepositories', ':included:verifyRepositories',
            ], capture_output=True, text=True, timeout=120)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('VERIFIED root', result.stdout)
            self.assertIn('VERIFIED included', result.stdout)


if __name__ == '__main__':
    unittest.main(verbosity=2)

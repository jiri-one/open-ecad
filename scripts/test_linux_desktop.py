#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
import ctypes
import importlib.util
import os
from pathlib import Path
import select
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location('desktop', ROOT / 'scripts/linux_desktop.py')
desktop = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(desktop)


class WindowCloseTest(unittest.TestCase):
    @unittest.skipUnless(os.environ.get('ECAD_LINUX_BINARY'), 'Requires a Linux build')
    def test_close_button(self):
        executable = Path(os.environ['ECAD_LINUX_BINARY']).resolve(strict=True)
        directory = ROOT / '.ai/linux-desktop-tests'
        directory.mkdir(parents=True, exist_ok=True)
        home = tempfile.TemporaryDirectory(dir=directory)
        self.addCleanup(home.cleanup)
        server = subprocess.Popen(
            ['Xvfb', '-displayfd', '1', '-screen', '0', '1440x900x24', '-nolisten', 'tcp'],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        )
        self.addCleanup(server.wait, timeout=10)
        self.addCleanup(server.terminate)
        self.addCleanup(server.stdout.close)
        self.assertTrue(select.select([server.stdout], [], [], 10)[0], 'Xvfb startup timeout')
        number = server.stdout.readline().strip()
        self.assertTrue(number.isdigit(), 'Xvfb did not allocate a display')
        display = b':' + number
        x11 = ctypes.CDLL('libX11.so.6')
        xtest = ctypes.CDLL('libXtst.so.6')
        x11.XOpenDisplay.restype = ctypes.c_void_p
        connection = ctypes.c_void_p(x11.XOpenDisplay(display))
        self.assertTrue(connection)
        self.addCleanup(x11.XCloseDisplay, connection)
        env = {
            'HOME': home.name, 'TMPDIR': home.name, 'XDG_RUNTIME_DIR': home.name,
            'DISPLAY': display.decode(), 'GDK_BACKEND': 'x11', 'LIBGL_ALWAYS_SOFTWARE': '1',
            'GSETTINGS_BACKEND': 'memory', 'GIO_USE_VFS': 'local',
            'PATH': os.environ['PATH'],
        }
        with tempfile.TemporaryFile(dir=home.name) as log:
            app = subprocess.Popen(
                ['dbus-run-session', '--', executable], cwd=home.name, env=env,
                stdout=log, stderr=subprocess.STDOUT,
            )
            self.addCleanup(app.wait, timeout=10)
            self.addCleanup(app.terminate)
            # The runner shows its GTK window before Flutter paints the close button.
            for clicks in range(31):
                try:
                    app.wait(timeout=1)
                    self.assertGreater(clicks, 0, 'Exited before the first click')
                    break
                except subprocess.TimeoutExpired:
                    if clicks == 30:
                        self.fail('Close button did not exit the application')
                    xtest.XTestFakeMotionEvent(connection, -1, 1420, 20, 0)
                    xtest.XTestFakeButtonEvent(connection, 1, True, 0)
                    xtest.XTestFakeButtonEvent(connection, 1, False, 50)
                    x11.XSync(connection, False)
            self.assertEqual(app.returncode, 0)
            log.seek(0)
            # Flutter can report a teardown failure even with exit code zero.
            errors = (b'FlutterEngineRemoveView', b'g_mutex_clear', b'fl_binary_messenger_shutdown',
                      b'fl_texture_registrar_shutdown', b'Failed to shutdown Flutter engine')
            for line in log:
                if any(error in line for error in errors):
                    self.fail(line.decode(errors='replace').strip())


class DesktopTests(unittest.TestCase):
    def setUp(self):
        directory = ROOT / '.ai/linux-desktop-tests'
        directory.mkdir(parents=True, exist_ok=True)
        self.temporary = tempfile.TemporaryDirectory(dir=directory)
        self.root = Path(self.temporary.name)
        (self.root / 'scripts').mkdir()
        shutil.copyfile(ROOT / 'scripts/check_publication.py', self.root / 'scripts/check_publication.py')
        for name in ('pubspec.yaml', 'pubspec.lock', 'lib/main.dart', 'linux/CMakeLists.txt'):
            p = self.root / name
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text('initial')
        subprocess.run(['git', 'init', '-q', str(self.root)], check=True)
        subprocess.run(['git', '-C', str(self.root), 'add', '.'], check=True)
        self.state = self.root / '.ai/desktop'
        self.sdk = {'frameworkVersion': 'test', 'engineRevision': 'a'}
        self.builds = 0

    def tearDown(self):
        self.temporary.cleanup()

    def build(self, root, state, files, flutter, env):
        self.builds += 1
        bundle = state / 'test-bundle'
        bundle.mkdir(exist_ok=True)
        executable = bundle / 'open_ecad'
        executable.write_bytes(files['lib/main.dart'])
        executable.chmod(0o755)
        return bundle

    def current(self):
        with patch.object(desktop, 'notify'), patch.object(desktop, 'build_snapshot', self.build):
            return desktop.ensure_current(self.root, self.state, Path('/flutter'), self.sdk, {})

    def test_content_changes_rebuild_without_replacing_running_binary(self):
        first = self.current()
        self.assertEqual(self.current(), first)
        self.assertEqual(self.builds, 1)
        source = self.root / 'lib/main.dart'
        stat = source.stat()
        source.write_text('changed')
        os.utime(source, ns=(stat.st_atime_ns, stat.st_mtime_ns))
        second = self.current()
        self.assertNotEqual(first, second)
        self.assertEqual(first.read_text(), 'initial')
        self.assertEqual(second.read_text(), 'changed')
        self.assertEqual((self.state / 'current').resolve(), second.parent)

    def test_added_deleted_files_and_sdk_changes_rebuild(self):
        first = self.current()
        extra = self.root / 'lib/extra.dart'
        extra.write_text('new file')
        second = self.current()
        self.assertNotEqual(first, second)
        extra.unlink()
        self.assertEqual(self.current(), first)
        self.sdk['engineRevision'] = 'b'
        self.assertNotEqual(self.current(), first)

    def test_failure_keeps_previous_release_and_does_not_return_it(self):
        first = self.current()
        (self.root / 'lib/main.dart').write_text('broken')
        with patch.object(desktop, 'notify'), patch.object(
            desktop, 'build_snapshot', side_effect=RuntimeError('Build failed'),
        ):
            with self.assertRaisesRegex(RuntimeError, 'Build failed'):
                desktop.ensure_current(self.root, self.state, Path('/flutter'), self.sdk, {})
        self.assertEqual((self.state / 'current').resolve(), first.parent)
        self.assertEqual(first.read_text(), 'initial')

    def test_edit_during_build_is_not_published_as_current(self):
        original = self.build

        def changing_build(*args):
            result = original(*args)
            if self.builds == 1:
                (self.root / 'lib/main.dart').write_text('newest')
            return result

        with patch.object(desktop, 'notify'), patch.object(desktop, 'build_snapshot', changing_build):
            binary = desktop.ensure_current(self.root, self.state, Path('/flutter'), self.sdk, {})
        self.assertEqual(self.builds, 2)
        self.assertEqual(binary.read_text(), 'newest')

    def test_private_files_are_never_build_inputs(self):
        for name in ('private/house.oecad', '.ai/house.pdf', 'test/house.oecad'):
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('PRIVATE')
        inputs = desktop.source_snapshot(self.root)
        self.assertNotIn(b'PRIVATE', inputs.values())
        (self.root / 'assets').mkdir()
        (self.root / 'assets/house.oecad').write_text('PRIVATE')
        with self.assertRaisesRegex(RuntimeError, 'Soukromý'):
            desktop.source_snapshot(self.root)
        (self.root / 'assets/house.oecad').unlink()
        (self.root / 'lib/link.dart').symlink_to(self.root / 'private/house.oecad')
        with self.assertRaisesRegex(RuntimeError, 'Odkaz'):
            desktop.source_snapshot(self.root)

    def test_converter_sources_and_cargo_availability_affect_release(self):
        crate = self.root / 'native/import'
        for name in ('Cargo.toml', 'Cargo.lock', 'rust-toolchain.toml', 'LICENSE.txt',
                     'src/main.rs', 'target/release/oecad-import', 'tests/edz.rs'):
            path = crate / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('test')
        inputs = desktop.source_snapshot(self.root)
        self.assertIn('native/import/src/main.rs', inputs)
        self.assertNotIn('native/import/target/release/oecad-import', inputs)
        self.assertNotIn('native/import/tests/edz.rs', inputs)
        with patch.object(desktop, 'find_cargo', return_value=None):
            without_cargo = self.current()
        with patch.object(desktop, 'find_cargo', return_value='/bin/cargo'):
            self.assertNotEqual(without_cargo, self.current())

    def test_optional_converter_does_not_leave_stale_binaries(self):
        crate = self.root / 'native/import'
        release = crate / 'target/release'
        release.mkdir(parents=True)
        (release / 'oecad-import').write_text('built')
        (crate / 'LICENSE.txt').write_text('licenses')
        bundle = self.root / 'bundle'
        bundle.mkdir()
        log = self.root / 'build.log'
        with patch.object(desktop, 'find_cargo', return_value='/bin/cargo'), patch.object(
            desktop.subprocess, 'run', return_value=subprocess.CompletedProcess([], 0),
        ) as run:
            desktop.bundle_importer(self.root, bundle, {}, log)
            self.assertEqual(run.call_args.kwargs['cwd'], crate)
            self.assertIn('--locked', run.call_args.args[0])
        self.assertEqual((bundle / 'oecad-import').read_text(), 'built')
        self.assertEqual((bundle / 'oecad-import-LICENSE.txt').read_text(), 'licenses')
        with patch.object(desktop, 'find_cargo', return_value=None):
            desktop.bundle_importer(self.root, bundle, {}, log)
        self.assertEqual(list(bundle.iterdir()), [])

    def test_install_handles_spaces_and_refuses_an_unrelated_launcher(self):
        brand = self.root / 'assets/brand'
        brand.mkdir(parents=True)
        shutil.copyfile(ROOT / 'assets/brand/open-ecad.svg', brand / 'open-ecad.svg')
        target = self.root / 'scripts/linux_desktop.py'
        shutil.copyfile(ROOT / 'scripts/linux_desktop.py', target)
        target.chmod(0o755)
        prefix = self.root / 'local install'
        with patch.object(desktop.subprocess, 'run'):
            entry = desktop.install(self.root, prefix)
        self.assertIn(desktop.desktop_quote(str(prefix / 'bin/open-ecad')), entry.read_text())
        self.assertTrue((prefix / 'bin/open-ecad').is_symlink())
        if shutil.which('desktop-file-validate'):
            subprocess.run(['desktop-file-validate', str(entry)], check=True)
        (prefix / 'bin/open-ecad').unlink()
        (prefix / 'bin/open-ecad').write_text('other app')
        with self.assertRaisesRegex(RuntimeError, 'jiné instalaci'):
            desktop.install(self.root, prefix)


if __name__ == '__main__':
    unittest.main()

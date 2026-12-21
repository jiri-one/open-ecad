// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ecad_core/project_file_lock.dart';
import 'package:test/test.dart';

void main() {
  for (final windows in [false, true]) {
    test('lock names respect the native component limit, windows=$windows', () {
      final pair = windows ? '\u{1D7D8}' : 'λ';
      final fits = '${pair * 121}z.oecad';
      int length(String name) =>
          windows ? name.length : utf8.encode(name).length;
      expect(length(fits), 249);
      expect(projectLockName(fits, windows: windows), '~$fits.lock');
      for (final size in [250, 255]) {
        final name = '${'x' * (size - 249)}$fits';
        final lock = projectLockName(name, windows: windows);
        expect(length(name), size);
        expect(length(lock), lessThanOrEqualTo(255));
        expect(lock, '~open-ecad-${sha256.convert(utf8.encode(name))}.lock');
        expect(projectLockName(name, windows: windows), lock);
        expect(
          projectLockName(
            '${name.substring(0, name.length - 1)}x',
            windows: windows,
          ),
          isNot(lock),
        );
      }
    });
  }

  test(
    'cleanup leaves links, active files and unexpected contents alone',
    () async {
      final folder = await Directory.systemTemp.createTemp('ecad_workspace_');
      addTearDown(() => folder.delete(recursive: true));
      final target = await projectTarget('${folder.path}/target.oecad');
      final prefix =
          '.open-ecad-${sha256.convert(utf8.encode('target.oecad'))}-';
      final old = DateTime.now().subtract(const Duration(hours: 2));
      Future<File> output(Directory parent) async {
        final file = File('${parent.path}/project.tmp');
        await file.writeAsString('keep');
        await file.setLastModified(old);
        return file;
      }

      final foreign = await output(await folder.createTemp(prefix));
      await File('${foreign.parent.path}/notes').create();
      final other = await output(await folder.createTemp('other-'));
      if (!Platform.isWindows) {
        final linked = await folder.createTemp(prefix);
        await Link('${linked.path}/project.tmp').create(other.path);
        final alias = await folder.createTemp(prefix);
        await alias.delete();
        await Link(alias.path).create(other.parent.path);
      }
      final expected =
          folder.listSync(followLinks: false).map((e) => e.path).toSet();
      await withStagedProjectFile(
        target,
        prepare: (file) async {
          await file.writeAsString('save');
          await file.setLastModified(old);
        },
        commit: (file) async {
          file.renameSync(target.path);
        },
      );
      expect(await target.readAsString(), 'save');
      expect(await foreign.readAsString(), 'keep');
      expect(await other.readAsString(), 'keep');
      await target.delete();
      expect(
        folder.listSync(followLinks: false).map((e) => e.path),
        unorderedEquals(expected),
      );
    },
  );

  test('Windows parent segments stop at the drive or share root', () {
    for (final (path, expected) in [
      (r'C:\plans\work\..\motor.oecad', r'\\?\C:\plans\motor.oecad'),
      (r'C:\..\plans\motor.oecad', r'\\?\C:\plans\motor.oecad'),
      (
        r'\\server\alpha\work\..\motor.oecad',
        r'\\?\UNC\server\alpha\motor.oecad',
      ),
      (
        r'\\server\alpha\..\beta\motor.oecad',
        r'\\?\UNC\server\alpha\beta\motor.oecad',
      ),
      (
        r'\\?\UNC\server\alpha\beta\motor.oecad',
        r'\\?\UNC\server\alpha\beta\motor.oecad',
      ),
      (
        r'\\?\UNC\server\alpha\..\..\motor.oecad',
        r'\\?\UNC\server\alpha\motor.oecad',
      ),
      (r'\\?\C:\..\..\motor.oecad', r'\\?\C:\motor.oecad'),
      (r'C:/..//plans/./..', r'\\?\C:\'),
    ]) {
      expect(windowsProjectPath(path), expected, reason: path);
      expect(windowsProjectPath(expected), expected);
    }
  });
}

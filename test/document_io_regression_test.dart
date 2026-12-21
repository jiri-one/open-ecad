// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/project_file_lock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_session.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/project_files_native.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/report_layout.dart';

import '../packages/ecad_core/test/save_process.dart';

EcadProject _project(String name) => EcadProject(
  id: 'synthetic_project',
  name: name,
  pages: [Sheet(id: 'sheet', name: 'Sheet', number: '01')],
);

class _ObservedFiles implements ProjectFiles {
  _ObservedFiles(this.directory, {String? Function()? selectSave})
    : native = PlatformProjectFiles(
        selectSave: (_, _) async => selectSave?.call(),
      );

  final Directory directory;
  final PlatformProjectFiles native;
  void Function()? beforeCommit;
  void Function()? afterCommit;

  @override
  Future<ProjectFileData?> pick() => native.pick();
  @override
  Future<ProjectFileData> readPath(String path) => native.readPath(path);
  @override
  Future<SavedProjectFile?> save(
    Uint8List bytes, {
    required String suggestedName,
    required bool Function() canCommit,
    DocumentFileHandle? target,
    DocumentFileHandle? currentFile,
    Iterable<String> Function()? protectedPaths,
  }) => native.save(
    bytes,
    suggestedName: suggestedName,
    target: target,
    currentFile: currentFile,
    protectedPaths: protectedPaths,
    canCommit: () {
      if (directory.listSync().whereType<Directory>().isNotEmpty) {
        final before = beforeCommit;
        beforeCommit = null;
        before?.call();
        if (canCommit()) {
          final after = afterCommit;
          afterCommit = null;
          // The backend renames synchronously, then awaits staging cleanup.
          if (after != null) scheduleMicrotask(after);
        }
      }
      return canCommit();
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('native document integrity', () {
    late Directory directory;
    late File file;
    late _ObservedFiles files;
    late DocumentSession session;
    String? selected;

    String diskName() =>
        (jsonDecode(file.readAsStringSync()) as Map)['name'] as String;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp(
        'open-ecad-io-regression-',
      );
      file = await File(
        '${directory.path}/target.oecad',
      ).writeAsString(jsonEncode(_project('original').toJson()));
      selected = null;
      files = _ObservedFiles(directory, selectSave: () => selected);
      session = DocumentSession(
        _project('initial'),
        persistence: ProjectPersistence(files: files),
      );
      await session.open(path: file.path);
    });
    tearDown(() async {
      session.dispose();
      await directory.delete(recursive: true);
    });

    test(
      'native files support long paths through staging and cleanup',
      () async {
        final base = List.filled(32, 'subfolder').join(Platform.pathSeparator);
        final parent = '${directory.path}${Platform.pathSeparator}$base';
        final path = '$parent${Platform.pathSeparator}long.oecad';
        final target = projectFile(path);
        await target.parent.create(recursive: true);
        await target.writeAsBytes(await file.readAsBytes());
        await session.open(path: path);
        session.engine.execute([const RenameProject('Saved')]);
        expect(await session.save(), DocumentIoResult.saved);
        final stored = await files.readPath(
          Platform.isWindows ? windowsProjectPath(path) : path,
        );
        expect(stored.name, 'long.oecad');
        expect(jsonDecode(utf8.decode(stored.bytes))['name'], 'Saved');
        expect(stored.origin!.version, session.currentFile!.version);
        expect(target.parent.listSync().single.path, target.path);
      },
    );

    String dartExecutable() {
      final sdk = Platform.environment['FLUTTER_ROOT'];
      final exe = Platform.isWindows ? 'dart.exe' : 'dart';
      return sdk == null ? exe : '$sdk/bin/cache/dart-sdk/bin/$exe';
    }

    test('a 255-unit project name survives an editor save', () async {
      final name = longestProjectName();
      expect(Platform.isWindows ? name.length : utf8.encode(name).length, 255);
      final path = '${directory.path}${Platform.pathSeparator}$name';
      final target = projectFile(path);
      await target.writeAsBytes(await file.readAsBytes());
      await session.open(path: path);
      session.engine.execute([const RenameProject('Saved')]);
      expect(await session.save(), DocumentIoResult.saved);
      expect(jsonDecode(await target.readAsString())['name'], 'Saved');
      expect(directory.listSync(), hasLength(2));
    });

    test(
      'the editor reclaims only old output for its target after a CLI crash',
      () async {
        final name = longestProjectName();
        final target = projectFile('${directory.path}/$name');
        file = await file.rename(target.path);
        await session.open(path: file.path);
        final process = await pauseAtRename(directory, file, dartExecutable());
        addTearDown(process.kill);
        final lock = projectLockName(name, windows: Platform.isWindows);
        final marker = File('${directory.path}/$lock');
        expect(await marker.exists(), isTrue);
        final abandoned = directory.listSync().whereType<Directory>().single;
        final staged = abandoned.listSync().single as File;
        expect(jsonDecode(await staged.readAsString())['name'], 'Paused');
        expect(process.kill(ProcessSignal.sigkill), isTrue);
        await process.exitCode;
        expect(diskName(), 'original');

        session.engine.execute([const RenameProject('New')]);
        expect(await session.save(), DocumentIoResult.saved);
        expect(await marker.exists(), isFalse);
        expect(await staged.exists(), isTrue);
        await staged.setLastModified(
          DateTime.now().subtract(const Duration(minutes: 61)),
        );
        final other = File('${directory.path}/other.oecad');
        final writer = PlatformProjectFiles(
          selectSave: (_, _) async => other.path,
        );
        await writer.save(
          await file.readAsBytes(),
          suggestedName: 'other.oecad',
          canCommit: () => true,
        );
        expect(await staged.exists(), isTrue);

        session.engine.execute([const RenameProject('Next')]);
        expect(await session.save(), DocumentIoResult.saved);
        expect(diskName(), 'Next');
        expect(await abandoned.exists(), isFalse);
        expect(jsonDecode(await other.readAsString())['name'], 'New');
      },
      timeout: const Timeout(Duration(minutes: 1)),
    );

    test(
      'a CLI paused at rename holds off an editor with a different environment',
      () async {
        session.engine.execute([const RenameProject('Editor')]);
        final first = await pauseAtRename(directory, file, dartExecutable());
        addTearDown(first.kill);
        final marker = File('${directory.path}/~target.oecad.lock');
        expect(await marker.exists(), isTrue);
        final saving = expectLater(
          session.save(),
          throwsA(isA<ProjectFileConflict>()),
        );
        await waitForBothWriters(directory);
        expect(diskName(), 'original');
        await finishRename(first);
        await saving;
        expect(diskName(), 'Paused');
        expect(jsonDecode(await file.readAsString())['revision'], 1);
        expect(session.dirty, isTrue);
        expect(session.project.name, 'Editor');
        expect(await marker.exists(), isFalse);
        expect(directory.listSync().whereType<Directory>(), isEmpty);
      },
      timeout: const Timeout(Duration(minutes: 1)),
    );

    test(
      'the native editor and CLI serialize saves to the same project',
      () async {
        final process = await Process.start(
          dartExecutable(),
          [
            '--packages=.dart_tool/package_config.json',
            'packages/ecad_core/bin/open_ecad.dart',
            'apply',
            file.path,
            '-',
            file.path,
          ],
          environment: {
            'XDG_RUNTIME_DIR': '${directory.path}/runtime',
            'HOME': '${directory.path}/home',
            'LOCALAPPDATA': '${directory.path}/profile',
          },
        );
        final errors = process.stderr.transform(utf8.decoder).join();
        final output = process.stdout.transform(utf8.decoder).join();
        addTearDown(process.kill);
        // Filling the pipe keeps VM startup outside the lock timeout.
        process.stdin.add(Uint8List(4 << 20)..fillRange(0, 4 << 20, 32));
        await process.stdin.flush();
        session.engine.execute([const RenameProject('Editor')]);
        late Future<Object> editor;
        await withProjectFileLock(File(session.currentFile!.path), () async {
          editor = session.save().then<Object>(
            (result) => result,
            onError: (Object error) => error,
          );
          process.stdin.write(jsonEncode([const RenameProject('CLI')]));
          await process.stdin.close();
          await waitForBothWriters(directory);
          expect(diskName(), 'original');
        });
        final result = await editor;
        final code = await process.exitCode;
        if (result == DocumentIoResult.saved) {
          expect(code, 2);
          expect(await errors, contains('file_conflict'));
          expect(diskName(), 'Editor');
        } else {
          expect(result, isA<ProjectFileConflict>());
          expect(code, 0, reason: await errors);
          expect(diskName(), 'CLI');
          expect(session.dirty, isTrue);
        }
        expect(await output, isEmpty);
        expect(jsonDecode(await file.readAsString())['revision'], 1);
        expect(directory.listSync().single.uri, file.uri);
      },
      timeout: const Timeout(Duration(minutes: 1)),
    );

    test(
      'an editor lock timeout does not queue a late save or block other files',
      () async {
        final originalLanguage = Languages.current;
        addTearDown(() => Languages.current = originalLanguage);
        final other = File('${directory.path}/other.oecad');
        session.engine.execute([const RenameProject('Editor')]);
        await withProjectFileLock(File(session.currentFile!.path), () async {
          final pending = session.save().then<Object>(
            (result) => result,
            onError: (Object error) => error,
          );
          final writer = PlatformProjectFiles(
            selectSave: (_, _) async => other.path,
          );
          await writer.save(
            await file.readAsBytes(),
            suggestedName: 'other.oecad',
            canCommit: () => true,
          );
          expect(await other.exists(), isTrue);
          final error = await pending;
          expect(
            error,
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              'file_lock_timeout',
            ),
          );
          Languages.current = 'cs';
          expect(errorText(error), contains('Časový limit'));
          Languages.current = 'en';
          expect(errorText(error), contains('Timed out'));
          expect(session.dirty, isTrue);
        });
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(diskName(), 'original');
        expect(await session.save(), DocumentIoResult.saved);
        expect(diskName(), 'Editor');
        expect(directory.listSync(), hasLength(2));
      },
    );

    for (final saveAs in [false, true]) {
      test(
        'Save after OS commit uses the committed token (Save As: $saveAs)',
        () async {
          session.engine.execute([const RenameProject('first')]);
          var returned = false;
          var observed = false;
          late Future<DocumentIoResult> second;
          files.afterCommit = () {
            observed = true;
            expect(returned, isFalse);
            expect(diskName(), 'first');
            session.engine.execute([const RenameProject('second')]);
            selected = file.path;
            second = session.save(saveAs: saveAs);
          };
          final first = await session.save();
          returned = true;
          expect(observed, isTrue);
          expect(first, DocumentIoResult.superseded);
          expect(await second, DocumentIoResult.saved);
          expect(diskName(), 'second');
          expect(
            session.currentFile!.version,
            (await files.readPath(file.path)).origin!.version,
          );
          expect(session.savedRevision, 2);
          expect(session.dirty, isFalse);
          session.engine.execute([const RenameProject('third')]);
          expect(await session.save(), DocumentIoResult.saved);
          expect(diskName(), 'third');
          expect(directory.listSync().whereType<Directory>(), isEmpty);
        },
      );
    }

    test(
      'external edit after our commit still conflicts with the queued Save',
      () async {
        session.engine.execute([const RenameProject('first')]);
        late Future<void> second;
        String? committedVersion;
        files.afterCommit = () {
          expect(diskName(), 'first');
          session.engine.execute([const RenameProject('second')]);
          file.writeAsStringSync(jsonEncode(_project('external').toJson()));
          second = expectLater(
            session.save(),
            throwsA(isA<ProjectFileConflict>()),
          );
        };
        expect(await session.save(), DocumentIoResult.superseded);
        committedVersion = session.currentFile!.version;
        await second;
        expect(diskName(), 'external');
        expect(session.project.name, 'second');
        expect(session.savedRevision, 1);
        expect(session.dirty, isTrue);
        expect(session.currentFile!.version, committedVersion);
        expect(
          committedVersion,
          isNot((await files.readPath(file.path)).origin!.version),
        );
        await expectLater(session.save(), throwsA(isA<ProjectFileConflict>()));
        expect(directory.listSync().whereType<Directory>(), isEmpty);
      },
    );

    test(
      'newer Save invalidates the staged older snapshot before commit',
      () async {
        session.engine.execute([const RenameProject('first')]);
        late Future<DocumentIoResult> second;
        files.beforeCommit = () {
          expect(diskName(), 'original');
          session.engine.execute([const RenameProject('second')]);
          second = session.save();
        };
        expect(await session.save(), DocumentIoResult.superseded);
        expect(diskName(), 'original');
        expect(await second, DocumentIoResult.saved);
        expect(diskName(), 'second');
        expect(session.dirty, isFalse);
        expect(directory.listSync().whereType<Directory>(), isEmpty);
      },
    );

    test(
      'canceled newer Save As keeps the already committed handle and revision',
      () async {
        session.engine.execute([const RenameProject('first')]);
        late Future<DocumentIoResult> second;
        files.afterCommit = () {
          expect(diskName(), 'first');
          session.engine.execute([const RenameProject('second')]);
          second = session.save(saveAs: true);
        };
        expect(await session.save(), DocumentIoResult.superseded);
        expect(await second, DocumentIoResult.canceled);
        expect(session.savedRevision, 1);
        expect(
          session.currentFile!.version,
          (await files.readPath(file.path)).origin!.version,
        );
        expect(session.dirty, isTrue);
        expect(await session.save(), DocumentIoResult.saved);
        expect(diskName(), 'second');
      },
    );

    for (final replaceAfterCommit in [false, true]) {
      test(
        'document replacement invalidates pending writes (after commit: $replaceAfterCommit)',
        () async {
          session.engine.execute([const RenameProject('first')]);
          late Future<DocumentIoResult> queued;
          void replace() {
            queued = session.save();
            session.replace(_project('replacement'));
          }

          if (replaceAfterCommit) {
            files.afterCommit = replace;
          } else {
            files.beforeCommit = replace;
          }
          expect(await session.save(), DocumentIoResult.superseded);
          expect(await queued, DocumentIoResult.superseded);
          expect(diskName(), replaceAfterCommit ? 'first' : 'original');
          expect(session.project.name, 'replacement');
          expect(session.currentFile, isNull);
          expect(session.savedRevision, isNull);
          expect(directory.listSync().whereType<Directory>(), isEmpty);
        },
      );
    }

    for (final mode in [0x180, 0x1a0]) {
      test(
        'atomic replacement preserves POSIX mode ${mode.toRadixString(8)}',
        () async {
          expect(
            (await Process.run('/bin/chmod', [
              mode.toRadixString(8),
              file.path,
            ])).exitCode,
            0,
          );
          expect((await file.stat()).mode & 0xfff, mode);
          session.engine.execute([const RenameProject('restricted')]);
          expect(await session.save(), DocumentIoResult.saved);
          expect(diskName(), 'restricted');
          expect((await file.stat()).mode & 0xfff, mode);
          expect(
            session.currentFile!.version,
            (await files.readPath(file.path)).origin!.version,
          );
          expect(directory.listSync().whereType<Directory>(), isEmpty);
        },
        skip: Platform.isWindows ? 'POSIX permissions' : false,
      );
    }
  });

  test(
    'unassigned BOM identities survive CSV and SVG export and report layout',
    () async {
      await ExportFonts.load();
      final sheet = Sheet(
        id: 'bom',
        name: 'BOM',
        number: 'B1',
        type: SheetType.billOfMaterials,
        report: const BomTableSpec(kind: BomReportKind.articles),
      );
      final project = EcadProject(
        id: 'bom_project',
        name: 'Synthetic BOM',
        pages: [sheet],
        components: [
          const Component(id: 'ca', designation: '-K1'),
          const Component(id: 'cb', designation: '-K2'),
        ],
      );
      final exporter = ProjectExportService();
      final csv = exporter.csv(project, sheetId: sheet.id);
      final svg = exporter.svg(project, sheetId: sheet.id);
      final layout = layoutReport(project, sheet);
      final printed =
          layout.pages.expand((p) => p.texts).map((t) => t.text).toList();
      for (final designation in ['-K1', '-K2']) {
        expect(csv, contains('"\'$designation"'));
        expect(svg, contains('>$designation</text>'));
        expect(printed, contains(designation));
      }
      expect(csv.trim().split('\r\n'), hasLength(3));
      expect(layout.data.rows, hasLength(2));
      for (final row in layout.data.rows) {
        expect(row.cells.skip(3), ['ks', '1', '0', '0', '0', '1']);
      }
      expect(project.articles, isEmpty);
    },
  );
}

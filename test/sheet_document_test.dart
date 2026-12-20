// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/project_export.dart';

import 'page_navigation_test.dart' show pagesProject;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SheetDocument doc(String name, String content) =>
      SheetDocument(name, utf8.encode(content));
  test(
    'the complete project must fit before a document or snapshot is added',
    () {
      final app = EditorController(
        initialProject: pagesProject('Attachments'),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      final bytes = Uint8List(SheetDocument.maxBytes);
      for (var i = 0; i < 3; i++) {
        bytes[0] = i;
        expect(app.attachDocument(SheetDocument('doc-$i.txt', bytes)), isTrue);
        if (i < 2) {
          expect(app.saveSheetTemplate(app.activeSheetId, 'Copy $i'), isTrue);
        }
      }
      final before = app.project;
      expect(app.saveSheetTemplate(app.activeSheetId, 'Over'), isFalse);
      expect(app.status, contains('128'));
      expect(app.project, same(before));
      expect(app.undoHistory, hasLength(5));
      expect(
        before.sheetTemplates.first.sheet.document!.encodedLength,
        greaterThan(0),
      );
      // The remaining Base64 alone fits. The page metadata crosses the limit.
      final smaller = SheetDocument(
        'small.txt',
        Uint8List(SheetDocument.maxBytes - 24),
      );
      expect(app.attachDocument(smaller), isFalse);
      expect(app.project, same(before));
      expect(app.undoHistory, hasLength(5));
      expect(app.attachDocument(doc('short.txt', 'ok')), isTrue);
      final withSmall = app.project;
      expect(
        app.attachDocument(smaller, replaceId: app.activeSheetId),
        isFalse,
      );
      expect(app.project, same(withSmall));
    },
  );
  test(
    'documents are inserted, replaced in place and exported with their own name',
    () {
      final original = pagesProject('Test');
      final app = EditorController(
        initialProject: original,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      final first = doc('readme.txt', 'one');
      final second = doc('Manual.PDF', '%PDF-1.4 test');
      expect(
        app.attachDocument(first, replaceId: app.sheet.id),
        isTrue,
        reason: app.status,
      );
      final page = app.sheet;
      expect(app.project.pages[1].id, page.id);
      expect(page.name, 'readme');
      expect(page.document!.bytes, utf8.encode('one'));
      expect(app.undoHistory.single.label, l10n.sheetDocumentAdded);
      final before = app.project;
      expect(
        app.execute([
          DeleteGraphics(page.id, {page.graphics.single.id}),
        ], 'change'),
        isFalse,
      );
      expect(app.project, same(before));
      expect(app.attachDocument(second, replaceId: page.id), isTrue);
      expect(app.project.pages, hasLength(original.pages.length + 1));
      expect(app.sheet.id, page.id);
      expect(app.sheet.name, 'Manual');
      expect(app.undoHistory.first.label, l10n.sheetDocumentReplaced);
      final reopened = EcadProject.fromJson(
        jsonDecode(jsonEncode(app.project)),
      );
      requireValidProject(reopened);
      expect(reopened.pages[1].document!.bytes, second.bytes);
      final svg = ProjectExportService().svg(reopened, sheetId: page.id);
      expect(svg, contains('Manual.PDF'));
      expect(svg, isNot(contains('%PDF')));
      app.undo();
      expect(app.sheet.document!.bytes, first.bytes);
      app.undo();
      expect(app.project.pages, hasLength(original.pages.length));
      app.redo();
      app.redo();
      app.setSheet(page.id);
      expect(app.sheet.document!.bytes, second.bytes);
      app.toggleSheetLock(page.id);
      final locked = app.project;
      expect(app.attachDocument(first, replaceId: page.id), isFalse);
      expect(app.project, same(locked));
    },
  );
  test(
    'a document rejects invalid or unsafe names, corrupt bytes and oversized payloads',
    () {
      for (final name in [
        '../manual.pdf',
        r'C:\a.txt',
        'a.exe',
        'a',
        'a.txt ',
        '\n.pdf',
        '.csv',
        'data.\u202etxt',
      ]) {
        expect(() => doc(name, 'one'), throwsA(isA<EcadException>()));
      }
      for (final value in ['!', 'YWJjZA', 'YWJj\n']) {
        expect(
          () => SheetDocument.fromJson({'name': 'test.txt', 'data': value}),
          throwsA(isA<EcadException>()),
        );
      }
      expect(
        () => SheetDocument('doc.txt', Uint8List(SheetDocument.maxBytes + 1)),
        throwsA(isA<EcadException>()),
      );
      expect(
        SheetDocument.fromJson(doc('empty.txt', '').toJson()).bytes,
        isEmpty,
      );
    },
  );
}

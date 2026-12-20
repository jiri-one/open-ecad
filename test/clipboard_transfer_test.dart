// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:async';
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'clipboard_workspace_test.dart' show shortcut;
import 'continuation_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var text = '';
  Completer<void>? write;
  setUp(() {
    text = '';
    write = null;
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          switch (call.method) {
            case 'Clipboard.setData':
              if (write != null) await write!.future;
              text = (call.arguments as Map)['text'] as String;
            case 'Clipboard.getData':
              return {'text': text};
          }
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  EditorController open([EcadProject? project]) {
    final app = EditorController(
      initialProject: project ?? DemoProject.create(),
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    return app;
  }

  testWidgets(
    'paste follows the pointer, then the last click when the pointer leaves',
    (tester) async {
      final app = continuationController();
      await mountContinuations(tester, app);
      await selectContinuation(tester, app);
      await shortcut(tester, LogicalKeyboardKey.keyC);
      const click = Vec2(1220, 980);
      const hover = Vec2(1380, 910);
      await tester.tapAt(continuationPoint(tester, app, click));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(continuationPoint(tester, app, hover));
      await shortcut(tester, LogicalKeyboardKey.keyV);
      await tester.pumpAndSettle();
      expect(app.viewport.pastePosition, hover);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(app.viewport.pastePosition, click);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.sheet.continuations.last.position, click);
      await mouse.removePointer();
      await unmountContinuations(tester);
    },
  );

  testWidgets('a keyboard cursor can place a paste over the last click', (
    tester,
  ) async {
    final app = continuationController();
    await mountContinuations(tester, app);
    await selectContinuation(tester, app);
    await shortcut(tester, LogicalKeyboardKey.keyC);
    await tester.tapAt(continuationPoint(tester, app, const Vec2(1220, 980)));
    app.viewport.toggleKeyboardCursor();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final cursor = app.viewport.keyboardPoint;
    expect(cursor, isNotNull);
    await shortcut(tester, LogicalKeyboardKey.keyV);
    await tester.pumpAndSettle();
    expect(app.viewport.pastePosition, cursor);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(app.sheet.continuations.last.position, cursor, reason: app.status);
    await unmountContinuations(tester);
  });

  testWidgets(
    'first Ctrl+V on another sheet keeps coordinates, including after undo',
    (tester) async {
      final app = continuationController(DemoProject.create());
      final workspace = await mountContinuations(tester, app);
      final coil = app.sheet.devices.single;
      app.select({coil.id});
      app.viewport.focus();
      await tester.pump();
      await shortcut(tester, LogicalKeyboardKey.keyC);
      final target = app.project.pages[1];
      app.addSheet();
      final empty = app.activeSheetId;
      expect(empty, isNot(target.id));
      workspace.openSheet(app, empty);
      await tester.pumpAndSettle();
      app.viewport.focus();
      await tester.pump();
      await shortcut(tester, LogicalKeyboardKey.keyV);
      await tester.pumpAndSettle();
      expect(app.sheet.devices.single.position, coil.position);
      final inserted = app.project;
      expect(app.sheet.devices.single.id, isNot(coil.id));
      await shortcut(tester, LogicalKeyboardKey.keyV);
      expect(app.pastePreview, isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      app.undo();
      expect(app.sheet.devices, isEmpty);
      app.redo();
      expect(app.project.sameContent(inserted), isTrue);
      app.undo();
      await tester.pumpAndSettle();
      await shortcut(tester, LogicalKeyboardKey.keyV);
      await tester.pumpAndSettle();
      expect(app.sheet.devices.single.position, coil.position);
      await unmountContinuations(tester);
    },
  );

  test(
    'cross-project paste keeps positions and free tags despite identical IDs',
    () async {
      final source = open()..select({'dev_coil'});
      final original = source.project;
      await source.copySelectionToClipboard();
      final target = open(
        EcadProject(
          id: original.id,
          name: 'Target',
          pages: [Sheet(id: source.sheet.id, name: 'Target', number: '1')],
        ),
      );
      text = '${text.replaceAll('\n', '\r\n')}\r\n';
      await target.beginClipboardPaste();
      expect(target.pastePreview, isNull, reason: target.status);
      final copy = target.sheet.devices.single;
      expect(copy.position, source.sheet.devices.single.position);
      expect(copy.id, isNot('dev_coil'));
      expect(copy.componentId, isNot('component_relay'));
      expect(target.project.components.single.designation, '-K1');
      expect(target.project.articles.single.id, isNot('article_relay'));
      expect(
        target.project.components.single.articleId,
        target.project.articles.single.id,
      );
      expect(source.project, same(original));
      final after = target.project;
      target.undo();
      expect(target.project.articles, isEmpty);
      expect(target.project.components, isEmpty);
      target.redo();
      expect(target.project.sameContent(after), isTrue);
    },
  );

  test(
    'a body outside the frame falls back to placement and explicit paste refuses it',
    () async {
      final source = open()..select({'dev_coil'});
      await source.copySelectionToClipboard();
      final target = open(
        EcadProject(
          id: 'target',
          name: 'Target',
          pages: [
            Sheet(
              id: 'small',
              name: 'Small',
              number: '1',
              showFrame: false,
              width: 301,
              height: 300,
            ),
          ],
        ),
      );
      await target.beginClipboardPaste();
      expect(target.pastePreview, isNotNull);
      expect(target.canUndo, isFalse);
      await target.beginClipboardPaste(inPlace: true);
      expect(target.pastePreview, isNull);
      expect(target.canUndo, isFalse);
      expect(target.status, l10n.copyOutsideSheet);
    },
  );

  testWidgets(
    'Ctrl+X moves a main function with the original identity exactly once',
    (tester) async {
      final app = continuationController(DemoProject.create());
      await mountContinuations(tester, app);
      final before = app.project;
      app.select({'dev_coil'});
      app.viewport.focus();
      await tester.pump();
      await shortcut(tester, LogicalKeyboardKey.keyX);
      await tester.pumpAndSettle();
      expect(app.sheet.devices, isEmpty, reason: app.status);
      expect(app.project.pages[1].devices, hasLength(2));
      expect(
        app.resolver.mainOccurrence('component_relay')!.device.id,
        'dev_contact',
      );
      await shortcut(tester, LogicalKeyboardKey.keyV);
      expect(app.pastePreview!.selectedIds, {'dev_coil'});
      app.placeClipboard(const Vec2(600, 300));
      final after = app.project;
      expect(
        app.resolver.mainOccurrence('component_relay')!.device.id,
        'dev_coil',
      );
      expect(
        app.componentFor(app.sheet.devices.single).articleId,
        'article_relay',
      );
      expect(app.project.components.length, before.components.length);
      expect(app.project.pages[1].devices.first.componentId, 'component_relay');
      app.undo();
      app.undo();
      expect(app.project.sameContent(before), isTrue);
      app.redo();
      app.redo();
      expect(app.project.sameContent(after), isTrue);
      await tester.pumpAndSettle();
      await shortcut(tester, LogicalKeyboardKey.keyV, shift: true);
      await tester.pumpAndSettle();
      expect(app.sheet.devices, hasLength(2), reason: app.status);
      expect(app.sheet.devices.last.id, isNot('dev_coil'));
      expect(app.componentFor(app.sheet.devices.last).designation, '-K2');
      expect(
        app.sheet.devices.last.position,
        before.pages.first.devices.single.position,
      );
      await unmountContinuations(tester);
    },
  );

  test(
    'cut moves an explicitly chosen main function beside its auxiliary',
    () async {
      final app = open();
      app.setSheet('sheet_contact');
      expect(app.setMainFunction(app.activeSheetId, 'dev_reference'), isTrue);
      app.select({'dev_reference'});
      await app.copySelectionToClipboard(cut: true);
      expect(
        app.resolver.mainOccurrence('component_relay')!.device.id,
        'dev_coil',
      );
      await app.beginClipboardPaste();
      expect(app.placeClipboard(const Vec2(300, 250)), isFalse);
      app.cancelClipboardPreview();
      await app.beginClipboardPaste(inPlace: true);
      expect(
        app.resolver.mainOccurrence('component_relay')!.device.id,
        'dev_reference',
      );
      expect(app.sheet.devices.last.isMainFunction, isTrue);
      expect(
        app.project.components,
        hasLength(DemoProject.create().components.length),
      );
    },
  );

  test(
    'a cut cannot replace a different main function chosen before paste',
    () async {
      final app = open()..setSheet('sheet_contact');
      expect(app.setMainFunction(app.activeSheetId, 'dev_reference'), isTrue);
      app.select({'dev_reference'});
      await app.copySelectionToClipboard(cut: true);
      expect(app.setMainFunction(app.activeSheetId, 'dev_contact'), isTrue);
      final before = app.project;
      await app.beginClipboardPaste();
      expect(app.pastePreview, isNull);
      expect(app.project, same(before));
      expect(app.status, contains(Msg.aComponentCanHaveOnlyOneMain.render()));
      app.undo();
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.devices.last.id, 'dev_reference');
    },
  );

  test(
    'manual wires stay internal, and a cut cannot remove an unrepresented wire',
    () async {
      final app = open()..select({'dev_coil', 'wire_coil'});
      await app.copySelectionToClipboard(cut: true);
      expect(app.canUndo, isFalse);
      expect(text, isEmpty);
      app.select({'dev_coil', 'marker_a', 'wire_coil'});
      await app.copySelectionToClipboard(cut: true);
      final pending = text;
      expect(app.sheet.wires, isEmpty);
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.wires.single.id, 'wire_coil');
      expect(app.sheet.wires.single.to.ownerId, 'dev_coil');
      expect(app.sheet.wires.single.from.ownerId, 'marker_a');
      final foreign = open(
        EcadProject(
          id: 'other',
          name: 'Other',
          pages: [Sheet(id: 'empty', name: 'Empty', number: '1')],
        ),
      );
      text = pending;
      await foreign.beginClipboardPaste(inPlace: true);
      expect(foreign.sheet.wires.single.id, isNot('wire_coil'));
      expect(
        foreign.sheet.wires.single.to.ownerId,
        foreign.sheet.devices.single.id,
      );
      expect(foreign.sheet.continuations.single.linkId, isNot('link_signal'));
    },
  );

  for (final stale in [
    'write failed',
    'selection',
    'sheet',
    'inactive',
    'revision',
  ]) {
    test('cut cannot delete after $stale', () async {
      final app = open()..select({'dev_coil'});
      write = Completer<void>();
      var active = true;
      final cut = app.copySelectionToClipboard(
        cut: true,
        isActive: () => active,
      );
      switch (stale) {
        case 'selection':
          app.select({'marker_a'});
        case 'sheet':
          app.setSheet('sheet_contact');
        case 'inactive':
          active = false;
        case 'revision':
          app.renameSheet('Renamed');
      }
      final before = app.project;
      if (stale == 'write failed') {
        write!.completeError(PlatformException(code: 'failed'));
      } else {
        write!.complete();
      }
      await cut;
      expect(app.project, same(before));
      expect(app.project.pages.first.devices.single.id, 'dev_coil');
    });
  }

  testWidgets(
    'multiple copies have distinct tags and a single reversible history entry',
    (tester) async {
      final app = continuationController(DemoProject.create());
      await mountContinuations(tester, app);
      final before = app.project;
      app.select({'dev_coil'});
      app.viewport.focus();
      await tester.pump();
      await shortcut(tester, LogicalKeyboardKey.keyD, shift: true);
      await tester.pumpAndSettle();
      await tester.enterText(continuationField(l10n.numberOfCopies), '3');
      await tester.enterText(continuationField(l10n.copyStepX), '190');
      await tester.enterText(continuationField(l10n.copyStepY), '0');
      await continuationClick(tester, l10n.apply);
      expect(app.selectedIds, hasLength(3), reason: app.status);
      final copies = app.sheet.devices.skip(1);
      expect(copies.map((d) => d.id).toSet(), app.selectedIds);
      expect(copies.map((d) => app.componentFor(d).designation), [
        '-K2',
        '-K3',
        '-K4',
      ]);
      expect(copies.map((d) => d.position), const [
        Vec2(490, 250),
        Vec2(680, 250),
        Vec2(870, 250),
      ]);
      expect(
        app.bom.articles
            .singleWhere((a) => a.articleId == 'article_relay')
            .requiredTotal
            .knownBaseUnits,
        4,
      );
      final after = app.project;
      expect(app.undoHistory.single.label, l10n.multipleCopiesCreated);
      app.undo();
      expect(app.project.sameContent(before), isTrue);
      app.redo();
      expect(app.project.sameContent(after), isTrue);
      await unmountContinuations(tester);
    },
  );

  test('a late collision and an invalid count refuse the entire batch', () {
    final app =
        open()
          ..setSheet('sheet_contact')
          ..select({'dev_contact'});
    final before = app.project;
    for (final options in [
      (count: 2, step: const Vec2(150, 0)),
      (count: 21, step: const Vec2(10, 0)),
      (count: 1, step: Vec2.zero),
      (count: 3, step: const Vec2(500, 0)),
    ]) {
      app.duplicateSelection(multiple: options);
      expect(app.project, same(before));
      expect(app.canUndo, isFalse);
      expect(app.selectedIds, {'dev_contact'});
    }
  });

  test(
    'a modified clipboard cannot consume or replay a pending move',
    () async {
      final app = open()..select({'dev_coil'});
      await app.copySelectionToClipboard(cut: true);
      final original = text;
      text = text.replaceFirst('"description":""', '"description":"other"');
      expect(text, isNot(original));
      await app.beginClipboardPaste(inPlace: true);
      final changed = app.sheet.devices.single;
      expect(changed.id, isNot('dev_coil'));
      expect(app.componentFor(changed).description, 'other');
      app.undo();
      text = original;
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.devices.single.id, 'dev_coil');
      app.undo();
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.devices.single.id, isNot('dev_coil'));
    },
  );

  test(
    'renaming preserves incoming free tags, supply links and the target catalogue',
    () async {
      final origin = StructureContext(
        functionPath: ['SRC'],
        locationPath: ['OLD'],
      );
      final destination = StructureContext(
        functionPath: ['DST'],
        locationPath: ['NEW'],
      );
      final seeds = [
        for (final n in [1, 2])
          createBuiltinComponent(
            componentId: 'item$n',
            deviceId: 'device$n',
            kind: DeviceKind.breaker,
            designation: '-Q$n',
            articleId: 'part',
            position: Vec2(200.0 * n, 300),
          ),
      ];
      const article = Article(
        id: 'part',
        name: 'Breaker',
        unit: QuantityUnit.piece,
      );
      final source = open(
        EcadProject(
          id: 'source',
          name: 'Source',
          components: [
            for (final (index, seed) in seeds.indexed)
              seed.component.copyWith(
                designation: null,
                reference: ComponentReference(
                  context: origin,
                  localDesignation: 'Q${index + 1}',
                ),
                procurement:
                    index == 0
                        ? const Procurement()
                        : const Procurement(
                          source: ProcurementSource.included,
                          includedInComponentId: 'item1',
                        ),
              ),
          ],
          articles: [article],
          pages: [
            Sheet(
              id: 's',
              name: 'Sheet',
              number: '1',
              structure: origin,
              devices: [for (final seed in seeds) seed.device],
            ),
          ],
        ),
      )..select({'device1', 'device2'});
      final target = open(
        EcadProject(
          id: 'target',
          name: 'Target',
          components: const [
            Component(id: 'existing', designation: '=dst+new-q1'),
          ],
          articles: [article.copyWith(id: 'kept', note: 'Local note')],
          pages: [
            Sheet(id: 's', name: 'Sheet', number: '1', structure: destination),
          ],
        ),
      );
      final before = target.project;
      await source.copySelectionToClipboard();
      await target.beginClipboardPaste(inPlace: true);
      expect(target.sheet.devices, hasLength(2), reason: target.status);
      final copies = target.project.components.skip(1);
      expect(copies.map((c) => c.designation), ['=DST+NEW-Q3', '=DST+NEW-Q2']);
      expect(copies.last.procurement.includedInComponentId, copies.first.id);
      expect(copies.map((c) => c.articleId), ['kept', 'kept']);
      expect(target.project.articles.single.note, 'Local note');
      final after = target.project;
      target.undo();
      expect(target.project.sameContent(before), isTrue);
      target.redo();
      expect(target.project.sameContent(after), isTrue);
    },
  );

  test(
    'a terminal collision preserves the other incoming numbers on the target strip',
    () async {
      TerminalStrip strip(String id, String label) => TerminalStrip(
        id: id,
        reference: ComponentReference(localDesignation: label),
      );
      final terminals = [
        for (final (i, label) in ['1', '2', 'PE'].indexed)
          createTerminalComponent(
            componentId: 'item$i',
            deviceId: 'device$i',
            stripId: 'source',
            number: label,
            position: Vec2(200.0 * (i + 1), 300),
          ),
      ];
      final source = open(
        EcadProject(
          id: 'original',
          name: 'Original',
          terminalStrips: [strip('source', 'X1')],
          components: [for (final terminal in terminals) terminal.component],
          pages: [
            Sheet(
              id: 's',
              name: 'Sheet',
              number: '1',
              devices: [for (final terminal in terminals) terminal.device],
            ),
          ],
        ),
      )..selectAll();
      final target = open(
        EcadProject(
          id: 'target',
          name: 'Target',
          terminalStrips: [strip('source', 'X9'), strip('local', 'X1')],
          components: const [Component(id: 'assigned', designation: '-X1:1')],
          pages: [Sheet(id: 's', name: 'Sheet', number: '1')],
        ),
      );
      await source.copySelectionToClipboard();
      await target.beginClipboardPaste(inPlace: true);
      expect(target.sheet.devices, hasLength(3), reason: target.status);
      final assignments = target.project.components
          .skip(1)
          .map((c) => c.terminal!);
      expect(assignments.map((t) => t.number), ['3', '2', 'PE']);
      expect(assignments.map((t) => t.stripId).toSet(), {'local'});
      expect(target.project.terminalStrips, hasLength(2));
    },
  );

  test(
    'a locked sheet can supply a copy but never be cut or pasted into',
    () async {
      final demo = DemoProject.create();
      final source = demo.copyWith(
        pages: [demo.pages.first.copyWith(locked: true), ...demo.pages.skip(1)],
      );
      final app = open(source)..select({'dev_coil'});
      text = 'prior';
      await app.copySelectionToClipboard(cut: true);
      expect(text, 'prior');
      await app.copySelectionToClipboard();
      expect(
        SchematicFragment.decode(text).sheet.devices.single.id,
        'dev_coil',
      );
      await app.beginClipboardPaste();
      expect(app.pastePreview, isNull);
      app.duplicateSelection(multiple: (count: 2, step: const Vec2(200, 0)));
      expect(app.canUndo, isFalse);
      expect(app.project, same(source));
    },
  );

  test(
    'a whole sheet keeps its draft, frame and layers with fresh identities',
    () {
      final demo = DemoProject.create();
      final frame = demo.frameTemplates.single.copyWith(name: 'Custom');
      const profile = SheetProfile(
        id: 'draft',
        name: 'Draft',
        base: SheetType.multiLine,
        analysed: false,
      );
      final original = demo.pages.first.copyWith(
        number: '08',
        locked: true,
        profileId: profile.id,
        drawingLayers: const [
          DrawingLayer(id: 'notes', name: 'Notes', locked: true),
        ],
        graphics: [
          DrawingElement(
            id: 'caption',
            layerId: 'notes',
            kind: DrawingKind.text,
            position: const Vec2(480, 480),
            text: 'A',
            width: 40,
            height: 25,
          ),
        ],
      );
      final source = demo.copyWith(
        frameTemplates: [frame],
        sheetProfiles: [profile],
        pages: [original, ...demo.pages.skip(1)],
      );
      final snapshot = jsonEncode(source);
      final target = open(
        demo.copyWith(
          sheetProfiles: const [
            SheetProfile(
              id: 'draft',
              name: 'Draft',
              base: SheetType.multiLine,
              analysed: true,
            ),
          ],
          sections: const [SheetSection(id: 's', name: 'Section', number: '9')],
          pages: [
            demo.pages.first.copyWith(sectionId: 's', number: '9.01'),
            ...demo.pages.skip(1),
          ],
        ),
      );
      final before = target.project;
      expect(
        target.copySheetFrom(source, original.id),
        isTrue,
        reason: target.status,
      );
      final after = target.project;
      final page = target.sheet;
      expect(page, same(after.pages[1]));
      expect(page.number, '9.08');
      expect(page.name, original.name);
      expect(page.locked, isFalse);
      expect(page.id, isNot(original.id));
      expect(page.devices.single.id, isNot('dev_coil'));
      expect(page.wires.single.to.ownerId, page.devices.single.id);
      expect(page.wires.single.from.ownerId, page.continuations.first.id);
      expect(page.continuations.first.linkId, isNot('link_signal'));
      expect(page.graphics.single.id, isNot('caption'));
      expect(page.drawingLayer(page.graphics.single.layerId)!.locked, isTrue);
      expect(after.analyses(page), isFalse);
      expect(page.profileId, isNot(profile.id));
      expect(resolveSheetFrame(after, page)!.template.name, frame.name);
      expect(after.frameTemplates.first.name, isNot(frame.name));
      expect(target.componentFor(page.devices.single).designation, '-K2');
      expect(after.articles, hasLength(demo.articles.length));
      expect(target.status, contains('-K1 → -K2'));
      expect(target.undoHistory.single.label, l10n.sheetCopiedToProject);
      target.undo();
      expect(target.project.sameContent(before), isTrue);
      target.redo();
      expect(target.project.sameContent(after), isTrue);
      expect(jsonEncode(source), snapshot);
    },
  );

  test(
    'copying a contact sheet carries no articles and refuses cabinet layouts',
    () {
      final source = DemoProject.create();
      final target = open(
        EcadProject(
          id: 'p',
          name: 'Project',
          pages: [Sheet(id: 'first', name: 'First', number: '01')],
        ),
      );
      expect(target.copySheetFrom(source, 'sheet_mounting'), isFalse);
      expect(target.copySheetFrom(source, 'absent'), isFalse);
      expect(target.canUndo, isFalse);
      expect(
        target.copySheetFrom(source, 'sheet_contact'),
        isTrue,
        reason: target.status,
      );
      expect(target.project.components.single.auxiliaryOnly, isTrue);
      expect(target.sheet.devices.map((d) => d.componentId).toSet(), {
        target.project.components.single.id,
      });
      expect(target.project.articles, isEmpty);
      expect(target.bom.articles, isEmpty);
    },
  );

  test(
    'a detached contact carries no catalogue or purchasing demand',
    () async {
      final app =
          open()
            ..setSheet('sheet_contact')
            ..select({'dev_contact'});
      final initial = app.bom.articles.length;
      await app.copySelectionToClipboard();
      final fragment = SchematicFragment.decode(text);
      expect(fragment.data.articles, isEmpty);
      expect(fragment.data.components.single.articleId, isNull);
      app.duplicateSelection(multiple: (count: 2, step: const Vec2(0, 120)));
      expect(app.selectedIds, hasLength(2), reason: app.status);
      final saved = EcadProject.fromJson(jsonDecode(jsonEncode(app.project)));
      final bom = buildBom(saved);
      expect(bom.articles, hasLength(initial));
      expect(
        bom.articles
            .singleWhere((a) => a.articleId == 'article_relay')
            .requiredTotal
            .knownBaseUnits,
        1,
      );
      final detached = saved.components.last;
      expect(detached.auxiliaryOnly, isTrue);
      expect(detached.articleId, isNull);
      final reports = saved.copyWith(
        pages: [
          ...saved.pages.where((p) => p.report == null),
          for (final kind in BomReportKind.values)
            Sheet(
              id: kind.name,
              name: kind.name,
              number: kind.name,
              type: SheetType.billOfMaterials,
              report: BomTableSpec(kind: kind),
            ),
        ],
      );
      for (final sheet in reports.pages.where((s) => s.report != null)) {
        for (final csv in [false, true]) {
          final rows = buildReport(reports, sheet, forCsv: csv).rows;
          expect(
            rows.expand((r) => r.componentIds),
            isNot(contains(detached.id)),
          );
        }
      }
      final ordinary = saved.copyWith(
        components: [
          ...saved.components.take(saved.components.length - 1),
          detached.copyWith(auxiliaryOnly: false),
        ],
      );
      expect(saved.sameContent(ordinary), isFalse);
      expect(buildBom(ordinary).articles.length, initial + 1);
      expect(
        app.saveComponent(detached.copyWith(articleId: 'article_relay')),
        isTrue,
      );
      expect(
        app.bom.articles
            .singleWhere((a) => a.articleId == 'article_relay')
            .requiredTotal
            .knownBaseUnits,
        2,
      );
    },
  );
}

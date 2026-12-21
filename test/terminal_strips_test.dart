// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/wire_hover_info.dart';
import 'package:open_ecad/widgets/frame_settings_draft.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/support.dart';
import 'mirror_test.dart' show mountEditor;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<EditorController> _open(WidgetTester tester) async {
  final app = await mountEditor(
    tester,
    terminalProject(const {'a': Vec2(200, 300), 'b': Vec2(500, 300)}),
  );
  await _tap(tester, find.text(l10n.devices).first);
  await _tap(tester, _key('terminal-strips'));
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'a level in a draft cannot be removed and its contacts stay out of the analysis',
    (tester) async {
      final e = ProjectEngine(terminalProject(const {'base': Vec2(200, 300)}));
      e.execute(
        TerminalStripIndex(
          e.project,
        ).addLevel('component_base', 2).commandsFor(e.project),
      );
      final upper = e.project.components.single.electrical!.functions.last;
      final draft = Sheet(
        id: 'draftPage',
        number: '2',
        name: 'Draft',
        profileId: 'draft',
        devices: [
          Device(
            id: 'upper',
            componentId: 'component_base',
            functionId: upper.id,
            position: const Vec2(300, 300),
            symbol: TerminalSymbolSpec(
              terminalId: upper.terminalIds.single,
              sides: const {PortSide.top, PortSide.bottom},
            ),
          ),
        ],
      );
      final p = e.project.copyWith(
        pages: [...e.project.pages, draft],
        sheetProfiles: const [
          SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
      );
      await mountEditor(tester, p);
      await _tap(tester, find.text(l10n.devices).first);
      await _tap(tester, _key('terminal-strips'));
      expect(find.text(l10n.terminalNoContacts), findsOneWidget);
      expect(find.byTooltip(l10n.terminalRemoveLevel), findsNothing);
      final index = TerminalStripIndex(p);
      expect(index.layouts.single.levels.last.inUse, isTrue);
      expect(
        () => index.removeLevel('component_base', upper.id),
        throwsA(isA<EcadException>()),
      );
    },
  );

  testWidgets('the keyboard opens and dismisses individual contact counts', (
    tester,
  ) async {
    final app = await _open(tester);
    final tier = TerminalStripIndex(app.project).layouts.single.levels.first;
    final button = _key('terminal-contacts-${tier.function.id}');
    bool focused() =>
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<TextButton>()
            ?.key ==
        ValueKey('terminal-contacts-${tier.function.id}');
    expect(button, findsOneWidget);
    for (var i = 0; i < 30 && !focused(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(focused(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final details = tier.contacts
        .map((c) => l10n.terminalContactCount(c.label, c.wireEnds))
        .join('\n');
    expect(find.text(details), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(details), findsNothing);
    expect(app.undoHistory, isEmpty);
  });
  testWidgets(
    'a level change edits the existing symbol and its references in one step',
    (tester) async {
      final app = await _open(tester);
      final old = app.sheet.devices.first;
      await _tap(tester, _key('edit-level-component_a-1'));
      await _tap(tester, find.text(l10n.terminalLevelName(3)).last);
      expect(app.sheet.devices.first.id, old.id);
      expect(app.sheet.devices.first.functionId, old.functionId);
      expect(
        app.resolver.terminalKey(app.componentFor(old), old.functionId),
        '1@3',
      );
      expect(app.undoHistory, hasLength(1));
      await _tap(tester, _key('place-level-component_a-3'));
      final placed = app.sheet.devices.last;
      expect(placed.mode, OccurrenceMode.reference);
      expect(placed.functionId, old.functionId);
      expect(
        app.resolver.terminalKey(app.componentFor(placed), placed.functionId),
        '1@3',
      );
    },
  );

  testWidgets(
    'a second level is placed on its own node and exported with its key',
    (tester) async {
      final app = await _open(tester);
      await _tap(tester, _key('add-level-component_a'));
      await _tap(tester, find.text(l10n.terminalLevelName(2)).last);
      expect(app.project.components, hasLength(2));
      expect(app.project.components.first.electrical!.functions, hasLength(2));
      expect(app.undoHistory, hasLength(1));
      await _tap(tester, _key('place-level-component_a-2'));
      final placed = app.sheet.devices.last;
      expect(placed.mode, OccurrenceMode.wiring);
      expect(
        placed.functionId,
        app.project.components.first.electrical!.functions.last.id,
      );
      expect(
        app.resolver.fullDesignation(
          app.componentFor(placed),
          functionId: placed.functionId,
        ),
        '-X1:1@2',
      );
      final port = app.resolver.ports(placed).first;
      expect(
        describeWireHoverEndpoint(
          resolver: app.resolver,
          sheet: app.sheet,
          endpoint: port.ref,
        ).label,
        contains('1@2'),
      );
      final export = ProjectExportService();
      expect(export.svg(app.project), contains('1@2'));
      final pdf = await tester.runAsync(() => export.pdf(app.project));
      expect(ascii.decode(pdf!.take(4).toList()), '%PDF');
      app.undo();
      await tester.pumpAndSettle();
      expect(app.sheet.devices, hasLength(2));
      app.redo();
      await tester.pumpAndSettle();
      expect(app.sheet.devices.last.functionId, placed.functionId);
      expect(
        app.addOccurrence(
          app.componentFor(placed),
          functionId: placed.functionId,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(app.sheet.devices.last.mode, OccurrenceMode.reference);
    },
  );

  testWidgets(
    'one reserve batch adds physical bodies without drawing extra symbols',
    (tester) async {
      final app = await _open(tester);
      final before = app.project;
      await _tap(tester, _key('add-reserves'));
      await tester.enterText(_key('reserve-count'), '0');
      await _tap(tester, find.text(l10n.save).last);
      expect(find.text(Msg.terminalReserveCount.render()), findsOneWidget);
      expect(app.project, same(before));
      await tester.enterText(_key('reserve-count'), '2');
      await _tap(tester, find.text(l10n.save).last);
      expect(app.project.components, hasLength(4));
      expect(app.sheet.devices, hasLength(2));
      expect(app.undoHistory, hasLength(1));
      expect(TerminalStripIndex(app.project).layouts.single.reserves, 2);
      app.undo();
      await tester.pumpAndSettle();
      expect(app.project.sameContent(before), isTrue);
      await _tap(tester, _key('reserve-component_a'));
      expect(find.text(FrameEditGuard.staleMessage), findsOneWidget);
      expect(app.project.sameContent(before), isTrue);
    },
  );

  testWidgets(
    'moving, renumbering and marking a reserve use distinct transactions',
    (tester) async {
      final app = await _open(tester);
      await _tap(tester, _key('later-component_a'));
      expect(
        TerminalStripIndex(app.project).layouts.single.bodies.first.id,
        'component_b',
      );
      await _tap(tester, _key('renumber-strip'));
      expect(find.text('2 → 1'), findsOneWidget);
      await _tap(tester, find.text(l10n.save).last);
      expect(app.project.components.first.terminal!.number, '2');
      await _tap(tester, _key('reserve-component_b'));
      expect(app.project.components.last.terminal!.installedReserve, isTrue);
      expect(app.undoHistory, hasLength(3));
      final copy =
          app.duplicateInventoryComponent(app.project.components.last)!;
      expect(copy.terminal!.order, isNull);
      expect(copy.terminal!.installedReserve, isTrue);
      expect(copy.terminal!.number, '3');
    },
  );
}

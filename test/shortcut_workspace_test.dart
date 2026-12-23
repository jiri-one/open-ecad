// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-canvas/src/editor/tests.rs. See THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/command_palette.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/services/keyboard_shortcuts.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'tooltip_finder.dart';

Future<EditorController> mount(
  WidgetTester tester,
  KeyboardShortcuts shortcuts,
) async {
  SharedPreferences.setMockInitialValues({
    KeyboardShortcutPreferences.storageKey: shortcuts.encode(),
  });
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final device = createBuiltinComponent(
    componentId: 'breaker',
    deviceId: 'symbol',
    kind: DeviceKind.breaker,
    designation: '-Q1',
    position: const Vec2(400, 300),
  );
  final app = EditorController(
    initialProject: EcadProject(
      id: 'shortcuts',
      name: 'Shortcuts',
      components: [device.component],
      pages: [
        Sheet(
          id: 'first',
          name: 'First',
          number: '1',
          devices: [device.device],
        ),
        Sheet(id: 'second', name: 'Second', number: '2'),
      ],
    ),
  );
  addTearDown(app.dispose);
  await tester.pumpWidget(OpenEcadApp(controller: app));
  await tester.pumpAndSettle();
  return app;
}

Future<void> _ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('switching sheet after a symbol search keeps keyboard commands', (
    tester,
  ) async {
    final app = await mount(tester, const KeyboardShortcuts.defaults());
    final workspace =
        tester.widget<EditorWorkspace>(find.byType(EditorWorkspace)).workspace!;
    workspace.openSheet(app, 'second');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, l10n.symbols));
    await tester.pumpAndSettle();
    final search = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == l10n.findSymbol,
    );
    await tester.enterText(search, 'potencial');
    await tester.pumpAndSettle();
    await tester.tap(
      find.byType(SchematicCanvas),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 First'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(app.activeSheetId, 'first');
    final focus = FocusManager.instance.primaryFocus;
    await _ctrl(tester, LogicalKeyboardKey.keyK);
    expect(
      find.byType(CommandPalette),
      findsOneWidget,
      reason: focus.toString(),
    );
    expect(focus?.debugLabel, l10n.schematicCanvas);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    expect(app.mode, CanvasMode.wire);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(app.mode, CanvasMode.select);
    app.select({'symbol'});
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pumpAndSettle();
    expect(app.undoHistory, hasLength(1));
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(app.sheet.devices, isEmpty);
  });

  testWidgets(
    'opening and closing a second project focuses the active drawing',
    (tester) async {
      final app = await mount(tester, const KeyboardShortcuts.defaults());
      final workspace =
          tester
              .widget<EditorWorkspace>(find.byType(EditorWorkspace))
              .workspace!;
      final other = EditorController(
        initialProject: app.project.copyWith(name: 'Other'),
        autosaveEnabled: false,
      );
      final original = FocusManager.instance.primaryFocus;
      expect(original?.debugLabel, l10n.schematicCanvas);
      workspace.add(other);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, isNot(same(original)));
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        l10n.schematicCanvas,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      expect(other.mode, CanvasMode.wire);
      expect(app.mode, CanvasMode.select);
      expect(
        await workspace.closeDocument(other, discardChanges: true),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        l10n.schematicCanvas,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      expect(app.mode, CanvasMode.wire);
    },
  );

  testWidgets(
    'closing the settings dialog restores the drawing without an extra click',
    (tester) async {
      final app = await mount(tester, const KeyboardShortcuts.defaults());
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pumpAndSettle();
      await tester.tap(findTooltip(l10n.applicationSettings));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.keyboardShortcuts));
      await tester.pumpAndSettle();
      await _ctrl(tester, LogicalKeyboardKey.keyK);
      expect(find.byType(CommandPalette), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        l10n.schematicCanvas,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      expect(app.mode, CanvasMode.wire);
      await _ctrl(tester, LogicalKeyboardKey.keyK);
      expect(find.byType(CommandPalette), findsOneWidget);
    },
  );

  testWidgets('workspace shortcuts work from the route and root focus scopes', (
    tester,
  ) async {
    final app = await mount(tester, const KeyboardShortcuts.defaults());
    final manager = FocusManager.instance;
    manager.primaryFocus!.unfocus();
    await tester.pumpAndSettle();
    expect(manager.primaryFocus, isA<FocusScopeNode>());
    await _ctrl(tester, LogicalKeyboardKey.keyK);
    expect(find.byType(CommandPalette), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    app.setPanel(SidePanel.properties);
    manager.rootScope.requestScopeFocus();
    await tester.pump();
    expect(manager.primaryFocus, manager.rootScope);
    await _ctrl(tester, LogicalKeyboardKey.keyL);
    expect(app.sidePanel, SidePanel.assistant);
  });

  for (final root in [false, true]) {
    testWidgets(
      'drawing shortcuts leave an active project alone at the ${root ? 'window root' : 'route scope'}',
      (tester) async {
        final app = await mount(tester, const KeyboardShortcuts.defaults());
        app
          ..renameProject('Revised')
          ..renameProject('Later')
          ..undo()
          ..select({'symbol'});
        await tester.pumpAndSettle();
        final project = app.project;
        final manager = FocusManager.instance;
        final scope =
            root
                ? manager.rootScope
                : FocusScope.of(tester.element(find.byType(EditorWorkspace)));
        expect(scope == manager.rootScope, root);
        scope.requestScopeFocus();
        await tester.pumpAndSettle();
        expect(manager.primaryFocus, same(scope));
        for (final (key, control) in [
          (LogicalKeyboardKey.keyW, false),
          (LogicalKeyboardKey.keyR, false),
          (LogicalKeyboardKey.delete, false),
          (LogicalKeyboardKey.keyZ, true),
          (LogicalKeyboardKey.keyY, true),
          (LogicalKeyboardKey.f2, false),
          (LogicalKeyboardKey.pageDown, false),
        ]) {
          if (control) {
            await _ctrl(tester, key);
          } else {
            await tester.sendKeyEvent(key);
            await tester.pumpAndSettle();
          }
          expect(app.project, same(project), reason: key.keyLabel);
          expect(app.mode, CanvasMode.select, reason: key.keyLabel);
          expect(app.activeSheetId, 'first');
          expect(app.selectedIds, {'symbol'});
          expect(app.undoHistory, hasLength(1));
          expect(app.redoHistory, hasLength(1));
          expect(app.viewport.keyboardPoint, isNull);
          expect(manager.primaryFocus, same(scope));
        }
        app.setMode(CanvasMode.wire);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(app.mode, CanvasMode.wire);
      },
    );
  }

  testWidgets('root shortcuts follow the command when Ctrl+K is reassigned', (
    tester,
  ) async {
    final shortcuts = const KeyboardShortcuts.defaults()
        .withBindings(EditorCommand.commandPalette, [
          const ShortcutBinding(key: LogicalKeyboardKey.f8, control: true),
        ])
        .withBindings(EditorCommand.deleteSelection, [
          const ShortcutBinding(key: LogicalKeyboardKey.keyK, control: true),
        ]);
    final app = await mount(tester, shortcuts);
    app.select({'symbol'});
    FocusManager.instance.rootScope.requestScopeFocus();
    await tester.pumpAndSettle();
    await _ctrl(tester, LogicalKeyboardKey.keyK);
    expect(app.sheet.devices, hasLength(1));
    expect(app.canUndo, isFalse);
    expect(find.byType(CommandPalette), findsNothing);
    await _ctrl(tester, LogicalKeyboardKey.f8);
    expect(find.byType(CommandPalette), findsOneWidget);
  });

  testWidgets('Page Down keeps keyboard navigation on the project panel grip', (
    tester,
  ) async {
    final app = await mount(tester, const KeyboardShortcuts.defaults());
    final grip = findTooltip(l10n.resizePanel(l10n.projectPanelWidth));
    await tester.tap(grip);
    await tester.pumpAndSettle();
    final focus = FocusManager.instance.primaryFocus;
    final start = tester.getCenter(grip).dx;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final widened = tester.getCenter(grip).dx;
    expect(widened, greaterThan(start));
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(app.activeSheetId, 'second');
    expect(FocusManager.instance.primaryFocus, same(focus));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(tester.getCenter(grip).dx, greaterThan(widened));
  });

  testWidgets('sheet changes do not steal an active text editor', (
    tester,
  ) async {
    final app = await mount(tester, const KeyboardShortcuts.defaults());
    final search = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == l10n.findSheetOrType,
    );
    await tester.enterText(search, 'First');
    final field = tester.widget<TextField>(search);
    app.setSheet('second');
    await tester.pumpAndSettle();
    expect(field.focusNode!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    expect(app.mode, CanvasMode.select);
    await _ctrl(tester, LogicalKeyboardKey.keyK);
    expect(find.byType(CommandPalette), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(field.focusNode!.hasPrimaryFocus, isTrue);
  });

  for (final language in ['cs', 'en']) {
    testWidgets(
      'active tool follows remapped keys and the next designation ($language)',
      (tester) async {
        final original = Languages.current;
        addTearDown(() => Languages.current = original);
        Languages.current = language;
        final shortcuts = const KeyboardShortcuts.defaults()
            .withBindings(EditorCommand.rotate, [
              const ShortcutBinding(key: LogicalKeyboardKey.f8),
            ])
            .withBindings(EditorCommand.cancelTool, [
              const ShortcutBinding(key: LogicalKeyboardKey.f7),
            ]);
        final app = await mount(tester, shortcuts);
        final active = find.byKey(const ValueKey('active-tool-hint'));
        String hint() => tester.widget<Text>(active).data!;
        app.setMode(CanvasMode.place, kind: DeviceKind.breaker);
        await tester.pump();
        expect(hint(), contains('-F1'));
        expect(hint(), contains('${l10n.rotate} · F8'));
        expect(hint(), contains('F7'));
        app.placeDevice(DeviceKind.breaker, const Vec2(600, 490));
        await tester.pumpAndSettle();
        expect(app.sheet.devices, hasLength(2), reason: app.status);
        expect(hint(), contains('-F2'), reason: app.placingDesignation);
        app.setMode(CanvasMode.wire);
        await tester.pump();
        expect(hint(), contains(l10n.clickTheFirstAndSecondConnectionPoints));
        expect(hint(), contains('F7'));
        expect(hint(), isNot(contains('F8')));
        expect(hint(), isNot(contains('-F')));
        app.setMode(CanvasMode.select);
        await tester.pump();
        expect(active, findsNothing);
      },
    );
  }

  testWidgets(
    'bare arrows move the caret in search and the selection on canvas',
    (tester) async {
      final app = await mount(tester, const KeyboardShortcuts.defaults());
      app.select({'symbol'});
      final search = find.byWidgetPredicate(
        (w) =>
            w is TextField && w.decoration?.hintText == 'Najít list nebo typ…',
      );
      await tester.tap(search);
      await tester.enterText(search, 'First');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(
        tester.widget<TextField>(search).controller!.selection.extentOffset,
        4,
      );
      expect(app.canUndo, isFalse);
      app.viewport.focus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(app.sheet.devices.single.position, const Vec2(390, 300));
      expect(app.undoHistory, hasLength(1));
      app.undo();
      await tester.pumpAndSettle();
      expect(app.sheet.devices.single.position, const Vec2(400, 300));
    },
  );

  testWidgets(
    'stored page shortcuts replace defaults and update toolbar and help',
    (tester) async {
      final shortcuts = const KeyboardShortcuts.defaults()
          .withBindings(EditorCommand.nextSheet, [
            const ShortcutBinding(key: LogicalKeyboardKey.f8),
          ])
          .withBindings(EditorCommand.previousSheet, [
            const ShortcutBinding(key: LogicalKeyboardKey.f7),
          ]);
      final app = await mount(tester, shortcuts);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      expect(app.activeSheetId, 'first');
      expect(findTooltip('Následující list · F8'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.f8);
      await tester.pumpAndSettle();
      expect(app.activeSheetId, 'second');
      await tester.sendKeyEvent(LogicalKeyboardKey.f7);
      await tester.pumpAndSettle();
      expect(app.activeSheetId, 'first');
      await tester.ensureVisible(findTooltip('Ovládání a klávesové zkratky'));
      await tester.tap(findTooltip('Ovládání a klávesové zkratky'));
      await tester.pumpAndSettle();
      expect(find.textContaining('F8 — Následující list'), findsOneWidget);
      expect(app.dirty, isFalse);
    },
  );

  testWidgets(
    'canvas properties, delete, cancel and held pan obey remapped chords',
    (tester) async {
      final shortcuts = const KeyboardShortcuts.defaults()
          .withBindings(EditorCommand.editProperties, [
            const ShortcutBinding(key: LogicalKeyboardKey.f3),
          ])
          .withBindings(EditorCommand.deleteSelection, [
            const ShortcutBinding(key: LogicalKeyboardKey.f9),
          ])
          .withBindings(EditorCommand.cancelTool, [
            const ShortcutBinding(key: LogicalKeyboardKey.keyU),
          ])
          .withBindings(EditorCommand.temporaryPan, [
            const ShortcutBinding(key: LogicalKeyboardKey.keyI),
          ]);
      final app = await mount(tester, shortcuts);
      app.select({'symbol'});
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f4);
      await tester.pumpAndSettle();
      expect(find.text('Vlastnosti přístroje'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.f3);
      await tester.pumpAndSettle();
      expect(find.text('Vlastnosti přístroje'), findsOneWidget);
      await tester.tap(find.text('Zavřít'));
      await tester.pumpAndSettle();
      app.viewport.focus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(app.sheet.devices, hasLength(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pump();
      expect(app.sheet.devices, isEmpty);
      app.setMode(CanvasMode.drawLine);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(app.mode, CanvasMode.drawLine);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyU);
      await tester.pump();
      expect(app.mode, CanvasMode.select);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      expect(app.viewport.hasActiveGesture, isFalse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyI);
      expect(app.viewport.hasActiveGesture, isTrue);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyI);
      expect(app.viewport.hasActiveGesture, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(milliseconds: 600));
    },
  );

  testWidgets(
    'remapping does not steal typing or native text selection shortcuts',
    (tester) async {
      final shortcuts = const KeyboardShortcuts.defaults()
          .withBindings(EditorCommand.nextSheet, [
            const ShortcutBinding(key: LogicalKeyboardKey.keyN),
          ])
          .withBindings(EditorCommand.openProject, [
            const ShortcutBinding(key: LogicalKeyboardKey.keyA, control: true),
          ])
          .withBindings(EditorCommand.selectAll, []);
      final app = await mount(tester, shortcuts);
      final search = find.byWidgetPredicate(
        (w) =>
            w is TextField && w.decoration?.hintText == 'Najít list nebo typ…',
      );
      await tester.tap(search);
      await tester.enterText(search, 'First');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      expect(app.activeSheetId, 'first');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      final field = tester.widget<TextField>(search);
      expect(
        field.controller!.selection,
        const TextSelection(baseOffset: 0, extentOffset: 5),
      );
      app.viewport.focus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.pumpAndSettle();
      expect(app.activeSheetId, 'second');
      expect(app.dirty, isFalse);
    },
  );

  testWidgets(
    'program settings opens the shortcut configuration without editing the project',
    (tester) async {
      final app = await mount(tester, const KeyboardShortcuts.defaults());
      await tester.ensureVisible(findTooltip('Nastavení programu'));
      await tester.tap(findTooltip('Nastavení programu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Klávesové zkratky…'));
      await tester.pumpAndSettle();
      expect(find.text('Klávesové zkratky'), findsOneWidget);
      await tester.tap(find.text('Zrušit'));
      await tester.pumpAndSettle();
      expect(app.dirty, isFalse);
      expect(app.canUndo, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saving a shortcut through program settings takes effect immediately',
    (tester) async {
      final app = await mount(tester, const KeyboardShortcuts.defaults());
      await tester.ensureVisible(findTooltip('Nastavení programu'));
      await tester.tap(findTooltip('Nastavení programu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Klávesové zkratky…'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('shortcuts-search')),
        'nasledujici',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('shortcut-binding-nextSheet-0')),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f8);
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Uložit'),
        ),
      );
      await tester.pumpAndSettle();
      expect(findTooltip('Následující list · F8'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      expect(app.activeSheetId, 'first');
      await tester.sendKeyEvent(LogicalKeyboardKey.f8);
      await tester.pumpAndSettle();
      expect(app.activeSheetId, 'second');
      expect(app.dirty, isFalse);
      final restored = KeyboardShortcutPreferences();
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.value.labelFor(EditorCommand.nextSheet), 'F8');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'native word deletion and navigation take priority over remapped project commands',
    (tester) async {
      final shortcuts = const KeyboardShortcuts.defaults().withBindings(
        EditorCommand.commandPalette,
        [
          const ShortcutBinding(
            key: LogicalKeyboardKey.backspace,
            control: true,
          ),
          const ShortcutBinding(key: LogicalKeyboardKey.delete, control: true),
          const ShortcutBinding(
            key: LogicalKeyboardKey.arrowLeft,
            control: true,
          ),
          const ShortcutBinding(key: LogicalKeyboardKey.home, control: true),
        ],
      );
      final app = await mount(tester, shortcuts);
      final search = find.byWidgetPredicate(
        (w) =>
            w is TextField && w.decoration?.hintText == 'Najít list nebo typ…',
      );
      await tester.tap(search);
      Future<void> chord(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(find.text('Hledat příkaz…'), findsNothing);
      }

      final field = tester.widget<TextField>(search).controller!;
      await tester.enterText(search, 'first second');
      await chord(LogicalKeyboardKey.backspace);
      expect(field.text.length, lessThan('first second'.length));
      await tester.enterText(search, 'first second');
      await chord(LogicalKeyboardKey.arrowLeft);
      expect(field.selection.extentOffset, lessThan(field.text.length));
      await chord(LogicalKeyboardKey.home);
      expect(field.selection.extentOffset, 0);
      await chord(LogicalKeyboardKey.delete);
      expect(field.text.length, lessThan('first second'.length));
      expect(app.dirty, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}

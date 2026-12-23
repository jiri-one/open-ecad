// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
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
  final app = await mountEditor(tester, contactProject());
  await _tap(tester, find.text(l10n.devices).first);
  await _tap(tester, _key('electrical-links'));
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a remote locked wiring occurrence also blocks editor actions', (
    tester,
  ) async {
    final p = contactProject();
    final page = p.pages.single, devices = page.devices;
    final source = p.copyWith(
      pages: [
        page.copyWith(devices: [devices[0], devices[2]]),
        Sheet(
          id: 'locked',
          number: '2',
          name: 'Locked',
          locked: true,
          devices: [devices[1], devices[3]],
        ),
      ],
    );
    final app = await mountEditor(tester, source);
    await _tap(tester, find.text(l10n.devices).first);
    await _tap(tester, _key('electrical-links'));
    await _tap(tester, _key('add-bridge'));
    expect(app.project.electricalLinks.isEmpty, isTrue);
    expect(
      find.textContaining(Msg.lockedSheetEdit('2').render()),
      findsWidgets,
    );
    await _tap(tester, find.text(l10n.connectorPairs));
    await _tap(tester, _key('pair-connectors'));
    expect(app.project.electricalLinks.isEmpty, isTrue);
    expect(
      find.textContaining(Msg.lockedSheetEdit('2').render()),
      findsWidgets,
    );
  });
  testWidgets(
    'new pins are numbered separately on each side and paired again by designation',
    (tester) async {
      final app = await mountEditor(tester, contactProject(linked: true));
      for (final (id, kind, x) in [
        ('M', DeviceKind.plugM, 850.0),
        ('F', DeviceKind.plugF, 960.0),
      ]) {
        expect(
          app.addOccurrence(
            app.project.componentById(id)!,
            kind: kind,
            position: Vec2(x, 300),
          ),
          isTrue,
        );
        await tester.pumpAndSettle();
        final rows = LinkReport(app.project).pins(componentId: id);
        expect(rows.map((row) => row['pin']), ['1', '2']);
      }
      expect(LinkIndex(app.project).missing, isEmpty);
      app.undo();
      await tester.pumpAndSettle();
      expect(LinkIndex(app.project).missing.single.name, '2');
    },
  );

  testWidgets(
    'bridge, pair and disconnect are separate reversible editor actions',
    (tester) async {
      final app = await _open(tester);
      await _tap(tester, _key('add-bridge'));
      expect(app.project.electricalLinks.bridges, hasLength(1));
      expect(find.textContaining(l10n.bridgeChain(1)), findsOneWidget);
      await _tap(tester, find.byTooltip(l10n.breakBridge));
      expect(app.project.electricalLinks.bridges, isEmpty);
      await _tap(tester, find.text(l10n.connectorPairs));
      await _tap(tester, _key('pair-connectors'));
      expect(LinkIndex(app.project).counterpart('M')?.id, 'F');
      await _tap(tester, find.byTooltip(l10n.releaseConnector).last);
      expect(app.project.electricalLinks.pairs, isEmpty);
      await _tap(tester, find.byTooltip(l10n.close).last);
      app.undo();
      await tester.pumpAndSettle();
      expect(LinkIndex(app.project).counterpart('F')?.id, 'M');
      app.undo();
      app.undo();
      await tester.pumpAndSettle();
      expect(app.project.electricalLinks.bridges, hasLength(1));
      expect(app.project.electricalLinks.pairs, isEmpty);
      app.redo();
      await tester.pumpAndSettle();
      expect(app.project.electricalLinks.isEmpty, isTrue);
    },
  );

  testWidgets('a stale dialog never edits an updated document', (tester) async {
    final app = await _open(tester);
    await _tap(tester, _key('add-bridge'));
    app.undo();
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip(l10n.breakBridge));
    expect(find.text(FrameEditGuard.staleMessage), findsOneWidget);
    expect(app.project.electricalLinks.isEmpty, isTrue);
  });

  test('clipboard remaps both sides and drops links crossing its boundary', () {
    final p = contactProject(linked: true);
    SchematicFragment fragment(Set<String> ids) => SchematicFragment.capture(
      project: p,
      sheet: p.pages.single,
      selectedIds: ids,
      sessionId: 'session',
      instanceId: 'instance',
      generation: 1,
    );
    final selection = fragment({'a', 'b', 'pinM', 'pinF'});
    final restored = SchematicFragment.decode(selection.encode());
    final copied = restored.prepareCopy(p, p.pages.single, sameDocument: true);
    final links = LinkIndex(copied.preview);
    expect(links.chains.single.ends.first.componentId, isNot('component_a'));
    final pair = copied.preview.electricalLinks.pairs.single;
    expect(links.counterpart(pair.socketId)!.id, pair.plugId);
    expect(pair.plugId, isNot('M'));
    expect(fragment({'b', 'pinM'}).data.electricalLinks.isEmpty, isTrue);
  });
}

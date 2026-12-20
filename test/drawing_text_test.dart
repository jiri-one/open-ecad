// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-canvas/src/editor/tests.rs and
// crates/openecraft-canvas/src/editor/text_frame/tests.rs. See THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show ValueKey;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'continuation_fixtures.dart' show continuationProject;
import 'mirror_test.dart' show mountEditor, screenPoint;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final field = find.byKey(const ValueKey('drawing-text'));
  testWidgets(
    'successive text clicks commit once each and Escape adds nothing',
    (tester) async {
      final app = await mountEditor(tester, continuationProject());
      app.setMode(CanvasMode.drawText);
      await tester.pumpAndSettle();
      for (var i = 1; i <= 3; i++) {
        final pt = Vec2(300 + i * 200.0, 300);
        await tester.tapAt(screenPoint(tester, app, pt));
        await tester.pumpAndSettle();
        expect(field, findsOneWidget);
        await tester.enterText(field, 'Přívod $i\nZařízení');
        expect(app.sheet.graphics, hasLength(i - 1));
        await tester.sendKeyEvent(
          i == 3 ? LogicalKeyboardKey.escape : LogicalKeyboardKey.enter,
        );
        await tester.pumpAndSettle();
        expect(field, findsNothing);
        final count = i == 3 ? 2 : i;
        expect(app.sheet.graphics, hasLength(count));
        expect(app.undoHistory, hasLength(count));
        expect(app.selectedIds, {app.sheet.graphics.last.id});
        expect(app.sheet.graphics.last.text, 'Přívod $count\nZařízení');
        expect(app.mode, CanvasMode.drawText);
      }
      app.undo();
      expect(app.sheet.graphics.single.text, 'Přívod 1\nZařízení');
    },
  );

  testWidgets('editing free text records only the changed value', (
    tester,
  ) async {
    final app = await mountEditor(tester, continuationProject());
    final original = DrawingElement(
      id: 'caption',
      kind: DrawingKind.text,
      position: const Vec2(540, 260),
      width: 260,
      height: 70,
      text: 'Přívod',
    );
    app.createGraphic(original);
    await tester.pumpAndSettle();
    for (final changed in [false, true]) {
      final point = screenPoint(tester, app, const Vec2(670, 295));
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 90));
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);
      if (changed) await tester.enterText(field, 'Vývod 2');
      await tester.tap(find.text(l10n.apply));
      await tester.pumpAndSettle();
      expect(app.undoHistory, hasLength(changed ? 2 : 1));
      expect(app.sheet.graphics.single.text, changed ? 'Vývod 2' : 'Přívod');
      expect(app.sheet.graphics.single.position, original.position);
    }
    app.undo();
    expect(app.sheet.graphics.single.toJson(), original.toJson());
  });
}

// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/widgets/unplaced_functions.dart';

EcadProject _book() {
  final pages = <Sheet>[], items = <Component>[];
  for (var n = 0; n < 400; n++) {
    final devices = <Device>[];
    for (var i = 0; i < 30; i++) {
      final number = items.length + 1;
      final coil = createBuiltinComponent(
        componentId: 'part$number',
        deviceId: 'coil$number',
        kind: DeviceKind.coil,
        designation: '-K$number',
        articleId: 'module',
        mode: i < 5 ? OccurrenceMode.reference : OccurrenceMode.wiring,
        position: Vec2(120 + i ~/ 10 * 260, 100 + i % 10 * 64.0),
      );
      items.add(coil.component);
      devices.add(coil.device);
    }
    pages.add(
      Sheet(
        id: 'page$n',
        name: 'Controls',
        number: '${n + 1}',
        devices: devices,
      ),
    );
  }
  return EcadProject(
    id: 'controls',
    name: 'Controls',
    pages: pages,
    components: items,
    articles: [
      Article(
        id: 'module',
        name: 'Module',
        unit: QuantityUnit.piece,
        composition: ArticleComposition(
          functions: [
            ArticleFunctionTemplate(
              DeviceKind.coil,
              ArticleFunctionTemplate.labelsFor(DeviceKind.coil),
            ),
            for (var i = 1; i <= 23; i++)
              ArticleFunctionTemplate(DeviceKind.coil, ['${i}A1', '${i}A2']),
          ],
        ),
      ),
    ],
  );
}

Future<void> _open(WidgetTester tester, int count) async {
  Component coil(int n) =>
      createBuiltinComponent(
        componentId: 'part$n',
        deviceId: 'dev$n',
        kind: DeviceKind.coil,
        designation: '-K$n',
        position: Vec2.zero,
      ).component;
  final project = EcadProject(
    id: 'controls',
    name: 'Controls',
    articles: [
      Article(
        id: 'module',
        name: 'Module',
        unit: QuantityUnit.piece,
        composition: ArticleComposition(
          functions: [
            ArticleFunctionTemplate(DeviceKind.coil, ['A1', 'A2']),
          ],
        ),
      ),
    ],
    components: [
      const Component(id: 'part1', designation: '-K1', articleId: 'module'),
      for (var i = 2; i <= count; i++) coil(i),
    ],
    pages: [Sheet(id: 's', name: 'Sheet', number: '1')],
  );
  final app = EditorController(initialProject: project, autosaveEnabled: false);
  addTearDown(app.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder:
              (context) => TextButton(
                onPressed: () => showUnplacedFunctions(context, app),
                child: const Text('Open'),
              ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pump();
}

void main() {
  testWidgets(
    'a template switch cancels older batches even when the same mode returns',
    (tester) async {
      await _open(tester, 4300);
      final cancelled = <FunctionRows?>[];
      for (final next in [true, false, true]) {
        final builder = tester.widget<FutureBuilder<FunctionRows?>>(
          find.byType(FutureBuilder<FunctionRows?>),
        );
        builder.future!.then(cancelled.add);
        tester
            .widget<CheckboxListTile>(find.byType(CheckboxListTile))
            .onChanged!(next);
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 1));
      expect(cancelled, [null, null, null]);
      await tester.pumpAndSettle();
      expect(find.textContaining('-K1 · '), findsOneWidget);
      expect(find.textContaining('-K2 · '), findsOneWidget);
    },
  );

  testWidgets('revisiting loaded rows never replaces them with a spinner', (
    tester,
  ) async {
    await _open(tester, 2);
    await tester.pumpAndSettle();
    expect(find.textContaining('-K1 · '), findsNothing);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(find.textContaining('-K1 · '), findsOneWidget);
    for (final show in [false, true]) {
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('-K2 · '), findsOneWidget);
      expect(
        find.textContaining('-K1 · '),
        show ? findsOneWidget : findsNothing,
      );
      await tester.pumpAndSettle();
    }
  });
  test(
    '400 sheets yield between batches and filters reuse the indexed entries',
    () async {
      final resolver = ProjectResolver(_book());
      var checks = 0;
      final rows = await prepareFunctionRows(
        resolver,
        includeReserves: true,
        active: () {
          checks++;
          return true;
        },
      );
      expect(checks, greaterThan(30));
      expect(rows![null], hasLength(278000));
      expect(rows[FunctionPlacement.referenceOnly], hasLength(2000));
      expect(
        rows[FunctionPlacement.referenceOnly]!.first,
        same(rows[null]!.first),
      );
      expect(rows[FunctionPlacement.missing], isNull);
      var cancelled = false;
      final pending = prepareFunctionRows(
        resolver,
        includeReserves: false,
        active: () => !cancelled,
      );
      cancelled = true;
      expect(await pending, isNull);
    },
  );
}

// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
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

void main() {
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

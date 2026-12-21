// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

EcadProject emptyBlockProject() => EcadProject(
  id: 'target',
  name: 'Target',
  pages: [Sheet(id: 's', name: 'Sheet', number: '1')],
);

EcadProject blockLibrary() {
  final seed = createBuiltinComponent(
    componentId: 'coil',
    deviceId: 'pin',
    kind: DeviceKind.coil,
    designation: '-K1',
    position: const Vec2(200, 200),
    description: r'Pump ${V} V',
  );
  final symbol = CustomSymbol(
    key: 'library-coil',
    name: 'Coil',
    library: 'Motors',
    revision: 1,
    drawing: definitionFor(DeviceKind.coil),
  );
  final original = ProjectEngine(
    emptyBlockProject().copyWith(
      components: [seed.component],
      articles: const [
        Article(id: 'catalog-article', name: 'Pilot', unit: QuantityUnit.piece),
      ],
      pages: [
        emptyBlockProject().pages.single.copyWith(devices: [seed.device]),
      ],
    ),
  );
  original.execute(
    symbolUpdate(original.project, symbol, copyFrom: DeviceKind.coil),
    expectedRevision: 0,
  );
  final definition = BlockDefinition.capture(
    original.project,
    original.project.pages.single,
    {'pin'},
    name: 'Pump',
    variant: 'A',
    templates: {
      'coil': BlockTextTemplate(['Pump ', ' V'], ['V']),
    },
    parameters: const [
      BlockParameter('V', BlockValue.number, initial: '24'),
      BlockParameter(
        'PART',
        BlockValue.article,
        initial: 'catalog-article',
        target: 'coil',
      ),
    ],
  );
  return emptyBlockProject().copyWith(blockDefinitions: [definition]);
}

EcadProject manyBlockSheets(int count) {
  final base = blockLibrary();
  final d = base.blockDefinitions.single;
  final pages = <Sheet>[], components = <Component>[];
  for (var i = 0; i < count; i++) {
    final sheet = Sheet(id: 's$i', number: '${i + 1}', name: 'Pump');
    final copy = prepareLinkedBlock(base, sheet, d, values: {'PART': ''});
    final devices = [...copy.sheet.devices];
    components.add(
      copy.preview.components.single.copyWith(
        reference: null,
        designation: '-K${6 * i + 1}',
      ),
    );
    for (var j = 2; j <= 6; j++) {
      final seed = createBuiltinComponent(
        componentId: 'coil-$i-$j',
        deviceId: 'dev-$i-$j',
        kind: DeviceKind.coil,
        designation: '-K${6 * i + j}',
        position: Vec2(100.0 * j + 100, 200),
      );
      components.add(seed.component);
      devices.add(seed.device);
    }
    pages.add(copy.sheet.copyWith(devices: devices, blocks: [copy.instance]));
  }
  final data = d.source.data;
  final next = d.revise(
    templates: {
      'coil': BlockTextTemplate(['Main pump ', ' V'], ['V']),
    },
    source: SchematicSelection(
      data.copyWith(
        components: [
          data.components.single.copyWith(description: r'Main pump ${V} V'),
        ],
      ),
      d.source.anchor,
    ),
  );
  return base.copyWith(
    pages: pages,
    components: components,
    customSymbols: d.source.data.customSymbols,
    blockDefinitions: [d, next],
  );
}

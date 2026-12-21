// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

DinRail benchRail({
  String id = 'upper',
  double y = 50,
  bool vertical = false,
  double length = 240,
  String? stock = 'stock',
  double reserve = 12,
  String? profileType,
}) => DinRail(
  id: id,
  name: 'Profile $id',
  profileType: profileType,
  materialComponentId: stock,
  startMm: vertical ? const Vec2(200, 20) : Vec2(20, y),
  axis: vertical ? RailAxis.vertical : RailAxis.horizontal,
  lengthMm: length,
  widthMm: 18,
  depthMm: 8,
  reserveStartMm: reserve,
  reserveEndMm: 18,
);

const benchItem = MountingPlacement(
  id: 'first',
  componentId: 'one',
  centerMm: Vec2(80, 50),
  railId: 'upper',
  requirements: MountingRequirements(
    clearanceMm: MountingMargins(left: 6, right: 4),
    lossWatts: 12,
    entry: CableEntry.top,
  ),
);
const looseItem = MountingPlacement(
  id: 'second',
  componentId: 'two',
  centerMm: Vec2(110, 110),
);

EcadProject wiredTerminalProject({
  bool reversed = false,
  bool external = true,
}) {
  final sample = cabinetProject(
    placements: [
      benchItem.copyWith(requirements: const MountingRequirements()),
    ],
  );
  final terminal =
      createTerminalComponent(
        componentId: 'one',
        deviceId: 'end',
        stripId: 'strip',
        number: '1',
        position: Vec2.zero,
      ).component;
  const local = CableEnd(componentId: 'one');
  final other =
      external
          ? const CableEnd(externalTarget: 'Bench')
          : const CableEnd(componentId: 'two');
  return sample.copyWith(
    terminalStrips: [
      TerminalStrip(
        id: 'strip',
        reference: ComponentReference(localDesignation: 'X1'),
      ),
    ],
    components: [
      for (final c in sample.components)
        if (c.id == 'one')
          terminal.copyWith(mountingSizeOverrideMm: c.mountingSizeOverrideMm)
        else
          c,
      Component(
        id: 'cable',
        kind: ComponentKind.material,
        designation: '-W1',
        quantity: const Quantity.millimetres(700),
        cable: CableSpec(
          type: 'Flexible',
          coreCount: 3,
          from: reversed ? other : local,
          to: reversed ? local : other,
        ),
      ),
    ],
  );
}

EcadProject cabinetProject({
  List<DinRail>? rails,
  List<MountingPlacement> placements = const [benchItem],
  int? stockMm = 480,
  bool locked = false,
}) {
  final surface = MountingLayout(
    id: 'panel',
    name: 'Test plate',
    widthMm: 280,
    heightMm: 240,
    usableDepthMm: 65,
    surfaceComponentId: 'plate',
    enclosureComponentId: 'box',
    marginsMm: const MountingMargins(left: 10, top: 15, bottom: 15, right: 10),
    rails: rails ?? [benchRail(), benchRail(id: 'lower', y: 190)],
    placements: placements,
  );
  return EcadProject(
    id: 'lab',
    name: 'Mounting lab',
    mountingLayouts: [surface],
    articles: const [
      Article(
        id: 'profile',
        name: 'Test profile',
        unit: QuantityUnit.metre,
        packSize: Quantity.millimetres(1000),
      ),
    ],
    components: [
      const Component(id: 'plate', designation: '-P1'),
      const Component(id: 'box', designation: '-E1'),
      Component(
        id: 'stock',
        kind: ComponentKind.material,
        designation: 'Profile',
        articleId: 'profile',
        quantity: Quantity.millimetres(stockMm),
      ),
      for (final (i, id) in ['one', 'two', 'three', 'four'].indexed)
        Component(
          id: id,
          designation: '-K$i',
          mountingSizeOverrideMm: const DimensionsMm(
            width: 20,
            height: 36,
            depth: 45,
          ),
        ),
    ],
    pages: [
      for (final (i, id) in ['front', 'detail'].indexed)
        Sheet(
          id: id,
          name: 'Test $i',
          number: '${i + 1}',
          type: SheetType.cabinetLayout,
          locked: locked && i == 1,
          width: 1000,
          height: 1000,
          paperSizeMm: const SizeMm(width: 400, height: 400),
          mountingView: MountingView(
            layoutId: 'panel',
            scaleDenominator: i == 0 ? 1 : 2,
            viewport: const RectUnits(x: 40, y: 40, width: 840, height: 840),
          ),
        ),
    ],
  );
}

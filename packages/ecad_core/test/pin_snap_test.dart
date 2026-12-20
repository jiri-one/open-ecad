// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-model/src/snap_lines/tests.rs: grid, pin offsets and selection.
// openecraft-canvas/src/editor/tests.rs: rotation, edits and wire midpoints.
// openecraft-core/src/spatial/tests.rs: hidden targets. See THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

Device _rotated(Vec2 position) =>
    block('part', position, PortSide.top).copyWith(
      rotation: 90,
      symbol: PortBlockSpec(
        width: 20,
        height: 26,
        ports: [
          for (final side in [PortSide.top, PortSide.bottom])
            BlockPort(
              id: side.name,
              terminalId: 'terminal_${side.name}',
              side: side,
              fraction: .5,
            ),
        ],
      ),
    );

void main() {
  final pin = block('pin', const Vec2(33.5, 50), PortSide.bottom);
  final wire = Wire(
    id: 'wire',
    from: const TerminalRef(deviceId: 'a', portId: 'port'),
    to: const TerminalRef(deviceId: 'b', portId: 'port'),
    waypoints: const [Vec2(74.5, 71.75)],
  );
  final sheet = Sheet(
    id: 'sheet',
    name: 'Wiring',
    number: '1',
    devices: [
      pin,
      block('a', const Vec2(86, 10), PortSide.bottom),
      block('b', const Vec2(86, 120), PortSide.top),
    ],
    wires: [wire],
  );
  final snap = PinSnap(sheet, grid: 10);

  test('only off-grid pin and wire end coordinates attract a point', () {
    expect(snap.snapPoint(const Vec2(33.2, 57.5)), const Vec2(33.5, 60));
    expect(snap.snapPoint(const Vec2(86.4, 203)), const Vec2(86, 200));
    expect(snap.snapPoint(const Vec2(89, 203)), const Vec2(90, 200));
    expect(snap.snapPoint(const Vec2(74.4, 71.8)), const Vec2(70, 70));
  });

  test('a change of grid spacing reclassifies the same wire ends', () {
    final device = _rotated(const Vec2(73.2, 159.8));
    expect(snap.snapPlacement(device), const Vec2(73, 160));
    expect(PinSnap(sheet, grid: 2).snapPlacement(device), const Vec2(74, 160));
    expect(
      PinSnap(sheet, grid: 2).snapPoint(const Vec2(33.3, 5.2)),
      const Vec2(33.5, 6),
    );
  });

  test('a rotated pin lands on one axis and moves to another', () {
    final device = _rotated(const Vec2(46.6, 157));
    final origin = snap.snapPlacement(device);
    expect(origin, const Vec2(46.5, 160));
    final placed = device.copyWith(position: origin);
    expect(worldPortPosition(placed, 'bottom'), const Vec2(33.5, 160));
    final after = sheet.copyWith(devices: [...sheet.devices, placed]);
    final move = PinSnap(after, grid: 10, movingIds: {placed.id});
    for (final dx in [52.2, 52.8]) {
      final delta = move.snapDelta(Vec2(dx, -1.5));
      expect(delta, const Vec2(52.5, 0));
      final moved = placed.copyWith(position: origin + delta);
      expect(worldPortPosition(moved, 'bottom'), const Vec2(86, 160));
    }
  });

  test('the two ends of a moving wire snap to stationary pins', () {
    final bent = sheet.copyWith(
      devices: [
        pin,
        sheet.devices[1],
        block('b', const Vec2(136, 120), PortSide.top),
      ],
    );
    final move = PinSnap(bent, grid: 10, movingIds: {wire.id});
    expect(move.snapDelta(const Vec2(-52.3, 2)), const Vec2(-52.5, 0));
    expect(move.snapDelta(const Vec2(-102.3, 2)), const Vec2(-102.5, 0));
    expect(move.snapPoint(const Vec2(86, 20)), const Vec2(90, 20));
  });

  test('a selection cannot target its own pins or attached wire ends', () {
    final move = PinSnap(sheet, grid: 10, movingIds: {'pin', 'a', 'b'});
    expect(move.snapDelta(const Vec2(52.4, 1)), const Vec2(50, 0));
    expect(move.snapDelta(const Vec2(-52.4, 1)), const Vec2(-50, 0));
    expect(move.snapDelta(Vec2.zero), Vec2.zero);
  });

  test('a stationary pin coincident with a moving pin remains a target', () {
    final shared = sheet.copyWith(
      devices: [...sheet.devices, pin.copyWith(id: 'copy')],
    );
    final move = PinSnap(shared, grid: 10, movingIds: {'pin', 'a', 'b'});
    expect(move.snapDelta(const Vec2(-52.4, 1)), const Vec2(-52.5, 0));
  });

  test(
    'different members can align with a marker and a corner in one move',
    () {
      final group = sheet.copyWith(
        devices: [pin, block('other', const Vec2(200, 121), PortSide.top)],
        wires: [],
        continuations: const [
          ContinuationMarker(
            id: 'marker',
            linkId: 'link',
            position: Vec2(86, 200),
          ),
        ],
        corners: const [
          ConnectionCorner(id: 'corner', position: Vec2(400, 143.5)),
        ],
      );
      final move = PinSnap(group, grid: 10, movingIds: {'pin', 'other'});
      expect(move.snapDelta(const Vec2(52.3, 42.7)), const Vec2(52.5, 42.5));
    },
  );

  test('an on-grid sheet keeps grid rounding even for offset pins', () {
    final aligned = sheet.copyWith(
      devices: [
        block('a', const Vec2(80, 10), PortSide.bottom),
        block('b', const Vec2(80, 120), PortSide.top),
      ],
    );
    final grid = PinSnap(aligned, grid: 10);
    const raw = Vec2(66.9, -15);
    expect(grid.snapPoint(raw), raw.snapped(10));
    expect(grid.snapPlacement(_rotated(raw)), raw.snapped(10));
  });

  test('references and hidden owners contribute no pins through wires', () {
    final withReference = sheet.copyWith(
      devices: [
        pin.copyWith(mode: OccurrenceMode.reference),
        ...sheet.devices.skip(1),
      ],
    );
    final filtered = PinSnap(withReference, grid: 10, hiddenIds: {'a', 'b'});
    expect(filtered.snapPoint(const Vec2(33.6, 60)), const Vec2(30, 60));
    expect(filtered.snapPoint(const Vec2(86.2, 20)), const Vec2(90, 20));
    expect(
      PinSnap(withReference, grid: 10).snapPoint(const Vec2(86.2, 20)),
      const Vec2(86, 20),
    );
  });

  test('a symbol without wiring pins follows the grid alone', () {
    final reference = _rotated(
      const Vec2(73.2, 157),
    ).copyWith(mode: OccurrenceMode.reference);
    final empty = _rotated(
      const Vec2(33.6, 157),
    ).copyWith(symbol: PortBlockSpec(width: 20, height: 26));
    expect(snap.snapPlacement(reference), const Vec2(70, 160));
    expect(snap.snapPlacement(empty), const Vec2(30, 160));
  });

  test('a nearby wire midpoint cannot pull the origin off a pin alignment', () {
    final straight = sheet.copyWith(
      devices: [
        block('a', const Vec2(23.5, 85.5), PortSide.right),
        block('b', const Vec2(129.5, 85.5), PortSide.left),
        block('target', const Vec2(89, 180), PortSide.top),
      ],
      wires: [wire.copyWith(waypoints: [])],
    );
    final route = SheetRouting(straight).route(straight.wires.single).points;
    expect((route.first + route.last) / 2, const Vec2(76.5, 85.5));
    final device = _rotated(const Vec2(76.4, 85.3));
    expect(
      PinSnap(straight, grid: 10).snapPlacement(device),
      const Vec2(76, 85.5),
    );
  });

  test('nearby pins connect only once the placement aligns them', () {
    final source = block('source', const Vec2(40, 100.002), PortSide.right);
    final target = block('target', const Vec2(200, 100.003), PortSide.left);
    final before = sheet.copyWith(devices: [source], wires: []);
    final position = PinSnap(before, grid: 10).snapPlacement(target);
    expect(position, const Vec2(200, 100.002));
    expect(
      AutoConnect.wires(before.copyWith(devices: [source, target])),
      isEmpty,
    );
    final aligned = before.copyWith(
      devices: [source, target.copyWith(position: position)],
    );
    expect(AutoConnect.wires(aligned).single.isAutomatic, isTrue);
    expect(before.devices, [source]);
  });

  test('a changed sheet with the same IDs gets fresh axes', () {
    final changed = sheet.copyWith(
      devices: [
        pin.copyWith(position: const Vec2(34.5, 50)),
        ...sheet.devices.skip(1),
      ],
    );
    const raw = Vec2(33.6, 43);
    expect(snap.snapPoint(raw), const Vec2(33.5, 40));
    expect(PinSnap(changed, grid: 10).snapPoint(raw), const Vec2(34.5, 40));
    expect(snap.snapPoint(raw), const Vec2(33.5, 40));
  });

  test('decimal midpoints favor the grid without widening the tie', () {
    final page = sheet.copyWith(
      devices: [block('target', const Vec2(20.2, 110), PortSide.top)],
      wires: [],
    );
    final axes = PinSnap(page, grid: 10);
    for (final (x, expected) in [
      (20.1 - 1e-10, 20.0),
      (20.1, 20.0),
      (20.1 + 1e-10, 20.2),
    ]) {
      expect(axes.snapPoint(Vec2(x, 100)), Vec2(expected, 100));
    }
  });

  test('the grid wins an exact tie on either axis and only on its side', () {
    final target = sheet.copyWith(
      devices: [block('target', const Vec2(86, -76), PortSide.top)],
      wires: [],
    );
    final axes = PinSnap(target, grid: 10);
    const below = 82.99999999999999, above = 83.00000000000001;
    expect(axes.snapPoint(const Vec2(83, -83)), const Vec2(80, -80));
    expect(axes.snapPoint(const Vec2(below, -above)), const Vec2(80, -86));
    expect(axes.snapPoint(const Vec2(above, -below)), const Vec2(86, -80));
  });

  test('a rotated pin competes against rounding the placement origin', () {
    Vec2 place(double x) => snap.snapPlacement(_rotated(Vec2(x, 158)));
    expect(place(71.5 - 1e-10), const Vec2(70, 160));
    expect(place(71.5), const Vec2(70, 160));
    expect(place(71.5 + 1e-10), const Vec2(73, 160));
  });

  test('a drag compares the unrounded delta to the grid and the pin shift', () {
    final move = PinSnap(sheet, grid: 10, movingIds: {pin.id});
    Vec2 drag(double dx) => move.snapDelta(Vec2(dx, 0));
    expect(drag(51.25 - 1e-10), const Vec2(50, 0));
    expect(drag(51.25), const Vec2(50, 0));
    expect(drag(51.25 + 1e-10), const Vec2(52.5, 0));
  });

  test('tied pin shifts use the same coordinate in either selection order', () {
    final other = block('other', const Vec2(35.5, 150), PortSide.top);
    for (final selection in [
      [pin, other],
      [other, pin],
    ]) {
      final page = sheet.copyWith(
        devices: [...selection, ...sheet.devices.skip(1)],
      );
      final move = PinSnap(page, grid: 10, movingIds: {'pin', 'other'});
      expect(move.snapDelta(const Vec2(51.5, 0)), const Vec2(50.5, 0));
    }
  });
}

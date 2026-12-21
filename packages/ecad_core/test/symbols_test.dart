// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';
import 'support.dart';

void main() {
  test('each mirrored or rotated pin has a unique inverse', () {
    const point = Vec2(6.25, -13.5);
    for (final mirrored in [true, false]) {
      for (final angle in [0.0, 90.0, 180.0, 270.0]) {
        final transform = SymbolTransform(
          origin: const Vec2(127.5, 328.75),
          rotation: angle,
          mirrored: mirrored,
        );
        expect(transform.toLocal(transform.toWorld(point)), point);
        expect(transform.inverseVector(transform.vector(point)), point);
        for (final side in PortSide.values) {
          expect(transform.localSide(transform.side(side)), side);
        }
      }
    }
  });

  test('IEC catalog has distinct keys and complete drawable ports', () {
    final catalog = SymbolCatalog.definitions;
    expect(catalog, hasLength(372));
    expect(catalog.map((d) => d.kind), unorderedEquals(DeviceKind.values));
    expect(catalog.map((d) => d.kind.key).toSet(), hasLength(catalog.length));
    for (final d in catalog) {
      final key = d.kind.key;
      expect(key, isNotEmpty);
      expect(SymbolCatalog.byKey(key), same(d));
      for (final language in Languages.supported) {
        expect(
          d.function.text.render(language).trim(),
          isNotEmpty,
          reason: key,
        );
        expect(d.labelFor(language).trim(), isNotEmpty, reason: key);
      }
      expect(d.label.trim(), isNotEmpty, reason: key);
      expect(d.category.label.trim(), isNotEmpty, reason: key);
      expect(d.isLogical ? d.defaultLabel : d.prefix, isNotEmpty, reason: key);
      expect(d.ports, isNotEmpty, reason: key);
      expect(
        d.ports.map((p) => p.id).toSet(),
        hasLength(d.ports.length),
        reason: key,
      );
      expect(
        d.ports.map((p) => p.position).toSet(),
        hasLength(d.ports.length),
        reason: key,
      );
      void inside(Vec2 p) {
        expect(
          p.x.abs(),
          lessThanOrEqualTo(d.width / 2 + 1e-8),
          reason: '$key $p',
        );
        expect(
          p.y.abs(),
          lessThanOrEqualTo(d.height / 2 + 1e-8),
          reason: '$key $p',
        );
      }

      final ends = <Vec2>{};
      for (final shape in d.graphics) {
        switch (shape) {
          case SymbolPath(:final points, :final closed):
            points.forEach(inside);
            if (!closed) ends.addAll([points.first, points.last]);
          case SymbolCircle(:final center, :final radius):
            inside(center + Vec2(radius, radius));
            inside(center - Vec2(radius, radius));
          case SymbolText(
            :final position,
            :final text,
            :final size,
            :final centered,
          ):
            final w = text.length * size;
            inside(position - Vec2(centered ? w / 2 : 0, size));
            inside(position + Vec2(centered ? w / 2 : w, size));
        }
      }
      for (final p in d.ports) {
        inside(p.position);
        expect(p.id, isNotEmpty, reason: key);
        expect(p.label, isNotEmpty, reason: key);
        expect(ends, contains(p.position), reason: '$key ${p.id}');
        expect(
          PortSide.values.map(sideDirection),
          contains(p.direction),
          reason: key,
        );
      }
      if (d.isLogical) {
        for (final direction in PortSide.values) {
          final m = ContinuationMarker(
            id: 'm',
            linkId: 'l',
            position: const Vec2(30, 60),
            direction: direction,
            glyph: d.glyph,
          );
          final p = d.ports.single;
          expect(
            m.symbolOrigin + p.position.rotated(m.rotation),
            m.position,
            reason: key,
          );
          expect(
            p.direction!.rotated(m.rotation),
            sideDirection(direction),
            reason: key,
          );
        }
        continue;
      }
      final seed =
          d.isTerminal
              ? createTerminalComponent(
                componentId: 'c',
                deviceId: 'd',
                stripId: 's',
                kind: d.kind,
                position: const Vec2(50, 90),
              )
              : createBuiltinComponent(
                componentId: 'c',
                deviceId: 'd',
                kind: d.kind,
                designation: '-${d.prefix}1',
                position: const Vec2(50, 90),
              );
      final project = EcadProject(
        id: 'p',
        name: 'P',
        components: [seed.component],
        terminalStrips: [
          if (d.isTerminal)
            TerminalStrip(
              id: 's',
              reference: ComponentReference(localDesignation: 'X1'),
            ),
        ],
        pages: [
          Sheet(id: 'page', name: 'Page', number: '1', devices: [seed.device]),
        ],
      );
      requireValidProject(project);
      final resolver = ProjectResolver(project);
      final ports = resolver.ports(seed.device);
      expect(
        ports.map((p) => p.rawLabel),
        d.ports.map((p) => p.label),
        reason: key,
      );
      expect(
        ports.map((p) => p.label),
        d.kind == DeviceKind.plugPair
            ? ['1.1', '1.2']
            : d.ports.map((p) => p.label),
        reason: key,
      );
      expect(
        ports.map((p) => p.node).toSet(),
        hasLength(d.isFeedthrough ? 1 : ports.length),
        reason: key,
      );
      for (final angle in [0.0, 90.0, 180.0, 270.0]) {
        final device = seed.device.copyWith(rotation: angle);
        for (final (i, p) in geometryFor(device).ports.indexed) {
          expect(p.id, d.ports[i].id, reason: key);
          final t = WireRouter.terminal(device, p.id)!;
          expect(t.point, t.point.snapped(10), reason: key);
          expect(
            t.point,
            device.position + d.ports[i].position.rotated(angle),
            reason: key,
          );
          expect(
            t.direction,
            d.ports[i].direction!.rotated(angle),
            reason: key,
          );
        }
      }
    }
  });

  test(
    'single contacts expose their original pair for the one-pole filter',
    () {
      for (final (kind, a, b) in [
        (DeviceKind.pushbuttonNo, '13', '14'),
        (DeviceKind.pushbuttonNc, '11', '12'),
        (DeviceKind.estop, '11', '12'),
        (DeviceKind.contactNc, '21', '22'),
        (DeviceKind.pullNo, '13', '14'),
      ]) {
        final d = definitionFor(kind);
        expect(d.poles, 1);
        expect(d.polePairs.single, (d.ports.first, d.ports.last));
        expect(d.ports.map((p) => p.label), [a, b]);
      }
      expect(definitionFor(DeviceKind.transmitter).poles, isNull);
    },
  );
  test('pole pairs number both sides and distinguish switched neutrals', () {
    for (final d in SymbolCatalog.definitions) {
      final n = d.poles;
      if (n == null) {
        expect(d.overcurrentPoles, 0, reason: d.kind.key);
        expect(d.polePairs, isEmpty);
        continue;
      }
      expect(d.ports, hasLength(n * 2), reason: d.kind.key);
      expect(d.polePairs, hasLength(n), reason: d.kind.key);
      for (final (i, (a, b)) in d.polePairs.indexed) {
        final neutral = i == n - 1 && d.switchedNeutral;
        if (n == 1 &&
            (d.category == SymbolCategory.contacts ||
                d.category == SymbolCategory.switches)) {
          expect(
            (a.label, b.label),
            isIn([
              ('1', '2'),
              ('11', '12'),
              ('13', '14'),
              ('15', '16'),
              ('17', '18'),
              ('21', '22'),
              ('95', '96'),
            ]),
            reason: d.kind.key,
          );
        } else {
          expect(
            (a.label, b.label),
            neutral ? ('N', "N'") : ('${2 * i + 1}', '${2 * i + 2}'),
            reason: d.kind.key,
          );
        }
        expect(a.position.x, b.position.x, reason: d.kind.key);
        expect(a.position.y, lessThan(b.position.y), reason: d.kind.key);
      }
    }
    for (final (kind, function, ports) in [
      (DeviceKind.cb3Tm, SymbolFunction.breaker, 6),
      (DeviceKind.coOn, SymbolFunction.changeover, 3),
      (DeviceKind.trafo3Yyd, SymbolFunction.transformer, 9),
      (DeviceKind.estopTurnNc, SymbolFunction.pushbuttonNc, 2),
    ]) {
      expect(definitionFor(kind).function, function);
      expect(definitionFor(kind).ports, hasLength(ports));
    }
  });

  test(
    'breaker crosses mark the protected poles and leave switched neutral clear',
    () {
      for (final (kind, count, neutral) in [
        (DeviceKind.cb4Tm, 4, false),
        (DeviceKind.rcbo1n, 1, true),
        (DeviceKind.rcbo2, 2, false),
        (DeviceKind.rcbo3n, 3, true),
        (DeviceKind.rcbo4, 4, false),
      ]) {
        final d = definitionFor(kind);
        expect(d.overcurrentPoles, count);
        expect(d.switchedNeutral, neutral);
        if (kind != DeviceKind.cb4Tm) {
          expect(d.function, SymbolFunction.rcbo);
          expect(
            d.graphics.whereType<SymbolText>().map((g) => g.text),
            containsAll(['IΔ', 'I>']),
          );
        }
        final crosses = <double>[
          for (final path in d.graphics.whereType<SymbolPath>())
            if (path.points case [
              Vec2(x: final x, y: -3.25),
              Vec2(x: final end, y: -6.75),
            ] when (end - x - 3.5).abs() < 1e-6)
              (end + x) / 2,
        ];
        expect(
          crosses,
          unorderedEquals(
            d.ports.take(count).map((p) => closeTo(p.position.x, 1e-6)),
          ),
          reason: kind.key,
        );
      }
      final main = createBuiltinComponent(
        componentId: 'main',
        deviceId: 'switch',
        kind: DeviceKind.swdisc4Turn,
        designation: '-Q1',
        position: const Vec2(200, 150),
      );
      final project = EcadProject(
        id: 'p',
        name: 'Test',
        components: [main.component],
        pages: [
          Sheet(id: 's', number: '1', name: 'Test', devices: [main.device]),
        ],
      );
      final saved = EcadProject.fromJson(
        jsonDecode(jsonEncode(project.toJson())),
      );
      final d = definitionFor(saved.pages.single.devices.single.kind!);
      expect(d.function, SymbolFunction.disconnector);
      expect(d.switchedNeutral, isTrue);
      expect(d.poles, 4);
      expect(d.overcurrentPoles, 0);
      expect(
        saved.components.single.electrical!.functions.single.terminalIds,
        hasLength(8),
      );
    },
  );

  test('push, pull and rotary operators have distinct actuators', () {
    bool line(DeviceKind kind, Vec2 a, Vec2 b) => definitionFor(
      kind,
    ).graphics.whereType<SymbolPath>().any(
      (p) => p.points.length == 2 && p.points.first == a && p.points.last == b,
    );
    for (final kind in [
      DeviceKind.pushbuttonNo,
      DeviceKind.pushbuttonNc,
      DeviceKind.pbNoM,
      DeviceKind.pullNo,
      DeviceKind.pullNcM,
    ]) {
      final push = kind != DeviceKind.pullNo && kind != DeviceKind.pullNcM;
      final x = push ? -15.0 : -12.5;
      expect(
        line(kind, Vec2(x, -3.75), Vec2(x, 3.75)),
        isTrue,
        reason: kind.key,
      );
    }
    for (final kind in [
      DeviceKind.swdisc2Turn,
      DeviceKind.swdisc4Turn,
      DeviceKind.swdisc4,
      DeviceKind.isol4Lock,
    ]) {
      final x = definitionFor(kind).ports.first.position.x - 12.5;
      expect(
        line(kind, Vec2(x, -3.75), Vec2(x + 2.5, -3.75)),
        kind == DeviceKind.swdisc2Turn || kind == DeviceKind.swdisc4Turn,
        reason: kind.key,
      );
    }
  });

  test('IEC reference pins keep their labels, order and lead positions', () {
    void pins(DeviceKind kind, List<(String, int, int)> expected) {
      expect(definitionFor(kind).ports.map((p) => (p.label, p.position)), [
        for (final (label, x, y) in expected)
          (label, Vec2(x.toDouble(), y.toDouble())),
      ], reason: kind.key);
    }

    pins(DeviceKind.coil, [('A1', 0, -10), ('A2', 0, 10)]);
    pins(DeviceKind.contactNo, [('13', 0, -10), ('14', 0, 10)]);
    pins(DeviceKind.contactNc, [('21', 0, -10), ('22', 0, 10)]);
    pins(DeviceKind.contactChangeover, [
      ('11', -10, 10),
      ('12', 0, -10),
      ('14', -10, -10),
    ]);
    pins(DeviceKind.threePoleBreaker, [
      ('1', -20, -10),
      ('3', 0, -10),
      ('5', 20, -10),
      ('2', -20, 10),
      ('4', 0, 10),
      ('6', 20, 10),
    ]);
    pins(DeviceKind.fuse, [('1', 0, -10), ('2', 0, 10)]);
    pins(DeviceKind.motor, [
      ('U1', -30, -20),
      ('V1', -10, -20),
      ('W1', 10, -20),
      ('PE', 30, -20),
    ]);
    pins(DeviceKind.transformer, [
      ('1.1', -10, -30),
      ('1.2', 10, -30),
      ('2.1', -10, 20),
      ('2.2', 10, 20),
    ]);
    pins(DeviceKind.terminal, [('1', 0, -10), ('2', 0, 10)]);
    pins(DeviceKind.currentTransformer, [
      ('P1', -10, -20),
      ('P2', -10, 20),
      ('S1', 10, -10),
      ('S2', 10, 10),
    ]);
  });

  test('RCBO switched neutral has no overcurrent cross', () {
    for (final (kind, n) in [
      (DeviceKind.rcbo1n, 1),
      (DeviceKind.rcbo2, 2),
      (DeviceKind.rcbo3n, 3),
      (DeviceKind.rcbo4, 4),
    ]) {
      final d = definitionFor(kind);
      final crosses = d.graphics.whereType<SymbolPath>().where(
        (s) =>
            s.points.length == 2 &&
            (s.points.last - s.points.first).distanceTo(const Vec2(3.5, -3.5)) <
                1e-8,
      );
      expect(crosses, hasLength(n), reason: kind.key);
      expect(d.ports.last.label, n.isOdd ? "N'" : '${n * 2}');
      expect(
        d.graphics.whereType<SymbolText>().map((t) => t.text),
        containsAll(['IΔ', 'I>']),
      );
    }
  });
  test('every physical built-in round-trips and wires its declared ports', () {
    final devices = [
      for (final kind in DeviceKind.values)
        if (!definitionFor(kind).isLogical)
          syntheticDevice(
            id: 'd_${kind.name}',
            kind: kind,
            position: const Vec2(200, 200),
          ),
    ];
    final original = syntheticProject(
      id: 'p',
      name: 'Symbols',
      pages: [Sheet(id: 's', name: 'S', number: '1', devices: devices)],
    );
    final restored = EcadProject.fromJson(
      jsonDecode(jsonEncode(original.toJson())),
    );
    requireValidProject(restored);
    expect(restored.toJson(), original.toJson());
    final resolver = ProjectResolver(restored);
    for (final d in devices) {
      final ports = resolver.ports(d);
      final feedthrough = definitionFor(d.kind!).isFeedthrough;
      if (feedthrough) {
        expect(
          ports.map((p) => p.address).toSet(),
          hasLength(ports.length),
          reason: d.id,
        );
      }
      for (final p in ports) {
        expect(p.node.componentId, d.componentId);
        if (feedthrough) {
          expect(
            resolver.endpointByDesignation('s', p.address),
            p.ref,
            reason: d.id,
          );
        }
        expect(
          p.rawLabel,
          feedthrough ? geometryFor(d).ports.last.id : p.ref.portId,
        );
        expect(p.geometry.point, worldPortPosition(d, p.ref.portId));
      }
    }
  });

  test('block edge normal does not depend on offset from symbol centre', () {
    final device = Device(
      id: 'block',
      componentId: 'c',
      functionId: 'f',
      position: const Vec2(100, 100),
      symbol: PortBlockSpec(
        width: 50,
        height: 300,
        ports: const [
          BlockPort(
            id: 'p',
            terminalId: 't',
            side: PortSide.left,
            fraction: .05,
          ),
        ],
      ),
    );
    final terminal = WireRouter.terminal(device, 'p')!;
    expect(terminal.direction, const Vec2(-1, 0));
    expect(terminal.point, const Vec2(75, -35));
    final rotated = WireRouter.terminal(device.copyWith(rotation: 90), 'p')!;
    expect(rotated.direction, const Vec2(0, -1));
    final route = WireRouter.route(
      terminal,
      const WireTerminal(Vec2(300, 100)),
    );
    expect(route[1].x, lessThan(route.first.x));
    for (var i = 1; i < route.length; i++) {
      expect(terminal.body!.crosses(route[i - 1], route[i]), isFalse);
    }
  });

  test('catalog seed creates new physical identity and stable bindings', () {
    final seed = createBuiltinComponent(
      componentId: 'c',
      deviceId: 'd',
      kind: DeviceKind.coil,
      designation: '-K1',
      position: Vec2.zero,
    );
    final p = EcadProject(
      id: 'p',
      name: 'P',
      components: [seed.component],
      pages: [
        Sheet(id: 's', name: 'S', number: '1', devices: [seed.device]),
      ],
    );
    requireValidProject(p);
    expect(buildBom(p).articles.single.installed.knownBaseUnits, 1);
    expect(
      SymbolCatalog.nextDesignation([seed.component], DeviceKind.coil),
      '-K2',
    );
    expect(
      SymbolCatalog.nextDesignation([
        seed.component.copyWith(designation: '-k001'),
      ], DeviceKind.coil),
      '-K2',
    );
    expect(
      () => createBuiltinComponent(
        componentId: 'c',
        deviceId: 'd',
        kind: DeviceKind.earth,
        designation: 'PE',
        position: Vec2.zero,
      ),
      throwsA(isA<EcadException>()),
    );
  });
}

// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/mcp.dart' show McpSession;
import 'package:test/test.dart';

import 'cabinet_route_fixture.dart';
import 'support.dart';

Matcher _fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  test(
    'one physical wire supplies mounting views, T03, diagnostics and assistant reads',
    () {
      final p = routedPanel();
      final engine = ProjectEngine(p);
      final routing = CabinetRouting(p);
      final route = routing.routes['link']!;
      final leg = route.legs.single;
      expect(leg.ductIds, {'feed'});
      expect(
        leg.points,
        anyOf([
          [
            const Vec2(60, 105),
            const Vec2(60, 40),
            const Vec2(220, 40),
            const Vec2(220, 105),
          ],
          [
            const Vec2(220, 105),
            const Vec2(220, 40),
            const Vec2(60, 40),
            const Vec2(60, 105),
          ],
        ]),
      );
      expect(route.lengthMm, 290);
      expect(routing.fills['feed']!.percent, 62.5);
      expect(routing.fills['feed']!.count, 1);
      expect(
        buildWiringTable(p, BomReportKind.wiring).rows.single.cells.last,
        '290.0',
      );
      final warning = validateProject(
        p,
      ).singleWhere((d) => d.code == 'duct_full');
      expect(warning.sheetId, 'front');
      expect(warning.mechanicalId, 'feed');
      expect(warning.text.render('cs'), contains('Kanál je plný'));
      expect(warning.text.render('en'), contains('Duct is full'));
      final tools = ProjectReadTools(p);
      for (final (name, key, value) in [
        ('list_cabinet_routes', 'lengthMm', 290),
        ('list_ducts', 'percent', 62.5),
        ('list_cabinet_issues', 'code', 'duct_full'),
      ]) {
        final items = tools.call(name, {'layoutId': 'panel'})['items'] as List;
        expect((items.single as Map)[key], value);
      }
      final original = p.mountingLayouts.single;
      final next = original.copyWith(
        wiring: const CabinetWiring(reserveMm: 38),
      );
      engine.execute([
        UpdateMountingLayout(next),
      ], expectedRevision: p.revision);
      expect(p.sameContent(engine.project), isFalse);
      expect(
        buildWiringTable(
          engine.project,
          BomReportKind.wiring,
        ).rows.single.cells.last,
        '328.0',
      );
      final stored = EcadProject.fromJson(
        jsonDecode(jsonEncode(engine.project)),
      );
      expect(stored.sameContent(engine.project), isTrue);
      expect(
        CabinetRouting(stored).routes['link']!.toJson(),
        CabinetRouting(engine.project).routes['link']!.toJson(),
      );
      engine.undo();
      expect(engine.project.sameContent(p), isTrue);
    },
  );

  test(
    'a narrow wall forces a detour or a warning at a connection, never a disconnection',
    () {
      final p = routedPanel(withDuct: false);
      EcadProject withWall(double height) => p.copyWith(
        mountingLayouts: [
          p.mountingLayouts.single.copyWith(
            keepoutsMm: [RectUnits(x: 127, y: 0, width: .1, height: height)],
          ),
        ],
      );
      final free =
          CabinetRouting(withWall(155)).routes.values.single.legs.single;
      expect(free.points.any((p) => p.y > 155), isTrue);
      for (var i = 1; i < free.points.length; i++) {
        final a = free.points[i - 1], b = free.points[i];
        expect(a.x == b.x || a.y == b.y, isTrue);
        expect(const RouteBox(127, 0, 127.1, 155).crosses(a, b), isFalse);
      }
      final blocked = withWall(240);
      requireValidProject(blocked);
      final r = CabinetRouting(blocked);
      expect(r.routes, isEmpty);
      final warning = r.diagnostics.single;
      expect(warning.code, 'cabinet_route_failed');
      expect(warning.sheetId, 's');
      expect(warning.position, isNotNull);
      expect(warning.deviceId, isNotNull);
      expect(warning.wireId, 'link');
      expect(WiringReports(blocked).connections.single.id, 'link');
      expect(
        buildWiringTable(blocked, BomReportKind.wiring).rows.single.cells.last,
        contains('estimate'),
      );
      expect(blocked.pages.last.wires.single, same(p.pages.last.wires.single));
    },
  );

  test('a blocked or absent end identifies that exact terminal', () {
    final p = routedPanel(withDuct: false);
    final l = p.mountingLayouts.single;
    for (final second in [false, true]) {
      final item = second ? l.placements.last : l.placements.first;
      for (final layout in [
        l.copyWith(placements: l.placements.where((v) => v != item).toList()),
        l.copyWith(
          placements: [
            for (final v in l.placements)
              if (v == item)
                v.copyWith(centerMm: Vec2(v.centerMm.x, 15))
              else
                v,
          ],
        ),
      ]) {
        final next = p.copyWith(mountingLayouts: [layout]);
        final issue = CabinetRouting(next).diagnostics.single;
        expect(issue.componentId, item.componentId);
        expect(issue.position, isNotNull);
        expect(issue.portLabel, isNotEmpty);
      }
    }
  });

  test('duct stock and geometry are checked before a mounting edit', () {
    final p = routedPanel();
    final engine = ProjectEngine(p);
    for (final (code, changes) in <(String, Map<String, Object>)>[
      ('invalid_duct_material', {'materialComponentId': 'box'}),
      ('invalid_duct', {'limitPercent': 101}),
      ('duct_outside_surface', {'lengthMm': 500}),
      ('duct_collision', {'startMm': const Vec2(30, 120).toJson()}),
    ]) {
      final d = CableDuct.fromJson({...feedDuct.toJson(), ...changes});
      expect(
        () => engine.execute([
          UpdateMountingLayout(p.mountingLayouts.single.copyWith(ducts: [d])),
        ], expectedRevision: p.revision),
        _fails(code),
      );
      expect(engine.project, same(p));
    }
    final resized = p.copyWith(
      articles: [
        for (final a in p.articles)
          if (a.id == 'profile') a.copyWith(ductAreaMm2: 8) else a,
      ],
    );
    expect(resized.sameContent(p), isFalse);
    expect(CabinetRouting(resized).fills['feed']!.percent, 31.25);
  });

  test(
    'a locked wiring report protects reserve even when ink on the panel is unchanged',
    () {
      final p = routedPanel(locked: true);
      final cmd = UpdateMountingLayout(
        p.mountingLayouts.single.copyWith(
          wiring: const CabinetWiring(reserveMm: 10),
        ),
      );
      final free = ProjectEngine(p)
        ..execute([cmd], expectedRevision: p.revision);
      expect(CabinetRouting(free.project).routes['link']!.lengthMm, 300);
      final report = Sheet(
        id: 'table',
        name: 'Wiring',
        number: '3',
        type: SheetType.billOfMaterials,
        report: const BomTableSpec(kind: BomReportKind.wiring),
        locked: true,
      );
      final locked = ProjectEngine(p.copyWith(pages: [...p.pages, report]));
      expect(
        () => locked.execute([cmd], expectedRevision: p.revision),
        _fails('locked_sheet'),
      );
    },
  );

  test(
    'a saved wiring template shows route length or the labelled estimate',
    () {
      final p = routedPanel();
      final sheet = Sheet(
        id: 'list',
        name: 'Wiring',
        number: '3',
        type: SheetType.billOfMaterials,
        report: BomTableSpec(
          kind: BomReportKind.wiring,
          template: ReportTemplate(
            columns: const [
              ReportColumn(ReportField.wireLength),
              ReportColumn(ReportField.from),
            ],
          ),
        ),
      );
      final layout = p.mountingLayouts.single;
      for (final mounted in [true, false]) {
        final project = p.copyWith(
          pages: [...p.pages, sheet],
          mountingLayouts: [mounted ? layout : layout.copyWith(placements: [])],
        );
        final report = buildReport(project, sheet);
        final cells = report.rows.single.cells;
        expect(cells.first, mounted ? '290.0' : contains('estimate'));
        expect(
          buildReport(project, sheet, forCsv: true).rows.single.cells,
          cells,
        );
        final result = ProjectReadTools(
          project,
        ).call('list_report_rows', {'sheetId': sheet.id});
        expect(result['fields'], ['wireLength', 'from']);
        expect(((result['items'] as List).single as Map)['cells'], cells);
      }
    },
  );

  for (final (y, gap, length) in [
    (115.0, 0.0, 296.0),
    (117.0, 0.0, 300.0),
    (200.0, 0.0, 466.0),
    (200.0, 1e-10, 466.0),
    (200.0, 1.0, 130.0),
  ]) {
    test('ducts take priority when connected at y=$y mm, gap=$gap mm', () {
      final source = routedPanel();
      final p = source.copyWith(
        components: [
          for (final c in source.components)
            if (c.id == 'stock')
              c.copyWith(quantity: Quantity.millimetres(480))
            else
              c,
        ],
      );
      final l = p.mountingLayouts.single;
      final next = l.copyWith(
        ducts: [
          for (final x in [120.0, 160.0])
            CableDuct(
              id: 'riser-$x',
              name: 'K$x',
              materialComponentId: 'stock',
              startMm: Vec2(x, 40 + gap),
              lengthMm: 180,
              axis: RailAxis.vertical,
            ),
          const CableDuct(
            id: 'across',
            name: 'K3',
            materialComponentId: 'stock',
            startMm: Vec2(80, 32),
            lengthMm: 120,
          ),
        ],
        placements: [
          l.placements.first.copyWith(centerMm: Vec2(60, y), rotation: 90),
          l.placements.last.copyWith(centerMm: Vec2(220, y), rotation: 270),
        ],
      );
      final engine = ProjectEngine(p)
        ..execute([UpdateMountingLayout(next)], expectedRevision: p.revision);
      final routing = CabinetRouting(engine.project);
      final route = routing.routes.values.single;
      expect(route.lengthMm, length);
      final leg = route.legs.single;
      if (gap == 1) {
        expect(leg.points, hasLength(2));
        expect(leg.ductIds, {'riser-120.0', 'riser-160.0'});
        expect(routing.fills['across']!.count, 0);
      } else {
        expect(
          leg.points,
          containsAll([const Vec2(120, 32), const Vec2(160, 32)]),
        );
        expect(leg.ductIds, unorderedEquals(next.ducts.map((d) => d.id)));
        expect(routing.fills.values.map((f) => f.percent), everyElement(62.5));
      }
      expect(
        buildWiringTable(
          engine.project,
          BomReportKind.wiring,
        ).rows.single.cells.last,
        length.toStringAsFixed(1),
      );
    });
  }

  for (final (x, dx) in [(80.0, 0.0), (80.0, 1.0), (30.0, 0.0)]) {
    test(
      'crossing the interior counts once and touching the end does not ($x, $dx)',
      () {
        final p = routedPanel();
        final l = p.mountingLayouts.single;
        final next = l.copyWith(
          ducts: [
            CableDuct.fromJson({
              ...feedDuct.toJson(),
              'startMm': const Vec2(30, 120).toJson(),
            }),
          ],
          placements: [
            l.placements.first.copyWith(centerMm: Vec2(x, 70), rotation: 180),
            l.placements.last.copyWith(centerMm: Vec2(x + dx, 170)),
          ],
        );
        final project = p.copyWith(mountingLayouts: [next]);
        final routing = CabinetRouting(project);
        final leg = routing.routes.values.single.legs.single;
        final fill = routing.fills.values.single;
        final inside = x > 30;
        expect(leg.ductIds, inside ? {'feed'} : <String>{});
        expect(fill.count, inside ? 1 : 0);
        expect(fill.percent, inside ? 62.5 : 0);
        expect(
          routing.diagnostics.map((e) => e.code),
          inside ? ['duct_full'] : isEmpty,
        );
      },
    );
  }

  for (final entry in [CableEntry.top, CableEntry.bottom]) {
    test(
      'the explicit $entry inlet stays on the marked edge through rotations',
      () {
        final p = routedPanel();
        final l = p.mountingLayouts.single;
        for (final angle in [0.0, 90.0, 180.0, 270.0]) {
          final device = l.placements.first.copyWith(
            rotation: angle,
            requirements: MountingRequirements(entry: entry),
          );
          final project = p.copyWith(
            mountingLayouts: [
              l.copyWith(placements: [device, l.placements.last]),
            ],
          );
          final route = CabinetRouting(project).routes.values.single;
          final points = route.legs.single.points;
          final at = points.first.x == 60 ? points : points.reversed.toList();
          final height = angle % 180 == 0 ? 30.0 : 20.0;
          final sign = entry == CableEntry.top ? -1 : 1;
          expect(
            at.first,
            Vec2(60, 120 + sign * height / 2),
            reason: 'rotation $angle',
          );
          expect(at[1].x, at.first.x);
          expect((at[1].y - at.first.y) * sign, greaterThan(0));
          if (entry == CableEntry.top) expect(route.lengthMm, 305 - height / 2);
        }
      },
    );
  }

  test('perpendicular ducts meet through the wall and turn at the axes', () {
    final p = routedPanel();
    final l = p.mountingLayouts.single;
    final next = p.copyWith(
      mountingLayouts: [
        l.copyWith(
          ducts: [
            feedDuct,
            const CableDuct(
              id: 'riser',
              name: 'K2',
              materialComponentId: 'stock',
              axis: RailAxis.vertical,
              startMm: Vec2(180, 48),
              lengthMm: 142,
            ),
          ],
          placements: [
            l.placements.first,
            l.placements.last.copyWith(rotation: 270),
          ],
        ),
      ],
    );
    final routing = CabinetRouting(next);
    expect(routing.routes.values.single.legs.single.ductIds, {'feed', 'riser'});
    expect(routing.fills.values.map((f) => f.count), [1, 1]);
  });

  test('a local jumper has length and endpoints without occupying a duct', () {
    final p = routedPanel();
    final d = syntheticDevice(
      id: 'coil',
      kind: DeviceKind.coil,
      position: const Vec2(100, 100),
    );
    final next = p.copyWith(
      pages: [
        p.pages.first,
        p.pages.last.copyWith(
          devices: [d],
          wires: [
            Wire(
              id: 'jump',
              from: const TerminalRef(deviceId: 'coil', portId: 'a1'),
              to: const TerminalRef(deviceId: 'coil', portId: 'a2'),
            ),
          ],
        ),
      ],
      components: [
        ...p.components,
        syntheticComponent(d).copyWith(
          mountingSizeOverrideMm: const DimensionsMm(width: 20, height: 30),
        ),
      ],
      mountingLayouts: [
        p.mountingLayouts.single.copyWith(
          placements: [
            const MountingPlacement(
              id: 'mount',
              componentId: 'component_coil',
              centerMm: Vec2(80, 100),
            ),
          ],
        ),
      ],
    );
    final r = CabinetRouting(next);
    expect(r.routes['jump']!.lengthMm, greaterThan(0));
    expect(r.routes['jump']!.legs.single.ductIds, isEmpty);
    expect(r.fills.values.single.usedMm2, 0);
  });

  test('separate door and plate legs use the selected hinge and one loop', () {
    final p = routedPanel(withDuct: false);
    final l = p.mountingLayouts.single;
    for (final side in [DoorHinge.left, DoorHinge.right]) {
      final panel = l.copyWith(
        placements: [l.placements.first],
        wiring: const CabinetWiring(reserveMm: 10),
      );
      final door = l.copyWith(
        id: 'door',
        name: 'Door',
        surfaceComponentId: null,
        placements: [l.placements.last],
        wiring: CabinetWiring(hinge: side, reserveMm: 15, loopMm: 250),
      );
      final routing = CabinetRouting(
        p.copyWith(mountingLayouts: [panel, door]),
      );
      final route = routing.routes.values.single;
      final hinge = Vec2(side == DoorHinge.left ? 0 : 280, 120);
      expect(route.legs.first.points.last, hinge);
      expect(route.legs.last.points.first, hinge);
      expect(
        route.lengthMm,
        route.legs.first.lengthMm + route.legs.last.lengthMm + 265,
      );
      expect(routing.forLayout('door').single, same(route));
    }
  });

  test(
    'cross-section and cable diameter affect a locked sheet only when printed',
    () {
      final p = routedPanel(locked: true);
      final engine = ProjectEngine(p);
      final wire = p.pages.last.wires.single;
      expect(
        () => engine.execute([
          UpdateWire('s', wire.copyWith(crossSectionMm2: 2)),
        ]),
        _fails('locked_sheet'),
      );
      expect(engine.project, same(p));
      engine.execute([UpdateWire('s', wire.copyWith(colorCode: 'RD'))]);
      expect(engine.project.revision, 1);
      expect(
        () => engine.execute([
          UpdateMountingLayout(p.mountingLayouts.single.copyWith(ducts: [])),
        ]),
        _fails('locked_sheet'),
      );
    },
  );

  test('a nominal 50 percent stays at the limit in both sheet orders', () {
    final p = routedPanel();
    final sizes = [
      ...List.filled(6, 6.0),
      ...List.filled(7, 1.5),
      ...List.filled(10, .35),
    ];
    final sheets = <Sheet>[];
    final placements = <MountingPlacement>[];
    final components = <Component>[p.componentById('stock')!];
    for (final (i, section) in sizes.indexed) {
      final a = block('A$i', const Vec2(120, 180), PortSide.right);
      final b = block('B$i', const Vec2(330, 180), PortSide.left);
      for (final d in [a, b]) {
        components.add(
          syntheticComponent(d).copyWith(
            mountingSizeOverrideMm: const DimensionsMm(width: 16, height: 25),
          ),
        );
        placements.add(
          MountingPlacement(
            id: 'mount-${d.id}',
            componentId: d.componentId,
            centerMm: Vec2(20.0 + 21 * i + (d == b ? 8 : 0), d == a ? 60 : 180),
            rotation: d == a ? 180 : 0,
          ),
        );
      }
      sheets.add(
        Sheet(
          id: 'sheet$i',
          number: '${i + 1}',
          name: 'Wire $i',
          devices: [a, b],
          wires: [
            Wire(
              id: 'wire$i',
              from: TerminalRef(deviceId: a.id, portId: 'port'),
              to: TerminalRef(deviceId: b.id, portId: 'port'),
              crossSectionMm2: section,
            ),
          ],
        ),
      );
    }
    final layout = MountingLayout(
      id: 'panel',
      name: 'Panel',
      widthMm: 520,
      heightMm: 240,
      placements: placements,
      ducts: const [
        CableDuct(
          id: 'duct',
          name: 'K0',
          materialComponentId: 'stock',
          startMm: Vec2(0, 120),
          lengthMm: 520,
        ),
      ],
    );
    for (final reverse in [false, true]) {
      for (final capacity in [100.0, 99.99999]) {
        final project = p.copyWith(
          articles: [p.articleById('profile')!.copyWith(ductAreaMm2: capacity)],
          components: components,
          mountingLayouts: [layout],
          pages: [
            p.pages.first.copyWith(number: 'M1'),
            for (final (i, s) in sheets.indexed)
              if (reverse) s.copyWith(number: '${sheets.length - i}') else s,
          ],
        );
        final routing = CabinetRouting(project);
        final fill = routing.fills.values.single;
        expect(fill.count, sizes.length);
        expect(fill.usedMm2, 50.0);
        expect(fill.full, capacity < 100);
        expect(routing.diagnostics.isNotEmpty, fill.full);
        expect(fill.label('cs'), fill.full ? 'K0 · 50,0 % !' : 'K0 · 50,0 %');
      }
    }
  });

  test('the fill threshold is strict and missing sizes remain explicit', () {
    expect(CabinetRouting(routedPanel(area: 2)).diagnostics, isEmpty);
    final unknown = CabinetRouting(routedPanel(area: null));
    expect(unknown.fills.values.single.unknown, 1);
    expect(unknown.diagnostics.single.code, 'duct_fill_unknown');
  });

  test(
    'multiple cores count separately until their shared jacket diameter is known',
    () {
      final p = routedPanel();
      final sheet = p.pages.last;
      final next = p.copyWith(
        pages: [
          p.pages.first,
          sheet.copyWith(
            wires: [
              sheet.wires.single,
              sheet.wires.single.copyWith(id: 'parallel'),
            ],
          ),
        ],
      );
      final index = CableAssignments(next);
      final c = next.components.singleWhere((c) => c.id == 'run');
      final cores = c.cable!.editableRows();
      cores[0] = cores[0].assign(index.connection('link'));
      cores[1] = cores[1].assign(index.connection('parallel'));
      final edit = index.preview('run', cores, shield: null);
      final bound =
          (ProjectEngine(next)..execute(edit.commandsFor(next))).project;
      final fill = CabinetRouting(bound).fills.values.single;
      expect(fill.count, 2);
      expect(fill.usedMm2, 5);
      final jacket = bound.copyWith(
        articles: [
          for (final a in bound.articles)
            if (a.id == 'flex') a.copyWith(cableDiameterMm: 4) else a,
        ],
      );
      final r = CabinetRouting(jacket);
      expect(
        r.routes.values.map((route) => route.owner!.core.id),
        unorderedEquals(cores.take(2).map((c) => c.id)),
      );
      expect(r.fills.values.single.count, 1);
      expect(r.fills.values.single.usedMm2, closeTo(4 * math.pi, 1e-8));
    },
  );

  test(
    'MCP edits require review on a mounting sheet and undo as a single transaction',
    () async {
      final p = routedPanel(withDuct: false);
      final engine = ProjectEngine(p);
      final session = McpSession(
        current: () => engine.project,
        busy: () => false,
        changed: () {},
      );
      addTearDown(session.close);
      final status = await session.call('editor_status', {});
      final reply = await session.call('propose_actions', {
        'documentId': p.id,
        'sessionId': status['sessionId'],
        'requestId': 'duct',
        'issuedAt': status['now'],
        'baseRevision': p.revision,
        'sheetId': 'front',
        'selectedDeviceIds': <String>[],
        'actions': [
          {
            'op': 'set_duct',
            'name': 'K1',
            'materialComponentId': 'stock',
            'xMm': 30,
            'yMm': 40,
            'lengthMm': 220,
            'axis': 'horizontal',
          },
        ],
      });
      expect(reply['status'], 'pending', reason: reply.toString());
      expect(engine.project, same(p));
      final proposal = session.pending!;
      expect(proposal.affected.single.type, 'duct');
      expect(CabinetRouting(proposal.after).fills.values.single.full, isTrue);
      expect(
        session.approve(proposal, () {
          engine.execute(
            proposal.plan.commands,
            expectedRevision: proposal.before.revision,
          );
          return true;
        }),
        isTrue,
      );
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(p), isTrue);
    },
  );
}

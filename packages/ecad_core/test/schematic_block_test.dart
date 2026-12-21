// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

Sheet _sheet(List<Device> devices) =>
    Sheet(id: 'sheet', number: '1', name: 'Circuit', devices: devices);

EcadProject _project(Sheet sheet) =>
    syntheticProject(id: 'project', name: 'Circuit', pages: [sheet]);

SchematicSelection _capture(EcadProject project) {
  final sheet = project.pages.single;
  return SchematicSelection.capture(project, sheet, {
    for (final item in sheet.devices) item.id,
    for (final item in sheet.corners) item.id,
    for (final item in sheet.continuations) item.id,
  });
}

void _place(ProjectEngine engine, SchematicSelection block, Vec2 delta) {
  final target = engine.project.pages.single;
  final copy = block.prepareBlock(engine.project, target, sameDocument: false);
  final incoming = copy.preview.pages.single;
  final check = SchematicConnections(target, incoming);
  final commands = [
    ...copy.dependencies,
    ...insertSchematicObjects(incoming, delta, copy: true),
  ];
  expect(check.allowsOffset(delta), isTrue);
  engine.execute(commands);
}

void main() {
  test(
    'a tee facing the next copy stays open and each block keeps both wires',
    () {
      final source = _project(
        _sheet([
          block('Q1', const Vec2(200, 240), PortSide.right),
          block('M1', const Vec2(300, 410), PortSide.top),
        ]).copyWith(
          corners: const [
            ConnectionCorner(
              id: 'tee',
              kind: JunctionKind.tee,
              position: Vec2(300, 240),
            ),
          ],
          continuations: const [
            ContinuationMarker(
              id: 'input',
              linkId: 'power',
              position: Vec2(100, 240),
            ),
          ],
          wires: [
            Wire(
              id: 'drop',
              from: const CornerRef(cornerId: 'tee', portId: 'branch'),
              to: const TerminalRef(deviceId: 'M1', portId: 'port'),
            ),
          ],
        ),
      ).copyWith(
        continuationLinks: const [ContinuationLink(id: 'power', label: 'L')],
      );
      final selection = _capture(source);
      final engine = ProjectEngine(_project(_sheet([])));
      _place(engine, selection, Vec2.zero);
      final first = engine.project;
      _place(engine, selection, const Vec2(500, 0));
      final placed = engine.project;
      final page = placed.pages.single;
      expect(
        placed.components.map((c) => c.designation),
        unorderedEquals(['-Q1', '-M1', '-Q2', '-M2']),
      );
      expect(placed.continuationLinks.map((l) => l.key).toSet(), hasLength(2));
      expect(page.continuations.map((m) => m.linkId).toSet(), hasLength(2));
      expect(page.continuations.every((m) => m.manualOnly), isTrue);
      expect(
        page.corners.every((c) => c.manualPorts.ids.single == 'outlet'),
        isTrue,
      );
      expect(AutoConnect.automaticWires(page), hasLength(2));
      expect(page.wires, hasLength(2));
      for (final (i, corner) in page.corners.indexed) {
        final left = CornerRef(cornerId: corner.id, portId: 'inlet');
        final branch = CornerRef(cornerId: corner.id, portId: 'branch');
        expect(
          AutoConnect.automaticWires(page).any(
            (w) => w.joins(
              left,
              TerminalRef(deviceId: page.devices[2 * i].id, portId: 'port'),
            ),
          ),
          isTrue,
        );
        expect(
          page.wires[i].joins(
            branch,
            TerminalRef(deviceId: page.devices[2 * i + 1].id, portId: 'port'),
          ),
          isTrue,
        );
      }
      expect(selection.sheet.corners.single.manualPorts.ids, isEmpty);
      expect(selection.sheet.continuations.single.manualOnly, isFalse);
      engine.undo();
      expect(engine.project.sameContent(first), isTrue);
      engine.redo();
      expect(engine.project.sameContent(placed), isTrue);
      final loaded = EcadProject.fromJson(placed.toJson());
      expect(loaded.sameContent(placed), isTrue);
      expect(AutoConnect.wires(loaded.pages.single), hasLength(4));
    },
  );

  test(
    'free pins stay available for explicit wiring beside an automatic pair',
    () {
      final source = _project(
        _sheet([
          block('Q1', const Vec2(100, 200), PortSide.right),
          block('K1', const Vec2(250, 200), PortSide.left),
          block('M1', const Vec2(400, 200), PortSide.right),
        ]),
      );
      final engine = ProjectEngine(
        _project(_sheet([block('Q2', const Vec2(600, 200), PortSide.left)])),
      );
      _place(engine, _capture(source), Vec2.zero);
      final page = engine.project.pages.single;
      expect(AutoConnect.wires(page).single.isAutomatic, isTrue);
      final pin = TerminalRef(deviceId: page.devices.last.id, portId: 'port');
      expect(AutoConnect.manualPorts(page).single, pin);
      engine.execute([
        AddWire(
          page.id,
          Wire(
            id: 'explicit',
            from: pin,
            to: const TerminalRef(deviceId: 'Q2', portId: 'port'),
          ),
        ),
      ]);
      expect(AutoConnect.wires(engine.project.pages.single), hasLength(2));
    },
  );

  for (final obstacleInTarget in [true, false]) {
    test(
      'obstructing an automatic wire refuses the entire transaction, obstacle in target $obstacleInTarget',
      () {
        final pair = _project(
          _sheet([
            block('Q1', const Vec2(100, 200), PortSide.right),
            block('K1', const Vec2(500, 200), PortSide.left),
          ]),
        );
        final obstacle = _project(
          _sheet([block('M1', const Vec2(300, 200), PortSide.top)]),
        );
        final engine = ProjectEngine(obstacleInTarget ? obstacle : pair);
        final selection = _capture(obstacleInTarget ? pair : obstacle);
        final before = engine.project;
        final target = before.pages.single;
        final copy = selection.prepareBlock(
          before,
          target,
          sameDocument: false,
        );
        final incoming = copy.preview.pages.single;
        final check = SchematicConnections(target, incoming);
        final commands = [
          ...copy.dependencies,
          ...insertSchematicObjects(incoming, Vec2.zero, copy: true),
        ];
        expect(check.allowsOffset(Vec2.zero), isFalse);
        expect(
          () => engine.execute(commands),
          throwsA(
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              'paste_wiring_conflict',
            ),
          ),
        );
        expect(engine.project, same(before));
        expect(engine.canUndo, isFalse);
        _place(engine, selection, const Vec2(0, 200));
      },
    );
  }

  test(
    'capture requires real members and carries only their material and electrical model',
    () {
      final project = DemoProject.create();
      final sheet = project.pages.first;
      for (final ids in [
        <String>{},
        {'dev_coil', 'missing'},
      ]) {
        expect(
          () => SchematicSelection.capture(project, sheet, ids),
          throwsA(isA<EcadException>()),
        );
      }
      final selection = SchematicSelection.capture(project, sheet, {
        'dev_coil',
      });
      final engine = ProjectEngine(_project(_sheet([])));
      _place(engine, selection, Vec2.zero);
      final inserted = engine.project;
      final device = inserted.pages.single.devices.single;
      final part = inserted.components.single;
      expect(part.articleId, inserted.articles.single.id);
      expect(part.articleId, isNot('article_relay'));
      expect(part.id, isNot('component_relay'));
      expect(device.componentId, part.id);
      expect(device.functionId, isNot(sheet.devices.single.functionId));
      expect(
        part.electrical!.functions.map((f) => f.id),
        contains(device.functionId),
      );
      expect(AutoConnect.wires(inserted.pages.single), isEmpty);
    },
  );
}

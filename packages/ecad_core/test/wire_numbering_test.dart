// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'junction_scene.dart' as junction;
import 'support.dart';

Matcher _fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

ConnectionCorner _bend(String id, double x, double y) => ConnectionCorner(
  id: id,
  position: Vec2(x, y),
  manualPorts: ManualPorts(['a', 'b']),
);

CornerRef _arm(String id, String port) => CornerRef(cornerId: id, portId: port);

List<WireNumberAssignment> _rows(EcadProject project) =>
    WireNumbering(project).preview().rowsFor(project);

void main() {
  test(
    'fixed and reserved labels on later sheets come before automatic allocation',
    () {
      final demo = DemoProject.create();
      final frame = FrameTemplates.builtin;
      final project = demo.copyWith(
        pages: [
          demo.pages.first,
          demo.pages[1].copyWith(locked: true),
          ...demo.pages.skip(2),
        ],
        frameTemplates: [
          frame.copyWith(
            zones: frame.zones.copyWith(numbering: FrameNumbering.project),
          ),
        ],
      );
      final snapshot = jsonEncode(project);
      final numbering = WireNumbering(project);
      final plan = numbering.preview(
        prefix: 'W',
        start: 10,
        step: 10,
        digits: 3,
        reserved: ['W020'],
        fixed: [(wireId: 'wire_contact', number: 'W010')],
      );
      final rows = plan.rowsFor(project);
      expect(rows.map((r) => (r.target.firstWireId, r.number, r.fixed)), [
        ('wire_coil', 'W030', false),
        ('wire_contact', 'W010', true),
      ]);
      expect(
        rows.last.target.address!.column,
        rows.first.target.address!.column + frame.zones.columns,
      );
      expect(
        rows.map((r) => [r.target.path.from, r.target.path.to]),
        everyElement(contains(isA<ContinuationRef>())),
      );
      expect(rows.clear, throwsUnsupportedError);
      expect(numbering.targets.clear, throwsUnsupportedError);
      expect(
        numbering
            .preview(reserved: ['01', 'A', 'a'])
            .rowsFor(project)
            .map((r) => r.number),
        ['1', '2'],
      );
      expect(jsonEncode(project), snapshot);
    },
  );

  test(
    'a manual bend has one number from either section, even after reversal',
    () {
      final base = junction.scene(crossing: false);
      final page = base.pages.single.copyWith(
        corners: [_bend('bend', 210, 190)],
        wires: [
          Wire(id: 'one', from: junction.left, to: _arm('bend', 'a')),
          Wire(id: 'two', from: _arm('bend', 'b'), to: junction.right),
        ],
      );
      final project = base.copyWith(pages: [page]);
      final reversed = base.copyWith(
        pages: [
          page.copyWith(
            wires: [
              for (final w in page.wires.reversed)
                w.copyWith(
                  from: w.to,
                  to: w.from,
                  waypoints: const [Vec2(240, 185)],
                ),
            ],
          ),
        ],
      );
      final automatic = _rows(project).single;
      for (final current in [project, reversed]) {
        final numbering = WireNumbering(current);
        for (final id in ['one', 'two']) {
          final row =
              numbering
                  .preview(fixed: [(wireId: id, number: 'W-7')])
                  .rowsFor(current)
                  .single;
          expect(row.target.path.steps, hasLength(2));
          expect(row.target.position, automatic.target.position);
          expect(row.target.firstWireId, automatic.target.firstWireId);
          expect(row.number, 'W-7');
          expect(row.fixed, isTrue);
        }
        expect(
          () => numbering.preview(
            fixed: [(wireId: 'one', number: '7'), (wireId: 'two', number: '8')],
          ),
          _fails('duplicate_wire_target'),
        );
      }
    },
  );

  test('a branch ends each run and removing it gives a fresh plan', () {
    final original = junction.scene(crossing: false);
    final engine = ProjectEngine(original);
    final uncut = WireNumbering(original).preview();
    engine.execute(
      JunctionPlacement(original, 'diagram', junction.tee).choices(),
    );
    final cut = WireNumbering(engine.project).preview();
    expect(() => uncut.rowsFor(engine.project), _fails('stale_preview'));
    expect(cut.rowsFor(engine.project).map((row) => row.number), [
      '1',
      '2',
      '3',
    ]);
    engine.undo();
    expect(() => cut.rowsFor(engine.project), _fails('stale_preview'));
    expect(_rows(engine.project).single.target.firstWireId, 'rail');
    engine.redo();
    expect(_rows(engine.project), hasLength(3));
  });

  test(
    'a through terminal splits automatic and explicit wires even on one net',
    () {
      final base = terminalProject(const {
        'a': Vec2(200, 100),
        'b': Vec2(200, 400),
      });
      const a = TerminalRef(deviceId: 'a', portId: 'bottom');
      const b = TerminalRef(deviceId: 'b', portId: 'top');
      final clamp = createTerminalComponent(
        componentId: 'clamp',
        deviceId: 'x',
        stripId: 'strip',
        number: '3',
        position: const Vec2(200, 250),
      );
      for (final manual in [true, false]) {
        final engine = ProjectEngine(base);
        if (manual) engine.execute([Connect('sheet', from: a, to: b)]);
        final original = engine.project;
        final id = _rows(original).single.target.firstWireId;
        final plan = WireNumbering(
          original,
        ).preview(fixed: [(wireId: id, number: '17')]);
        expect(plan.rowsFor(original).single.number, '17');
        engine.execute([
          AddComponent(clamp.component),
          InsertIntoWire('sheet', from: a, to: b, device: clamp.device),
        ]);
        expect(() => plan.rowsFor(engine.project), _fails('stale_preview'));
        expect(_rows(engine.project).map((r) => (r.number, r.fixed)), [
          ('1', false),
          ('2', false),
        ]);
        engine.undo();
        expect(_rows(engine.project).single.target.firstWireId, id);
      }
    },
  );

  test('changing a pin while retaining the wire ID invalidates a preview', () {
    final project = DemoProject.create();
    final sheet = project.pages.first;
    final wire = sheet.wires.single;
    final plan = WireNumbering(
      project,
    ).preview(fixed: [(wireId: wire.id, number: 'A')]);
    const otherPin = TerminalRef(deviceId: 'dev_coil', portId: 'a2');
    final changed = project.copyWith(
      pages: [
        sheet.copyWith(wires: [wire.copyWith(to: otherPin)]),
        ...project.pages.skip(1),
      ],
    );
    expect(changed.revision, project.revision);
    expect(() => plan.rowsFor(changed), _fails('stale_preview'));
    final row = _rows(changed).first;
    expect([row.target.path.from, row.target.path.to], contains(otherPin));
    expect(row.fixed, isFalse);
  });

  test('a closed ring has one number and no artificial endpoints', () {
    final project = syntheticProject(
      id: 'p',
      name: 'Ring',
      pages: [
        Sheet(
          id: 'ring',
          number: '1',
          name: 'Ring',
          corners: [
            _bend('j', 100, 100),
            _bend('k', 300, 100),
            _bend('l', 300, 300),
          ],
          wires: [
            Wire(id: 'c', from: _arm('k', 'b'), to: _arm('j', 'a')),
            Wire(id: 'a', from: _arm('l', 'b'), to: _arm('k', 'a')),
            Wire(id: 'b', from: _arm('l', 'a'), to: _arm('j', 'b')),
          ],
        ),
      ],
    );
    final path = _rows(project).single.target.path;
    expect(path.closed, isTrue);
    expect(path.steps, hasLength(3));
    expect((path.from, path.to), (null, null));
    final result = ProjectReadTools(project).call('preview_wire_numbering', {
      'fixed': [
        {'wireId': 'c', 'number': 'R1'},
      ],
    });
    final row = (result['items'] as List).single;
    expect(row['closed'], isTrue);
    expect(row['firstWireId'], 'a');
    expect(row['stepCount'], 3);
    expect(row['number'], 'R1');
    expect(row, isNot(contains('from')));
    expect(row, isNot(contains('to')));
    final draft = project.copyWith(
      pages: [project.pages.single.copyWith(profileId: 'draft')],
      sheetProfiles: const [
        SheetProfile(
          id: 'draft',
          name: 'Draft',
          base: SheetType.multiLine,
          analysed: false,
        ),
      ],
    );
    expect(_rows(draft), isEmpty);
    expect(
      () => WireNumbering(draft).preview(fixed: [(wireId: 'a', number: '9')]),
      _fails('missing_wire'),
    );
  });

  test(
    'frame columns precede vertical position, with a positional fallback',
    () {
      final base = junction.scene();
      final sheet = base.pages.single;
      expect(_rows(base).map((r) => r.target.firstWireId), ['rail', 'drop']);
      final plain = base.copyWith(
        pages: [sheet.copyWith(frame: const FrameChoice.none())],
      );
      expect(_rows(plain).map((r) => r.target.firstWireId), ['drop', 'rail']);
      expect(_rows(plain).map((r) => r.target.address), everyElement(isNull));
    },
  );

  test('paper margins have no frame column or address in the read tool', () {
    final sheet = Sheet(id: 's', number: '1', name: 'Page');
    final transform = SheetTransform(sheet);
    final page = sheet.copyWith(
      corners: [
        for (final (id, x) in [('a', 60.0), ('b', 120.0)])
          _bend(id, 0, 0).copyWith(position: transform.fromPaperMm(Vec2(x, 5))),
      ],
      wires: [Wire(id: 'w', from: _arm('a', 'a'), to: _arm('b', 'a'))],
    );
    final project = EcadProject(id: 'p', name: 'Margins', pages: [page]);
    expect(_rows(project).single.target.address, isNull);
    final result = ProjectReadTools(project).call('preview_wire_numbering');
    expect((result['items'] as List).single, isNot(contains('address')));
  });

  test('a cold sheet can pause before any physical path is complete', () {
    final sheet = Sheet(
      id: 's',
      name: 'Dense',
      number: '1',
      corners: [
        for (var i = 0; i < 300; i++) ...[
          _bend('a$i', 100, 100 + i * 3.0),
          _bend('b$i', 300, 100 + i * 3.0),
        ],
      ],
      wires: [
        for (var i = 0; i < 300; i++)
          Wire(id: 'w$i', from: _arm('a$i', 'a'), to: _arm('b$i', 'a')),
      ],
    );
    final project = EcadProject(id: 'p', name: 'Cold', pages: [sheet]);
    final numbering = WireNumbering(project);
    final paused = numbering.prepare().iterator;
    expect(paused.moveNext(), isTrue);
    final building = PhysicalConnections.prepare(sheet).iterator;
    expect(building.moveNext(), isTrue);
    expect(building.moveNext(), isTrue);
    final selected = PhysicalConnections(sheet).ofWire('w0');
    while (building.moveNext()) {}
    while (paused.moveNext()) {}
    expect(numbering.targets, hasLength(300));
    final first = numbering.targets.singleWhere((t) => t.firstWireId == 'w0');
    expect(first.path, same(selected));
    expect(PhysicalConnections.prepare(sheet), isEmpty);
  });

  test('a blocked manual arm still rules out the other automatic arm', () {
    final corner = ConnectionCorner(
      id: 'bend',
      position: const Vec2(200, 200),
      manualPorts: ManualPorts(['b']),
    );
    final right = block('right', const Vec2(400, 200), PortSide.left);
    final sheet = Sheet(
      id: 's',
      name: 'Corner',
      number: '1',
      corners: [corner],
      devices: [right],
    );
    final blocked = sheet.copyWith(
      devices: [right, block('below', const Vec2(200, 215), PortSide.bottom)],
    );
    for (final page in [sheet, blocked]) {
      final project = syntheticProject(id: 'p', name: 'Test', pages: [page]);
      final work = WireNumbering(project).prepare().iterator;
      expect(work.moveNext(), isTrue);
      while (work.moveNext()) {}
      expect(
        AutoConnect.automaticWires(page),
        hasLength(page == sheet ? 1 : 0),
      );
    }
  });

  test('a cancelled calculation never replaces the prepared targets', () {
    final project = DemoProject.create();
    final numbering = WireNumbering(project);
    final paused = numbering.prepare().iterator;
    expect(paused.moveNext(), isTrue);
    final targets = numbering.targets;
    while (paused.moveNext()) {}
    expect(numbering.targets, same(targets));
    final reserved = List.generate(WireNumbering.maxInputs, (i) => '${i + 1}');
    final assignments = numbering.preview(reserved: reserved).rowsFor(project);
    expect(assignments.first.target, same(targets.first));
    expect(assignments.map((r) => r.number), ['1001', '1002']);
  });

  test('a small byte budget shortens the page without changing the series', () {
    final project = DemoProject.create();
    const name = 'preview_wire_numbering';
    const options = {'start': 9, 'step': 11};
    final first = ProjectReadTools(
      project,
    ).call(name, {...options, 'limit': 1});
    final tools = ProjectReadTools(
      project,
      maxPageBytes: utf8.encode(jsonEncode(first)).length + 64,
    );
    final short = tools.call(name, options);
    expect(short['items'], first['items']);
    expect(short['nextOffset'], 1);
    final next = tools.call(name, {...options, 'offset': short['nextOffset']});
    expect((next['items'] as List).single['number'], '20');
    expect(
      () => ProjectReadTools(project, maxPageBytes: 32).call(name),
      _fails('limit_exceeded'),
    );
  });

  test('collisions and size limits apply before the first assignment', () {
    final project = DemoProject.create();
    final numbering = WireNumbering(project);
    const pin = (wireId: 'wire_contact', number: '7');
    expect(
      () => numbering.preview(fixed: [pin, (wireId: 'wire_coil', number: '7')]),
      _fails('wire_number_in_use'),
    );
    expect(
      () => numbering.preview(fixed: [pin], reserved: ['7']),
      _fails('wire_number_in_use'),
    );
    expect(
      () => numbering.preview(reserved: ['7', '7']),
      _fails('wire_number_in_use'),
    );
    expect(
      () => numbering.preview(reserved: List.filled(1001, '9')),
      _fails('limit_exceeded'),
    );
    expect(
      () => numbering.preview(fixed: List.filled(1001, pin)),
      _fails('limit_exceeded'),
    );
    for (final value in ['', ' ', 'a,b', 'a\n', 'x' * 65]) {
      expect(
        () => numbering.preview(reserved: [value]),
        _fails('invalid_wire_number'),
      );
    }
    for (final attempt in [
      () => numbering.preview(start: 0),
      () => numbering.preview(step: 1000001),
      () => numbering.preview(digits: 13),
      () => numbering.preview(prefix: 'a' * 33),
    ]) {
      expect(attempt, _fails('invalid_numbering'));
    }
    expect(
      numbering
          .preview(start: 1000000, step: 1000000, digits: 12)
          .rowsFor(project)
          .map((r) => r.number),
      ['000001000000', '000002000000'],
    );
  });
}

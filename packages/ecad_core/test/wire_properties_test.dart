// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'junction_scene.dart' as junction;
import 'support.dart';
import 'wire_property_scene.dart';

WireProperties _values(EcadProject project, String id) =>
    WirePropertyIndex(project).ofWire(id);

EcadProject _replace(EcadProject project, List<Wire> wires) =>
    project.copyWith(pages: [project.pages.single.copyWith(wires: wires)]);

Matcher _fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  test('sheet windows skip off-page and unrelated property calculations', () {
    final run = propertyRun();
    final remote = run.pages.single;
    final p = run.copyWith(
      pages: [
        Sheet(id: 'empty', name: 'Empty', number: '2'),
        remote,
        Sheet(id: 'other', name: 'Other', number: '3'),
      ],
    );
    requireValidProject(p);
    final tools = ProjectReadTools(p);
    final index = WirePropertyIndex(p);
    List<dynamic> page(String id, int offset, int limit) =>
        tools.call('get_sheet', {
              'sheetId': id,
              'offset': offset,
              'limit': limit,
            })['items']
            as List;
    expect(page('empty', 0, 1), isEmpty);
    expect(page('sheet', 0, 4), hasLength(4));
    expect(page('sheet', 7, 1), isEmpty);
    expect(index.prepare(sheetId: 'sheet'), isNotEmpty);
    expect(index.prepare(sheetId: 'empty'), isNotEmpty);
    final wire = page('sheet', 5, 1).single;
    expect(wire['id'], 'middle');
    expect(wire['effectiveColorCode'], 'BN');
    expect(index.prepare(sheetId: 'sheet'), isEmpty);
    expect(index.prepare(sheetId: 'other'), isNotEmpty);
  });

  test(
    'a sheet read follows continuation sources but skips unrelated wiring',
    () {
      final base = DemoProject.create();
      final a = base.pages.first, b = base.pages[1];
      final run = propertyRun();
      final p = base.copyWith(
        components: [...base.components, ...run.components],
        pages: [
          a.copyWith(wires: [a.wires.single.copyWith(colorCode: 'BU')]),
          ...base.pages.skip(1),
          run.pages.single.copyWith(number: '99'),
        ],
      );
      final rows =
          ProjectReadTools(p).call('get_sheet', {'sheetId': b.id})['items']
              as List;
      final wire = rows.singleWhere((r) => r['id'] == b.wires.single.id);
      expect(wire['effectiveColorCode'], 'BU');
      expect(wire['propertySources']['colorCode']['source']['sheetId'], a.id);
      final index = WirePropertyIndex(p);
      expect(index.prepare(sheetId: a.id), isEmpty);
      expect(index.prepare(sheetId: 'sheet'), isNotEmpty);
      expect(index.ofWire('middle').colorCode!.value, 'BN');
      expect(index.ofWire(b.wires.single.id).colorCode!.value, 'BU');
    },
  );

  test('each value names its own source through two bends and reversal', () {
    final base = propertyRun();
    final wires = base.pages.single.wires;
    for (final p in [
      base,
      _replace(base, [
        for (final w in wires.reversed) w.copyWith(from: w.to, to: w.from),
      ]),
    ]) {
      requireValidProject(p);
      final result = _values(p, 'middle');
      expect(result.colorCode!.source, (
        sheetId: 'sheet',
        wireId: 'left',
        value: 'BN',
      ));
      expect(result.colorCode!.origin, WireOrigin.connected);
      expect(result.wireClass!.value, 'Lighting');
      expect(result.crossSectionMm2!.source, (
        sheetId: 'sheet',
        wireId: 'right',
        value: 2.5,
      ));
      expect(_values(p, 'right').crossSectionMm2!.origin, WireOrigin.local);
      expect(_values(p, 'left').colorCode!.origin, WireOrigin.local);
      final q = ProjectQueries(p);
      final rows = q.physicalConnections(wireId: 'middle').items;
      expect(rows, hasLength(3));
      final network = q.netWires(rows.first.netId).items;
      for (final row in rows) {
        expect(
          row.properties,
          same(
            network.singleWhere((r) => r.wireId == row.step.wire.id).properties,
          ),
        );
      }
    }
  });

  test(
    'equal values and contradictions have stable witnesses independent of order',
    () {
      for (final color in ['BN', 'RD']) {
        final original = propertyRun(otherColor: color);
        final reversed = _replace(
          original,
          original.pages.single.wires.reversed.toList(),
        );
        for (final p in [original, reversed]) {
          final middle = _values(p, 'middle');
          expect(middle.colorCode!.source.wireId, 'left');
          expect(middle.crossSectionMm2!.value, 2.5);
          expect(middle.wireClass!.value, 'Lighting');
          if (color == 'BN') {
            expect(middle.colorCode!.value, 'BN');
            expect(middle.colorCode!.conflict, isNull);
          } else {
            expect(middle.colorCode!.origin, WireOrigin.conflict);
            expect(middle.colorCode!.conflict!.wireId, 'right');
            expect(middle.colorCode!.value, isNull);
            expect(middle.toJson(), isNot(contains('effectiveColorCode')));
            final right = _values(p, 'right').colorCode!;
            expect(right.origin, WireOrigin.local);
            expect(right.value, 'RD');
            expect(right.conflict!.value, 'BN');
          }
        }
      }
    },
  );

  test(
    'a separate update for each field survives file, command and history',
    () {
      final p = propertyRun();
      final engine = ProjectEngine(p);
      Wire current() => engine.project.pages.single.wires.first;
      for (final change in [
        (Wire w) => w.copyWith(colorCode: 'GN/YE'),
        (Wire w) => w.copyWith(wireClass: 'Světla 1'),
        (Wire w) => w.copyWith(crossSectionMm2: 2.5),
      ]) {
        final before = engine.project;
        final command = UpdateWire('sheet', change(current()));
        engine.execute([EcadCommand.fromJson(jsonDecode(jsonEncode(command)))]);
        final after = engine.project;
        expect(after.sameContent(before), isFalse);
        final loaded = EcadProject.fromJson(jsonDecode(jsonEncode(after)));
        expect(loaded.sameContent(after), isTrue);
        expect(current().toJson(), loaded.pages.single.wires.first.toJson());
        expect(
          loaded.pages.single.wires[1].toJson(),
          p.pages.single.wires[1].toJson(),
        );
        engine.execute([command]);
        expect(engine.project, same(after));
        engine.undo();
        expect(engine.project.sameContent(before), isTrue);
        engine.redo();
        expect(engine.project.sameContent(after), isTrue);
      }
      expect(_values(engine.project, 'middle').wireClass!.value, 'Světla 1');
      engine.execute([
        UpdateWire(
          'sheet',
          current().copyWith(
            colorCode: null,
            wireClass: null,
            crossSectionMm2: null,
          ),
        ),
      ]);
      final result = _values(engine.project, 'middle');
      expect(result.colorCode, isNull);
      expect(result.wireClass, isNull);
      expect(result.crossSectionMm2!.source.wireId, 'right');
    },
  );

  test(
    'invalid metadata rolls back the batch and produces a located diagnostic',
    () {
      final p = propertyRun();
      final engine = ProjectEngine(p);
      final wires = p.pages.single.wires;
      final wire = wires.first;
      for (final (bad, code) in [
        for (final v in ['', ' ', '\n', 'RD\rBU', 'x\u0085y', ' BN', 'x' * 33])
          (wire.copyWith(colorCode: v), 'invalid_wire_color'),
        for (final v in [' ', 'Line\u2028break', 'a\u0000b', 'X ', 'x' * 101])
          (wire.copyWith(wireClass: v), 'invalid_wire_class'),
        for (final n in [0, -1, double.infinity, double.nan, 1000001])
          (wire.copyWith(crossSectionMm2: n), 'invalid_metadata'),
      ]) {
        final invalid = _replace(p, [bad, ...wires.skip(1)]);
        final issue = validateProject(
          invalid,
        ).firstWhere((d) => d.code == code);
        expect((issue.sheetId, issue.wireId), ('sheet', 'left'));
        expect(
          () => engine.execute([
            UpdateWire('sheet', wires.last.copyWith(colorCode: 'RD')),
            UpdateWire('sheet', bad),
          ]),
          _fails(code),
        );
        expect(engine.project, same(p));
        expect(engine.canUndo, isFalse);
      }
      for (final key in ['wireClass', 'colorCode']) {
        for (final value in [null, 1, 'x' * 101]) {
          expect(
            () => Wire.fromJson({...wire.toJson(), key: value}),
            _fails('invalid_schema'),
          );
        }
      }
      final maximum = wire.copyWith(colorCode: 'x' * 32, wireClass: 'y' * 100);
      engine.execute([UpdateWire('sheet', Wire.fromJson(maximum.toJson()))]);
      expect(_values(engine.project, 'middle').wireClass!.value, 'y' * 100);
    },
  );

  test(
    'a lone crossing exchanges no properties during an interrupted read',
    () {
      final base = junction.scene();
      final wires = base.pages.single.wires;
      final p = _replace(base, [
        wires.first.copyWith(colorCode: 'BK'),
        wires.last.copyWith(wireClass: 'Tap'),
      ]);
      final index = WirePropertyIndex(p);
      final paused = index.prepare().iterator;
      expect(paused.moveNext(), isTrue);
      final rail = index.ofWire('rail');
      expect(rail.colorCode!.value, 'BK');
      expect(rail.wireClass, isNull);
      expect(paused.moveNext(), isFalse);
      expect(_values(p, 'rail'), same(rail));
      expect(_values(p, 'drop').colorCode, isNull);
      expect(_values(p, 'drop').wireClass!.value, 'Tap');
    },
  );

  test('a ring resolves one field even when two other sources conflict', () {
    const points = [
      Vec2(100, 100),
      Vec2(300, 100),
      Vec2(300, 300),
      Vec2(100, 300),
    ];
    final page = Sheet(
      id: 'loop',
      number: '1',
      name: 'Loop',
      corners: [
        for (final (i, point) in points.indexed)
          ConnectionCorner(
            id: 'k$i',
            position: point,
            manualPorts: ManualPorts(['a', 'b']),
          ),
      ],
      wires: [
        for (final i in [3, 2, 1, 0])
          Wire(
            id: 'w$i',
            from: CornerRef(cornerId: 'k$i', portId: 'a'),
            to: CornerRef(cornerId: 'k${(i + 1) % 4}', portId: 'b'),
            colorCode: const ['BN', null, 'BU', 'BK'][i],
            wireClass: i == 2 ? 'Control' : null,
          ),
      ],
    );
    final p = EcadProject(id: 'p', name: 'Ring', pages: [page]);
    requireValidProject(p);
    expect(PhysicalConnections(page).connections.single.closed, isTrue);
    final w = _values(p, 'w1');
    expect(w.wireClass!.value, 'Control');
    expect(w.colorCode!.value, isNull);
    expect(w.colorCode!.source.wireId, 'w0');
    expect(w.colorCode!.conflict!.wireId, 'w2');
  });

  test('cutting the rail retains both halves but never assigns the tap', () {
    final base = junction.scene(crossing: false);
    final lead = base.pages.single.wires.single.copyWith(
      crossSectionMm2: 300,
      colorCode: 'BK',
      wireClass: 'Rail',
    );
    final source = _replace(base, [lead]);
    final engine = ProjectEngine(source);
    expect(_values(source, 'rail').wireClass!.value, 'Rail');
    engine.execute(
      JunctionPlacement(source, 'diagram', junction.tee).choices(),
    );
    final page = engine.project.pages.single;
    final tap = AutoConnect.automaticWires(page).single;
    expect(page.wires, hasLength(2));
    expect(_values(engine.project, tap.id).toJson(), isEmpty);
    for (final half in page.wires) {
      expect(
        (half.crossSectionMm2, half.colorCode, half.wireClass),
        (300, 'BK', 'Rail'),
      );
      expect(
        _values(engine.project, half.id).crossSectionMm2!.source.wireId,
        half.id,
      );
    }
    final fixedTap = Connect.fromAutomatic(engine.project, page, tap);
    engine.execute([fixedTap]);
    engine.execute([
      UpdateWire(
        'diagram',
        fixedTap.wire.copyWith(crossSectionMm2: 35, wireClass: 'Tap'),
      ),
    ]);
    expect(
      _values(engine.project, fixedTap.wire.id).crossSectionMm2!.value,
      35,
    );
    expect(_values(engine.project, 'rail').crossSectionMm2!.value, 300);
    expect(_values(engine.project, 'rail').wireClass!.conflict, isNull);
    engine.undo();
    engine.undo();
    engine.undo();
    expect(engine.project.sameContent(source), isTrue);
  });

  test(
    'an inserted through terminal copies local data and separates later edits',
    () {
      const a = TerminalRef(deviceId: 'a', portId: 'bottom');
      const b = TerminalRef(deviceId: 'b', portId: 'top');
      final engine = ProjectEngine(
        terminalProject(
          const {'a': Vec2(200, 100), 'b': Vec2(200, 400)},
          wires: [
            Wire(
              id: 'lead',
              from: a,
              to: b,
              crossSectionMm2: 1.5,
              colorCode: 'BU',
              wireClass: 'Control',
            ),
          ],
        ),
      );
      final terminal = createTerminalComponent(
        componentId: 'clamp',
        deviceId: 'x',
        stripId: 'strip',
        number: '3',
        position: const Vec2(200, 250),
      );
      engine.execute([
        AddComponent(terminal.component),
        InsertIntoWire('sheet', from: a, to: b, device: terminal.device),
      ]);
      final wires = engine.project.pages.single.wires;
      expect(wires, hasLength(2));
      for (final w in wires) {
        expect(
          (w.colorCode, w.wireClass, w.crossSectionMm2),
          ('BU', 'Control', 1.5),
        );
      }
      engine.execute([
        UpdateWire(
          'sheet',
          wires.last.copyWith(
            colorCode: null,
            wireClass: null,
            crossSectionMm2: null,
          ),
        ),
      ]);
      expect(_values(engine.project, wires.last.id).toJson(), isEmpty);
      expect(_values(engine.project, wires.first.id).colorCode!.value, 'BU');
    },
  );

  test('movement recomputes automatic connections without copying values', () {
    final run = propertyRun(automatic: true);
    final page = run.pages.single;
    final start = run.copyWith(
      pages: [
        page.copyWith(
          devices: [
            page.devices.first,
            page.devices.last.copyWith(position: const Vec2(480, 390)),
          ],
        ),
      ],
    );
    final engine = ProjectEngine(run);
    final wire = AutoConnect.automaticWires(page).single;
    expect(AutoConnect.automaticWires(start.pages.single), isEmpty);
    expect(_values(start, wire.id).colorCode, isNull);
    expect(_values(run, wire.id).colorCode!.value, 'BN');
    engine.execute([
      MoveDevices('sheet', const {'east': Vec2(540, 320)}),
    ]);
    final moved =
        AutoConnect.automaticWires(engine.project.pages.single).single;
    expect(moved.colorCode, isNull);
    expect(_values(engine.project, moved.id).colorCode!.source.wireId, 'left');
    engine.undo();
    expect(_values(engine.project, wire.id).colorCode!.value, 'BN');
    engine.redo();
    expect(_values(engine.project, moved.id).wireClass!.value, 'Lighting');
  });

  test(
    'a continuation changes source after re-pairing, never by label alone',
    () {
      final demo = DemoProject.create();
      final a = demo.pages.first, b = demo.pages[1];
      final source = a.wires.single.copyWith(
        colorCode: 'BU',
        wireClass: 'Signal',
      );
      final project = demo.copyWith(
        pages: [
          a.copyWith(wires: [source]),
          ...demo.pages.skip(1),
        ],
      );
      final engine = ProjectEngine(project);
      final remote = b.wires.single;
      final value = _values(engine.project, remote.id);
      expect(value.colorCode!.source, (
        sheetId: a.id,
        wireId: source.id,
        value: 'BU',
      ));
      expect(remote.colorCode, isNull);
      engine.execute([
        UpdateContinuationMarker(
          b.id,
          b.continuations.first.copyWith(linkId: 'link_earth'),
        ),
      ]);
      expect(_values(engine.project, remote.id).toJson(), isEmpty);
      engine.undo();
      expect(_values(engine.project, remote.id).wireClass!.value, 'Signal');
      for (final glyph in [
        ContinuationGlyph.earth,
        ContinuationGlyph.potential,
      ]) {
        final marked = project.copyWith(
          pages: [
            a.copyWith(
              wires: [source],
              continuations: [
                a.continuations.first.copyWith(glyph: glyph),
                ...a.continuations.skip(1),
              ],
            ),
            ...demo.pages.skip(1),
          ],
        );
        expect(_values(marked, remote.id).toJson(), isEmpty);
      }
      final draft = project.copyWith(
        pages: [
          project.pages.first.copyWith(profileId: 'draft'),
          ...demo.pages.skip(1),
        ],
        sheetProfiles: const [
          SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
      );
      expect(_values(draft, source.id).colorCode!.origin, WireOrigin.local);
      expect(_values(draft, remote.id).toJson(), isEmpty);
    },
  );

  test('only paired arrows carry values when four markers share a net', () {
    final sheet = Sheet(
      id: 's',
      number: '1',
      name: 'Pairs',
      continuations: [
        for (var i = 0; i < 4; i++)
          ContinuationMarker(
            id: 'm$i',
            linkId: 'common',
            position: Vec2(100 + i * 160.0, 100),
            manualOnly: true,
          ),
      ],
      corners: [
        for (var i = 0; i < 4; i++)
          ConnectionCorner(
            id: 'c$i',
            position: Vec2(100 + i * 160.0, 240),
            manualPorts: ManualPorts(['a', 'b']),
          ),
      ],
      wires: [
        for (var i = 0; i < 4; i++)
          Wire(
            id: 'w$i',
            from: ContinuationRef(markerId: 'm$i'),
            to: CornerRef(cornerId: 'c$i', portId: 'a'),
            wireClass: i == 0 ? 'Group' : null,
          ),
      ],
    );
    final project = EcadProject(
      id: 'p',
      name: 'Pairs',
      pages: [sheet],
      continuationLinks: const [
        ContinuationLink(
          id: 'common',
          label: 'Common',
          mode: ContinuationMode.pairs,
        ),
      ],
    );
    final engine = ProjectEngine(project);
    expect(_values(project, 'w1').wireClass!.source.wireId, 'w0');
    expect(_values(project, 'w2').wireClass, isNull);
    engine.execute([
      UpdateContinuationMarker(
        's',
        sheet.continuations[1].copyWith(position: const Vec2(520, 100)),
      ),
    ]);
    expect(_values(engine.project, 'w1').wireClass, isNull);
    expect(_values(engine.project, 'w2').wireClass!.source.wireId, 'w0');
    engine.undo();
    expect(_values(engine.project, 'w1').wireClass!.source.wireId, 'w0');
    final wide = project.copyWith(
      continuationLinks: const [
        ContinuationLink(id: 'common', label: 'Common'),
      ],
    );
    expect(_values(wide, 'w1').wireClass, isNull);
  });
}

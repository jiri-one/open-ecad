// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'potential_scene.dart';
import 'support.dart';

List<NetPotential?> _values(EcadProject project) {
  final index = PotentialIndex(project);
  return ConnectivityIndex.build(project).wires.map(index.ofWire).toList();
}

Iterable<Diagnostic> _conflicts(EcadProject p) =>
    validateProject(p).where((d) => d.code == 'potential_conflict');

void main() {
  test(
    'a conflict identifies both remote sources, excluding a namesake on another net',
    () {
      Sheet feed(String id, String group) => Sheet(
        id: 'sheet$id',
        number: id,
        name: 'Supply $id',
        continuations: [
          ContinuationMarker(
            id: 'source$id',
            linkId: 'link$id',
            position: const Vec2(200, 220),
            direction: PortSide.right,
            glyph: ContinuationGlyph.potential,
          ),
          ContinuationMarker(
            id: 'exit$id',
            linkId: group,
            position: const Vec2(420, 220),
          ),
        ],
        wires: [
          Wire(
            id: 'wire$id',
            from: ContinuationRef(markerId: 'source$id'),
            to: ContinuationRef(markerId: 'exit$id'),
          ),
        ],
      );
      final project = EcadProject(
        id: 'project',
        name: 'Conflict',
        pages: [
          feed('1', 'shared'),
          feed('2', 'shared'),
          feed('3', 'independent'),
        ],
        continuationLinks: const [
          ContinuationLink(id: 'shared', label: 'Bus'),
          ContinuationLink(id: 'independent', label: 'Other'),
          ContinuationLink(id: 'link1', label: 'First'),
          ContinuationLink(id: 'link2', label: 'Second', scope: 'East'),
          ContinuationLink(id: 'link3', label: 'Second', scope: 'West'),
        ],
      );
      final diagnostic = _conflicts(project).single;
      final finding =
          ProjectQueries(
            project,
          ).findings(code: 'potential_conflict').items.single;
      final result = ProjectReadTools(
        project,
      ).call('list_findings', {'code': 'potential_conflict'});
      final row = (result['items'] as List).single as Map;
      final value =
          PotentialIndex(project).ofWire(project.pages.first.wires.single)!;
      expect(finding.potential, value);
      expect(finding.key.relatedId, 'source2');
      for (final entry in [diagnostic.toJson(), row]) {
        final result = entry['potential'] as Map;
        expect(result, value.toJson());
        for (final (key, id) in [('source', '1'), ('conflict', '2')]) {
          final marker = result[key] as Map;
          expect(
            (marker['sheetId'], marker['linkId'], marker['markerId']),
            ('sheet$id', 'link$id', 'source$id'),
          );
        }
        expect(result['conflict']['scope'], 'East');
      }
      for (final language in ['cs', 'en']) {
        expect(finding.text.render(language), contains('First'));
        expect(finding.text.render(language), contains('Second'));
      }
    },
  );

  test('only the attached marker supplies a name, even on a shared link', () {
    final base = potentialChain([], glyph: ContinuationGlyph.arrow);
    final sheet = base.pages.single;
    final project = base.copyWith(
      pages: [
        sheet.copyWith(
          continuations: [
            ...sheet.continuations,
            const ContinuationMarker(
              id: 'loose',
              linkId: 'input',
              position: Vec2(700, 500),
              glyph: ContinuationGlyph.potential,
              manualOnly: true,
            ),
          ],
        ),
      ],
    );
    final q = ProjectQueries(project);
    expect(q.continuations().items.map((m) => m.source), everyElement(isNull));
    expect(q.physicalConnections().items.single.potential, isNull);
    expect(_values(project), [null]);
    expect(_conflicts(project), isEmpty);
  });

  test(
    'the scope and marker survive a through terminal and automatic wires',
    () {
      final p = potentialChain([DeviceKind.terminal], automatic: true);
      final wires = AutoConnect.automaticWires(p.pages.single);
      expect(wires, hasLength(2));
      final q = ProjectQueries(p);
      final rows = q.physicalConnections().items;
      expect(rows.map((r) => r.firstWireId).toSet(), hasLength(2));
      expect(rows.map((r) => r.netId).toSet(), hasLength(1));
      final value = rows.first.potential!;
      expect((value.name, value.distance), ('Supply', 0));
      expect(
        (
          value.source.sheetId,
          value.source.markerId,
          value.source.linkId,
          value.source.scope,
        ),
        ('diagram', 'start', 'input', 'A'),
      );
      expect(rows.map((r) => r.potential), everyElement(value));
      expect(
        q.netWires(value.source.netId).items.map((r) => r.potential),
        everyElement(value),
      );
      expect(
        q.continuations(linkId: 'input').items.single.source,
        value.source,
      );
      expect(q.continuations(linkId: 'output').items.single.source, isNull);
    },
  );

  test(
    'two names on one net yield one localised warning and no resolved name',
    () {
      final p = potentialChain([], name: 'Zulu', other: 'Alpha');
      final issue = _conflicts(p).single;
      expect(issue.severity, DiagnosticSeverity.warning);
      expect((issue.sheetId, issue.markerId), ('diagram', 'end'));
      expect(issue.text.render('cs'), contains('Konflikt potenciálů'));
      expect(issue.text.render('en'), contains('Potential conflict'));
      final finding =
          ProjectQueries(p).findings(code: 'potential_conflict').items.single;
      expect((finding.key.markerId, finding.key.linkId), ('end', 'output'));
      final value = _values(p).single!;
      expect(value.name, isNull);
      expect(
        (value.source.name, value.conflict!.name, value.distance),
        ('Alpha', 'Zulu', 0),
      );
      expect(
        _values(
          potentialChain([], name: ' Phase ', other: 'PHASE'),
        ).single!.name,
        isNotNull,
      );
    },
  );

  for (final kind in [
    DeviceKind.breaker,
    DeviceKind.fuse,
    DeviceKind.contactor,
    DeviceKind.mcb1,
    DeviceKind.ol1,
  ]) {
    test(
      '${kind.name} passes the name without merging nets or wire properties',
      () {
        final base = potentialChain([kind]);
        final sheet = base.pages.single;
        final p = base.copyWith(
          pages: [
            sheet.copyWith(
              wires: [
                sheet.wires.first.copyWith(crossSectionMm2: 2.5),
                sheet.wires.last,
              ],
            ),
          ],
        );
        final q = ProjectQueries(p);
        final rows = q.physicalConnections().items;
        expect(rows.map((r) => r.netId).toSet(), hasLength(2));
        final a = _values(p).first!, b = _values(p).last!;
        expect((a.distance, b.distance, b.name), (0, 1, 'Supply'));
        expect(b.source, a.source);
        final output = rows.singleWhere((r) => r.step.wire.id == 'wire1');
        expect(output.netId, isNot(b.source.netId));
        expect(
          q.netWires(output.netId).items.single.effectiveCrossSectionMm2,
          isNull,
        );
        expect(q.netWires(output.netId).items.single.potential, b);
      },
    );
  }

  test('no passage through an auxiliary contact, coil, or unlisted switch', () {
    for (final kind in [
      DeviceKind.contactNo,
      DeviceKind.contactNc,
      DeviceKind.coil,
      DeviceKind.disconnector,
    ]) {
      final p = potentialChain([kind]);
      expect(ProjectQueries(p).physicalConnections().items, hasLength(2));
      expect(_values(p).last, isNull, reason: kind.name);
    }
  });

  test('a protective source stops at the device even if it is renamed', () {
    for (final (glyph, name) in [
      (ContinuationGlyph.earth, 'Bond'),
      (ContinuationGlyph.potential, ' PE '),
      (ContinuationGlyph.potential, 'pen'),
    ]) {
      final p = potentialChain([DeviceKind.breaker], name: name, glyph: glyph);
      expect(_values(p).first!.source.protective, isTrue);
      expect(_values(p).last, isNull);
    }
    expect(
      _values(potentialChain([DeviceKind.fuse], name: 'PEN-A')).last!.name,
      'PEN-A',
    );
  });

  test(
    'local names win, nearest wins in either direction, a tie has no winner',
    () {
      const pole = DeviceKind.breaker;
      final local = potentialChain([pole], other: 'Load');
      expect(_values(local).map((v) => (v!.name, v.distance)), [
        ('Supply', 0),
        ('Load', 0),
      ]);
      expect(_conflicts(local), isEmpty);
      final nearest = potentialChain([pole, pole, pole], other: 'Load');
      expect(_values(nearest).map((v) => v!.name), [
        'Supply',
        'Supply',
        'Load',
        'Load',
      ]);
      final tie = potentialChain([pole, pole], other: 'Load');
      final middle = _values(tie)[1]!;
      expect((middle.name, middle.distance), (null, 1));
      expect(
        (middle.source.markerId, middle.conflict!.markerId),
        ('end', 'start'),
      );
      final issue = _conflicts(tie).single;
      expect(
        (issue.wireId, issue.sheetId, issue.markerId),
        ('wire1', 'diagram', null),
      );
      final same = potentialChain([pole, pole], other: 'Supply');
      expect(_values(same)[1]!.name, 'Supply');
      expect(_conflicts(same), isEmpty);
      expect(
        ProjectQueries(
          same,
        ).physicalConnections().items.map((r) => r.netId).toSet(),
        hasLength(3),
      );
    },
  );
  test(
    'each pole keeps its source through renamed terminals and a main contact',
    () {
      final breaker = syntheticDevice(
        id: 'protect',
        kind: DeviceKind.threePoleBreaker,
        position: const Vec2(360, 250),
      );
      final main = syntheticDevice(
        id: 'switch',
        kind: DeviceKind.main3,
        position: const Vec2(360, 420),
      );
      TerminalRef pin(Device device, int index) => TerminalRef(
        deviceId: device.id,
        portId: geometryFor(device).ports[index].id,
      );
      const names = ['North', 'South', 'North'];
      final sheet = Sheet(
        id: 'multipole',
        number: '1',
        name: 'Poles',
        devices: [breaker, main],
        continuations: [
          for (var i = 0; i < 3; i++) ...[
            ContinuationMarker(
              id: 'start$i',
              linkId: 'input$i',
              position: Vec2(320 + i * 40, 100),
              direction: PortSide.bottom,
              glyph: ContinuationGlyph.potential,
            ),
            ContinuationMarker(
              id: 'end$i',
              linkId: 'output$i',
              position: Vec2(320 + i * 40, 570),
              direction: PortSide.top,
            ),
          ],
        ],
        wires: [
          for (var i = 0; i < 3; i++) ...[
            Wire(
              id: 'lead$i',
              from: ContinuationRef(markerId: 'start$i'),
              to: pin(breaker, i),
            ),
            Wire(id: 'between$i', from: pin(breaker, i + 3), to: pin(main, i)),
            Wire(
              id: 'tail$i',
              from: pin(main, i + 3),
              to: ContinuationRef(markerId: 'end$i'),
            ),
          ],
        ],
      );
      final base = syntheticProject(
        id: 'project',
        name: 'Poles',
        pages: [sheet],
      );
      final project = base.copyWith(
        components: [
          for (final c in base.components)
            c.copyWith(
              electrical: c.electrical!.copyWith(
                terminals: [
                  for (final (i, t) in c.electrical!.terminals.indexed)
                    t.copyWith(designation: 'Pin${7 - i}', signal: 'Other'),
                ],
              ),
            ),
        ],
        continuationLinks: [
          for (var i = 0; i < 3; i++) ...[
            ContinuationLink(id: 'input$i', label: names[i], scope: 'Bank $i'),
            ContinuationLink(id: 'output$i', label: 'Out $i'),
          ],
        ],
      );
      final rows = ProjectQueries(project).physicalConnections().items;
      expect(rows.map((r) => r.netId).toSet(), hasLength(9));
      for (var i = 0; i < 3; i++) {
        final reached =
            rows.singleWhere((r) => r.step.wire.id == 'tail$i').potential!;
        expect(
          (
            reached.distance,
            reached.name,
            reached.source.markerId,
            reached.source.scope,
          ),
          (2, names[i], 'start$i', 'Bank $i'),
        );
      }
      expect(_conflicts(project), isEmpty);
    },
  );

  test(
    'a reference occurrence cannot make an auxiliary contact pass a name',
    () {
      final base = potentialChain([DeviceKind.contactNo]);
      final page = base.pages.single;
      final original = page.devices.single;
      final present = geometryFor(original).ports;
      final reference = original.copyWith(
        id: 'reference',
        mode: OccurrenceMode.reference,
        position: const Vec2(700, 300),
        symbol: BuiltinSymbolSpec(
          kind: DeviceKind.breaker,
          bindings: {
            for (final (i, p)
                in definitionFor(DeviceKind.breaker).ports.indexed)
              p.id: terminalIdFor(original, present[i].id)!,
          },
        ),
      );
      final project = base.copyWith(
        pages: [
          page.copyWith(devices: [original, reference]),
        ],
      );
      expect(
        ProjectQueries(
          project,
        ).physicalConnections(wireId: 'wire1').items.single.potential,
        isNull,
      );
    },
  );

  test('only an analysed sheet can supply a name to its continuation', () {
    final base = potentialChain([
      DeviceKind.fuse,
    ], glyph: ContinuationGlyph.arrow);
    final extra = Sheet(
      id: 'remote',
      number: '2',
      name: 'Remote',
      continuations: const [
        ContinuationMarker(
          id: 'feed',
          linkId: 'remoteLink',
          position: Vec2(120, 260),
          direction: PortSide.right,
          glyph: ContinuationGlyph.potential,
        ),
        ContinuationMarker(
          id: 'exit',
          linkId: 'input',
          position: Vec2(500, 260),
        ),
      ],
      wires: [
        Wire(
          id: 'remoteWire',
          from: const ContinuationRef(markerId: 'feed'),
          to: const ContinuationRef(markerId: 'exit'),
        ),
      ],
    );
    final p = base.copyWith(
      pages: [...base.pages, extra],
      continuationLinks: [
        ...base.continuationLinks,
        const ContinuationLink(id: 'remoteLink', label: 'Remote'),
      ],
    );
    final reads = ProjectQueries(p);
    expect(_values(p)[1]!.distance, 1);
    expect(_values(p)[1]!.source.sheetId, 'remote');
    final draft = p.copyWith(
      pages: [...base.pages, extra.copyWith(profileId: 'draft')],
      sheetProfiles: const [
        SheetProfile(
          id: 'draft',
          name: 'Draft',
          base: SheetType.multiLine,
          analysed: false,
        ),
      ],
    );
    expect(_values(draft), [null, null]);
    expect(
      reads
          .updated(draft)
          .continuations(linkId: 'remoteLink')
          .items
          .single
          .source,
      isNull,
    );
    final supplied = p.copyWith(
      pages: [
        base.pages.single.copyWith(
          continuations: [
            base.pages.single.continuations.first.copyWith(
              glyph: ContinuationGlyph.potential,
            ),
            base.pages.single.continuations.last,
          ],
        ),
        extra,
      ],
    );
    expect(_values(supplied).first!.name, isNull);
    expect(_values(supplied)[1], isNull);
    expect(_conflicts(supplied), hasLength(1));
    expect(_conflicts(draft), isEmpty);
  });

  test('the same links close a cycle without repeating a source', () {
    final base = potentialChain([
      DeviceKind.breaker,
      DeviceKind.fuse,
      DeviceKind.contactor,
    ]);
    final sheet = base.pages.single;
    final p = base.copyWith(
      pages: [
        sheet.copyWith(
          continuations: [
            sheet.continuations.first,
            sheet.continuations.last.copyWith(linkId: 'input'),
          ],
        ),
      ],
    );
    expect(_values(p).map((v) => v!.distance), [0, 1, 1, 0]);
    expect(_conflicts(p), isEmpty);
  });

  test(
    'replay, undo, redo and reordering agree with a newly opened snapshot',
    () {
      final base = potentialChain([
        DeviceKind.breaker,
        DeviceKind.fuse,
      ], other: 'Other');
      final engine = ProjectEngine(base);
      final query = ProjectQueries(base);
      final command = UpdateContinuationLink(
        base.continuationLinks.last.copyWith(label: 'Supply'),
      );
      void check(EcadProject project, bool conflict) {
        final fresh = EcadProject.fromJson(jsonDecode(jsonEncode(project)));
        final sheet = project.pages.single;
        final reordered = project.copyWith(
          pages: [
            sheet.copyWith(
              wires: sheet.wires.reversed.toList(),
              devices: sheet.devices.reversed.toList(),
              continuations: sheet.continuations.reversed.toList(),
            ),
          ],
        );
        final expected = ProjectQueries(
          fresh,
        ).physicalConnections().items.map((r) => (r.netId, r.potential));
        for (final p in [project, reordered]) {
          final rows = query.updated(p).physicalConnections().items;
          expect(
            rows.map((r) => (r.netId, r.potential)),
            unorderedEquals(expected),
          );
          expect(_conflicts(p), hasLength(conflict ? 1 : 0));
        }
      }

      check(base, true);
      engine.execute([command]);
      check(engine.project, false);
      final copy = ProjectEngine(base)..execute([command]);
      expect(copy.project.toJson(), engine.project.toJson());
      engine.undo();
      check(engine.project, true);
      engine.redo();
      check(engine.project, false);
    },
  );
  test(
    'renaming a conflicting source preserves the finding until the names agree',
    () {
      final p = potentialChain([], name: 'West', other: 'East');
      final renamed = p.copyWith(
        continuationLinks: [
          p.continuationLinks.first,
          p.continuationLinks.last.copyWith(label: 'Zone'),
        ],
      );
      final before = ProjectFindings(p);
      final after = ProjectFindings(renamed);
      final changes = after.changesSince(before);
      expect(changes.introduced, isEmpty);
      expect(changes.resolved, isEmpty);
      expect(changes.persisting.single.key.code, 'potential_conflict');
      final fixed = ProjectFindings(
        potentialChain([], name: 'West', other: 'West'),
      );
      expect(
        fixed.changesSince(after).resolved.single.key.code,
        'potential_conflict',
      );
    },
  );

  test('a geometric crossing never shares a name or creates a warning', () {
    final base = potentialChain([]);
    final page = base.pages.single;
    final sheet = page.copyWith(
      continuations: [
        ...page.continuations,
        const ContinuationMarker(
          id: 'left',
          linkId: 'side',
          position: Vec2(120, 150),
          direction: PortSide.right,
          glyph: ContinuationGlyph.potential,
        ),
        const ContinuationMarker(
          id: 'right',
          linkId: 'target',
          position: Vec2(510, 150),
        ),
      ],
      wires: [
        ...page.wires,
        Wire(
          id: 'across',
          from: const ContinuationRef(markerId: 'left'),
          to: const ContinuationRef(markerId: 'right'),
        ),
      ],
    );
    final p = base.copyWith(
      pages: [sheet],
      continuationLinks: [
        ...base.continuationLinks,
        const ContinuationLink(id: 'side', label: 'Across'),
        const ContinuationLink(id: 'target', label: 'Target'),
      ],
    );
    final routing = SheetRouting(sheet);
    for (final wire in sheet.wires) {
      expect(routing.route(wire).points, hasLength(2));
    }
    expect(_values(p).map((v) => v!.name), ['Supply', 'Across']);
    expect(_conflicts(p), isEmpty);
  });

  test('the protective marker wins over another spelling of the same name', () {
    final base = potentialChain([DeviceKind.breaker]);
    final sheet = base.pages.single;
    final project = base.copyWith(
      pages: [
        sheet.copyWith(
          continuations: [
            ...sheet.continuations,
            const ContinuationMarker(
              id: 'otherStart',
              linkId: 'input',
              position: Vec2(600, 150),
              direction: PortSide.bottom,
            ),
            const ContinuationMarker(
              id: 'zEarth',
              linkId: 'ground',
              position: Vec2(600, 270),
              direction: PortSide.top,
              glyph: ContinuationGlyph.earth,
            ),
          ],
          wires: [
            ...sheet.wires,
            Wire(
              id: 'groundWire',
              from: const ContinuationRef(markerId: 'otherStart'),
              to: const ContinuationRef(markerId: 'zEarth'),
            ),
          ],
        ),
      ],
      continuationLinks: [
        ...base.continuationLinks,
        const ContinuationLink(id: 'ground', label: 'SUPPLY', scope: 'Bond'),
      ],
    );
    expect(_conflicts(project), isEmpty);
    expect(_values(project).first!.source.markerId, 'zEarth');
    expect(_values(project)[1], isNull);
  });
}

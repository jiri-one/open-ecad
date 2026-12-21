// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

Matcher _fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  test('fixed and generated labels have one canonical printed form', () {
    final p = DemoProject.create();
    final index = WireNumbering(p);
    final engine = ProjectEngine(p)..execute([
      index
          .preview(
            prefix: ' Z\u030C\u2002 X ',
            reserved: [' Z\u030C  X01 '],
            fixed: [(wireId: 'wire_coil', number: '  Z\u030C12 ')],
          )
          .command,
    ]);
    final data = jsonDecode(jsonEncode(engine.project));
    final numbers = data['wireNumbers'];
    expect(numbers['series']['prefix'], 'Ž X');
    expect(numbers['series']['reserved'], ['Ž X01']);
    expect(numbers['bindings'][0]['number'], 'Ž12');
    expect(numbers['bindings'][1]['number'], 'Ž X2');
    numbers['bindings'][0]['number'] = 'Z\u030C12';
    final loaded = EcadProject.fromJson(data);
    expect(loaded.wireNumbers!.bindings.first.number, 'Ž12');
    final table = buildWiringTable(loaded, BomReportKind.wiring);
    expect(reportCsv(table.columns, table.rows), contains('"Ž12"'));
    for (final second in ['Đ017', 'Ɖ17', 'ð17']) {
      expect(
        () => index.preview(
          reserved: ['Ð17'],
          fixed: [(wireId: 'wire_coil', number: second)],
        ),
        _fails('wire_number_in_use'),
      );
    }
    numbers['bindings'][0]['number'] = 'Α17';
    expect(
      () => requireValidProject(EcadProject.fromJson(data)),
      throwsA(isA<EcadException>()),
    );
  });

  test('a number rejects invisible characters and unsupported scripts', () {
    final p = DemoProject.create();
    final index = WireNumbering(p);
    for (final invisible in [
      '\u200B',
      '\u200D',
      '\u2067',
      '\u00AD',
      '\uFEFF',
      '\u034F',
      '\uFE0F',
      '\u2800',
      '\u0000',
      '\n',
      '\t',
      'Α',
      'А',
      '中',
    ]) {
      final label = '1$invisible';
      expect(
        () => index.preview(fixed: [(wireId: 'wire_coil', number: label)]),
        _fails('invalid_wire_number'),
      );
      expect(
        () => index.preview(reserved: [label]),
        _fails('invalid_wire_number'),
      );
      expect(() => index.preview(prefix: label), _fails('invalid_numbering'));
      expect(
        () => index.preview(separator: label),
        _fails('invalid_numbering'),
      );
    }
    expect(
      () => index.preview(reserved: ['Č1', 'c\u030C01']),
      _fails('wire_number_in_use'),
    );
    final issued = ProjectEngine(p)..execute([index.preview().command]);
    for (final field in ['number', 'prefix', 'separator', 'reserved']) {
      final json = jsonDecode(jsonEncode(issued.project));
      final book = json['wireNumbers'];
      if (field == 'number') {
        book['bindings'][0]['number'] = '1\u200B';
      } else {
        book['series'][field] = field == 'reserved' ? ['3\u200B'] : '\u200B';
      }
      expect(
        () => requireValidProject(EcadProject.fromJson(json)),
        throwsA(isA<EcadException>()),
      );
    }
  });

  test(
    'a confirmed preview writes separate records and undo covers the series',
    () {
      final p = DemoProject.create();
      final engine = ProjectEngine(p);
      final command =
          WireNumbering(p)
              .preview(
                start: 2,
                step: 2,
                digits: 3,
                prefix: 'W',
                ranges: [const WireNumberRange(2, 7)],
                reserved: ['w08'],
                fixed: [(wireId: 'wire_contact', number: 'W012')],
              )
              .command;
      expect(p.wireNumbers, isNull);
      engine.execute([EcadCommand.fromJson(jsonDecode(jsonEncode(command)))]);
      final saved = engine.project;
      expect(saved.wireNumbers!.bindings.map((v) => (v.number, v.fixed)), [
        ('W010', false),
        ('W012', true),
      ]);
      expect(saved.pages, same(p.pages));
      final read = EcadProject.fromJson(jsonDecode(jsonEncode(saved)));
      requireValidProject(read);
      expect(saved.sameContent(read), isTrue);
      expect(saved.sameContent(p), isFalse);
      expect(() => engine.execute([command]), _fails('stale_preview'));
      engine.undo();
      expect(engine.project.wireNumbers, isNull);
      engine.redo();
      expect(engine.project.sameContent(saved), isTrue);
    },
  );

  test(
    'moving sheets keeps conductor identities, the proposal and report rows in order',
    () {
      final p = DemoProject.create();
      final engine = ProjectEngine(p)..execute([
        WireNumbering(p)
            .preview(
              prefix: 'W',
              fixed: [(wireId: 'wire_contact', number: 'W02')],
            )
            .command,
      ]);
      final issued = engine.project;
      engine.execute([
        ReorderSheets(issued.pages.reversed.map((s) => s.id).toList()),
      ]);
      final moved = engine.project;
      expect(jsonEncode(moved.wireNumbers), jsonEncode(issued.wireNumbers));
      final proposal = WireNumbering(moved).preview().rowsFor(moved);
      expect(proposal.map((r) => (r.target.firstWireId, r.number, r.fixed)), [
        ('wire_coil', 'W1', false),
        ('wire_contact', 'W02', true),
      ]);
      for (final kind in BomReportKind.wiringReports) {
        final old = buildWiringTable(issued, kind).rows;
        final next = buildWiringTable(moved, kind).rows;
        expect(
          next.map((r) => r.sourceKey),
          old.map((r) => r.sourceKey),
          reason: kind.name,
        );
      }
      engine.undo();
      expect(engine.project.sameContent(issued), isTrue);
    },
  );

  test(
    'automatic connections stay automatic and can share an explicit number on the same net',
    () {
      final p = terminalProject(const {
        'a': Vec2(200, 100),
        'b': Vec2(200, 300),
        'c': Vec2(200, 500),
      });
      final n = WireNumbering(p);
      expect(n.targets, hasLength(2));
      expect(n.preview().rowsFor(p).map((r) => r.number), ['1', '2']);
      final plan = n.preview(
        fixed: [
          for (final t in n.targets) (wireId: t.firstWireId, number: 'T01'),
        ],
      );
      final engine = ProjectEngine(p)..execute([plan.command]);
      expect(engine.project.pages.single.wires, isEmpty);
      expect(engine.project.wireNumbers!.bindings.map((b) => b.number), [
        'T01',
        'T01',
      ]);
      expect(
        engine.project.wireNumbers!.bindings.map((b) => b.id).toSet(),
        hasLength(2),
      );
      expect(
        () => n.preview(
          fixed: [
            (wireId: n.targets.first.firstWireId, number: 'T001'),
            (wireId: n.targets.last.firstWireId, number: 't1'),
          ],
        ),
        _fails('wire_number_in_use'),
      );
    },
  );

  test(
    'series use the actual sheet and frame column and skip ranges without enumerating them',
    () {
      final p = DemoProject.create();
      final n = WireNumbering(p);
      final rows = n
          .preview(
            scope: WireNumberScope.sheet,
            fields: [
              WireNumberField.sheet,
              WireNumberField.column,
              WireNumberField.counter,
            ],
            separator: '.',
            ranges: [const WireNumberRange(1, 999999999)],
          )
          .rowsFor(p);
      for (final row in rows) {
        expect(
          row.number,
          [
            row.target.sheet.number,
            row.target.address!.column,
            1000000000,
          ].join('.'),
        );
      }
      expect(
        () => n.preview(
          ranges: [const WireNumberRange(2, 4), const WireNumberRange(4, 5)],
        ),
        _fails('invalid_wire_range'),
      );
      expect(
        () => n.preview(reserved: ['w01A2', 'W1a002']),
        _fails('wire_number_in_use'),
      );
      expect(
        () => n.preview(fields: [WireNumberField.column]),
        _fails('invalid_numbering'),
      );
    },
  );

  test(
    'a reserved counter also excludes fixed variants of its formatted label',
    () {
      final p = DemoProject.create();
      final numbers = WireNumbering(p);
      for (final separator in ['', '-']) {
        final label = 'w${p.pages.first.number}${separator}009';
        expect(
          () => numbers.preview(
            prefix: 'W',
            fields: [WireNumberField.sheet, WireNumberField.counter],
            separator: separator,
            digits: 3,
            ranges: [const WireNumberRange(9, 11)],
            fixed: [(wireId: 'wire_coil', number: label)],
          ),
          _fails('wire_number_in_use'),
        );
      }
      expect(
        () => numbers.preview(
          ranges: [const WireNumberRange(1, 9)],
          fixed: [(wireId: 'wire_coil', number: '0001')],
        ),
        _fails('wire_number_in_use'),
      );
      final plan = numbers.preview(
        ranges: [const WireNumberRange(1, 9)],
        fixed: [(wireId: 'wire_coil', number: 'X1')],
      );
      expect(plan.rowsFor(p).map((r) => r.number), ['X1', '10']);
    },
  );

  test(
    'unissued and issued locked wires are frozen when applying a series',
    () {
      final p = DemoProject.create();
      final locked = p.copyWith(
        pages: [p.pages.first.copyWith(locked: true), ...p.pages.skip(1)],
      );
      final engine = ProjectEngine(locked)
        ..execute([WireNumbering(locked).preview().command]);
      expect(
        engine.project.wireNumbers!.bindings.single.wireId,
        'wire_contact',
      );
      expect(
        () => WireNumbering(
          locked,
        ).preview(fixed: [(wireId: 'wire_coil', number: 'F')]),
        _fails('locked_sheet'),
      );
      final issued = ProjectEngine(p)
        ..execute([WireNumbering(p).preview().command]);
      issued.execute([SetSheetLocked(p.pages.first.id, true)]);
      final plan = WireNumbering(issued.project).preview(start: 5);
      issued.execute([plan.command]);
      expect(issued.project.wireNumbers!.bindings.map((b) => b.number), [
        '1',
        '5',
      ]);
      expect(
        () => issued.execute([const MoveWireNumber('wire_coil', Vec2(10, 2))]),
        _fails('locked_sheet'),
      );
      expect(
        () => issued.execute([const ClearWireNumbers()]),
        _fails('locked_sheet'),
      );
    },
  );

  test(
    'a locked wiring report protects printed numbers on editable sheets',
    () {
      final p = DemoProject.create();
      final list = Sheet(
        id: 'wire_list',
        number: 'W',
        name: 'Wiring',
        type: SheetType.billOfMaterials,
        report: BomTableSpec(kind: BomReportKind.wiring),
        showFrame: false,
      );
      final engine = ProjectEngine(p.copyWith(pages: [...p.pages, list]));
      engine.execute([WireNumbering(engine.project).preview().command]);
      engine.execute([SetSheetLocked(list.id, true)]);
      final plan = WireNumbering(engine.project).preview(start: 20);
      expect(() => engine.execute([plan.command]), _fails('locked_sheet'));
      engine.execute([const SetWireNumberVisibility(false)]);
      expect(engine.undo(), isTrue);
      expect(engine.project.wireNumbers!.visible, isTrue);
    },
  );

  test('one counter per sheet, structure or potential type', () {
    final p = EcadProject(
      id: 'p',
      name: 'Feeders',
      continuationLinks: [
        for (final i in [1, 2, 3]) ...[
          ContinuationLink(id: 'in$i', label: i == 2 ? 'PE' : 'L$i'),
          ContinuationLink(id: 'out$i', label: 'Out$i'),
        ],
      ],
      pages: [
        for (final i in [1, 2, 3])
          Sheet(
            id: 's$i',
            name: 'Supply $i',
            number: '$i',
            structure: StructureContext(locationPath: [i == 1 ? 'A' : 'B']),
            continuations: [
              ContinuationMarker(
                id: 'supply$i',
                linkId: 'in$i',
                position: const Vec2(200, 220),
                direction: PortSide.right,
                glyph:
                    i == 2
                        ? ContinuationGlyph.earth
                        : ContinuationGlyph.potential,
              ),
              ContinuationMarker(
                id: 'exit$i',
                linkId: 'out$i',
                position: const Vec2(420, 220),
              ),
            ],
            wires: [
              Wire(
                id: 'w$i',
                from: ContinuationRef(markerId: 'supply$i'),
                to: ContinuationRef(markerId: 'exit$i'),
              ),
            ],
          ),
      ],
    );
    final n = WireNumbering(p);
    for (final (scope, expected) in [
      (WireNumberScope.project, ['1', '2', '3']),
      (WireNumberScope.sheet, ['1-1', '2-1', '3-1']),
      (WireNumberScope.structure, ['+A-1', '+B-1', '+B-2']),
      (WireNumberScope.potentialKind, ['P-1', 'PE-1', 'P-2']),
    ]) {
      final engine = ProjectEngine(p)
        ..execute([n.preview(scope: scope).command]);
      expect(
        engine.project.wireNumbers!.bindings.map((v) => v.number),
        expected,
        reason: scope.name,
      );
    }
    for (final scope in WireNumberScope.values.skip(1)) {
      expect(
        () => n.preview(scope: scope, fields: [WireNumberField.counter]),
        _fails('invalid_numbering'),
      );
      expect(
        () => n.preview(
          scope: scope,
          fixed: [(wireId: 'w1', number: 'W01'), (wireId: 'w2', number: 'w1')],
        ),
        _fails('wire_number_in_use'),
      );
    }
    expect(
      () => n.preview(
        scope: WireNumberScope.structure,
        fixed: [(wireId: 'w2', number: 'W01'), (wireId: 'w3', number: 'w1')],
      ),
      _fails('wire_number_in_use'),
    );
  });

  for (final language in ['cs', 'en']) {
    test(
      'tables and marking rows use the saved values even when hidden, $language',
      () {
        final original = DemoProject.create().copyWith(
          documentLanguage: language,
        );
        final engine =
            ProjectEngine(original)
              ..execute([
                WireNumbering(original)
                    .preview(
                      prefix: 'K',
                      fixed: [(wireId: 'wire_coil', number: 'TW09')],
                    )
                    .command,
              ])
              ..execute([const SetWireNumberVisibility(false)]);
        final p = engine.project;
        final wiring = buildWiringTable(p, BomReportKind.wiring);
        expect(wiring.columns.skip(8).take(2), [
          Msg.reportWireNumber.render(language),
          Msg.reportWireNumberKind.render(language),
        ]);
        expect(wiring.rows.map((r) => r.cells.skip(8).take(2).toList()), [
          ['TW09', Msg.reportNumberFixed.render(language)],
          ['K1', Msg.reportNumberAssigned.render(language)],
        ]);
        final labels = buildWiringTable(p, BomReportKind.labels);
        for (final n in ['TW09', 'K1']) {
          expect(labels.rows.where((r) => r.cells.contains(n)), hasLength(2));
          expect(
            buildWiringTable(
              p,
              BomReportKind.connectionPoints,
            ).rows.expand((r) => r.cells).join(' '),
            contains('($n)'),
          );
        }
        expect(
          buildWiringTable(original, BomReportKind.wiring).columns,
          hasLength(9),
        );
      },
    );
  }

  test('read tools distinguish saved labels from a filtered proposal', () {
    final original = DemoProject.create();
    final engine = ProjectEngine(original)..execute([
      WireNumbering(original)
          .preview(prefix: 'K', fixed: [(wireId: 'wire_coil', number: 'TW09')])
          .command,
    ]);
    final p = engine.project;
    final tools = ProjectReadTools(p);
    const name = 'preview_wire_numbering';
    final rows = tools.call(name)['items'] as List;
    expect(rows.map((r) => r['number']), ['TW09', 'K1']);
    final draft = tools.call(name, {
      'scope': 'sheet',
      'fields': ['sheet', 'counter'],
      'separator': '.',
      'ranges': [
        {'first': 1, 'last': 4},
      ],
      'fixed': <Object>[],
      'sheetId': 'sheet_control',
    });
    final updated = (draft['items'] as List).single;
    expect(updated['number'], 'K${p.pages.first.number}.5');
    final physical =
        (tools.call('list_physical_connections', {
                  'wireId': 'wire_coil',
                })['items']
                as List)
            .single;
    final wires = tools.call('list_net_wires', {'netId': physical['netId']});
    final wire = (wires['items'] as List).firstWhere(
      (w) => w['wireId'] == 'wire_coil',
    );
    for (final r in [rows.first, updated, physical, wire]) {
      expect(r['storedFixed'], isTrue);
      expect(r['storedNumber'], 'TW09');
      expect(r['conductorId'], p.wireNumbers!.bindings.first.id);
    }
    expect(
      () => tools.call(name, {
        'ranges': [
          {'first': 3, 'last': 2},
        ],
      }),
      _fails('invalid_wire_range'),
    );
    expect(
      () => tools.call(name, {'scope': 'other'}),
      throwsA(isA<EcadException>()),
    );
    expect(engine.project, same(p));
  });

  test(
    'a dangling anchor, duplicate identity or mismatched end invalidates the file',
    () {
      final p = DemoProject.create();
      final engine = ProjectEngine(p)
        ..execute([WireNumbering(p).preview().command]);
      for (final key in ['wireId', 'id', 'from']) {
        final raw = jsonDecode(jsonEncode(engine.project));
        final rows = raw['wireNumbers']['bindings'];
        rows[0][key] = rows[1][key];
        expect(
          () => ProjectEngine(EcadProject.fromJson(raw)),
          _fails('invalid_wire_binding'),
        );
      }
    },
  );
}

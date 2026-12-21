// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

Matcher _fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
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

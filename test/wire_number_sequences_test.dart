// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb, listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';

import '../packages/ecad_core/test/junction_scene.dart' as junction;
import '../packages/ecad_core/test/numbered_scene.dart';
import '../packages/ecad_core/test/support.dart';
import 'localization_test.dart' show pdfPageTexts;

EcadProject _initial() {
  final pair = pairedBook(), rail = junction.scene();
  final ends = terminalProject(const {
    'a': Vec2(200, 100),
    'b': Vec2(200, 400),
  });
  return pair.copyWith(
    components: [...pair.components, ...rail.components, ...ends.components],
    terminalStrips: ends.terminalStrips,
    pages: [
      // The locked sheet must not print a page count or position that changes during the sequence.
      for (final page in pair.pages)
        page.id == 'sheet1' ? page.copyWith(showFrame: false) : page,
      rail.pages.single.copyWith(number: '4'),
      ends.pages.single.copyWith(number: '5'),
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
}

EcadProject _open(EcadProject project) =>
    EcadProject.fromJson(jsonDecode(jsonEncode(project)));

class _Sequence {
  _Sequence(this.scope, this.random);
  final WireNumberScope scope;
  final Random random;
  final exporter = ProjectExportService();
  var engine = ProjectEngine(_initial());

  Future<void> check(EcadProject project) async {
    final decoded = _open(project);
    requireValidProject(decoded);
    expect(decoded.sameContent(project), isTrue);
    final book = decoded.wireNumbers!;
    final index = WireNumbering(decoded);
    final occupied = <String, int>{};
    final bindings = <int>{};
    final printed = <List<String>>[];
    final analysed = <String>{};
    final svgLabel = RegExp(
      r'<text data-wire-number="([^"]+)"[^>]*>([^<]*)</text>',
    );
    final resolver = ProjectResolver(decoded);
    final tools = ProjectReadTools(decoded);
    void lookup(String wireId, String text) {
      final editor = PropertySearch(text).preview(resolver, 'en');
      expect(
        [
          for (final match in editor.matches)
            if (match.property.wire case final wire?)
              for (final step in wire.path.steps) step.wire.id,
        ],
        contains(wireId),
        reason: text,
      );
      for (final field in ['designation', 'wireNumber']) {
        final args = {field: text};
        try {
          final result = tools.call('get_net', args);
          expect(
            (result['wireMatch'] as Map)['wireIds'],
            contains(wireId),
            reason: text,
          );
        } on AmbiguousPort catch (error) {
          final result = tools.failure('get_net', error);
          expect(
            [
              for (final hit in result['wireCandidates'] as List)
                ...hit['wireIds'] as List,
            ],
            contains(wireId),
            reason: text,
          );
        }
      }
    }

    for (final s in decoded.pages) {
      final expected = <String, String>{};
      for (final path in PhysicalConnections(s).connections) {
        final b = index.bindingFor(path.steps.first.wire.id)!;
        bindings.add(b.id);
        final key = wireNumberKey(b.number);
        expect(occupied.putIfAbsent(key, () => b.id), b.id);
        expect(book.series.reserved.map(wireNumberKey), isNot(contains(key)));
        if (decoded.analyses(s)) {
          analysed.addAll(path.steps.map((step) => step.wire.id));
        }
        if (book.visible) expected[path.steps.first.wire.id] = b.number;
      }
      final scene = SchematicLayout(resolver, s);
      expect(
        scene.wireNumbers.map((id, label) => MapEntry(id, label.text)),
        expected,
      );
      expect(scene.unplacedWireNumbers, isEmpty);
      final paper = schematicContent(decoded, s);
      for (final label in scene.wireNumbers.values) {
        expect(label.bounds.intersect(paper), label.bounds, reason: s.id);
      }
      final svg = exporter.svg(decoded, sheetId: s.id);
      final labels = svgLabel
          .allMatches(svg)
          .map((m) => (m[1]!.replaceAll('&gt;', '>'), m[2]!));
      for (final (wireId, text) in labels) {
        lookup(wireId, text);
      }
      expect(
        labels,
        unorderedEquals(expected.entries.map((e) => (e.key, e.value))),
        reason: s.id,
      );
      printed.add(expected.values.toList());
    }
    expect(bindings, unorderedEquals(book.bindings.map((b) => b.id)));
    final table = buildWiringTable(decoded, BomReportKind.wiring);
    final csv = reportCsv(table.columns, table.rows);
    final reported = <String>[];
    for (final row in table.rows) {
      final wireId = row.sourceKey.substring('wire:'.length);
      final b = index.bindingFor(wireId)!;
      expect(row.cells[8], b.number);
      reported.add(b.number);
    }
    final cells = RegExp(
      r'"(WN[^"]*|FX[0-9]+)"',
    ).allMatches(csv).map((m) => m[1]!);
    expect(cells, orderedEquals(reported));
    for (final (i, cell) in cells.indexed) {
      lookup(table.rows[i].sourceKey.substring('wire:'.length), cell);
    }
    final physical = tools.call('list_physical_connections');
    final items = physical['items'] as List;
    expect(items.map((item) => item['wireId']), unorderedEquals(analysed));
    for (final item in items) {
      final b = index.bindingFor(item['wireId'] as String)!;
      expect(item['conductorId'], b.id);
      expect(item['storedNumber'], b.number);
      expect(item['storedFixed'], b.fixed);
    }
    if (!kIsWeb) {
      final pdf = await exporter.pdf(decoded);
      expect(pdf, isNotEmpty);
      if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
        final pages = await pdfPageTexts(pdf, python);
        expect(pages, hasLength(printed.length));
        for (final (i, text) in pages.indexed) {
          expect(
            RegExp(
              r'WN[=+A-Z0-9-]+|FX[0-9]+',
            ).allMatches(text).map((m) => m[0]),
            unorderedEquals(printed[i]),
            reason: decoded.pages[i].id,
          );
        }
      }
    }
  }

  Future<void> edit(
    List<EcadCommand> commands, {
    WireNumberTransfer? cut,
    WireNumberTransfer? paste,
    WireNumberChangeKind? decision,
  }) async {
    final before = engine.project;
    final approved = <int>{};
    try {
      engine.execute(commands, cutNumbers: cut, pasteNumbers: paste);
      expect(
        decision,
        isNull,
        reason: 'Missing confirmation for ${commands.last.runtimeType}',
      );
    } on WireNumberReview catch (review) {
      expect(engine.project, same(before));
      expect(review.changes.single.kind, decision);
      final change = review.changes.single;
      approved.addAll(change.previous.map((v) => v.id));
      final choice =
          decision == WireNumberChangeKind.split
              ? random.nextInt(change.choices)
              : 0;
      engine.execute(commands, wireApproval: review.approve([choice]));
    }
    final after = engine.project;
    final previous = before.wireNumbers!, current = after.wireNumbers!;
    final next = {
      for (final b in [...current.bindings, ...current.pendingBindings])
        b.id: b,
    };
    for (final b in [...previous.bindings, ...previous.pendingBindings]) {
      final updated = next[b.id];
      if (updated == null) {
        expect(approved, contains(b.id));
        expect([
          ...current.series.reserved,
          ...current.pendingReservations,
        ], contains(b.number));
      }
      if (updated != null && !approved.contains(b.id)) {
        expect(updated.number, b.number);
      }
      if (b.fixed && !approved.contains(b.id)) {
        expect(updated?.number, b.number);
        expect(updated?.fixed, isTrue);
        expect([updated!.from, updated.to], unorderedEquals([b.from, b.to]));
      }
    }
    final protected = [
      ...current.series.reserved,
      ...current.pendingReservations,
    ];
    expect(
      protected,
      containsAll([
        ...previous.series.reserved,
        ...previous.pendingReservations,
      ]),
    );
    expect(
      current.series.ranges.map((r) => r.toJson()),
      previous.series.ranges.map((r) => r.toJson()),
    );
    if (decision == WireNumberChangeKind.removed) {
      expect(
        protected,
        contains(
          previous.bindings.singleWhere((b) => approved.contains(b.id)).number,
        ),
      );
    }
    for (final s in before.pages.where((s) => s.locked)) {
      final old = WireNumbering(before);
      final updated = WireNumbering(after);
      final first = SchematicLayout(ProjectResolver(before), s);
      final second = SchematicLayout(
        ProjectResolver(after),
        after.sheetById(s.id)!,
      );
      expect(second.wireNumbers, first.wireNumbers, reason: s.id);
      for (final path in PhysicalConnections(s).connections) {
        final wireId = path.steps.first.wire.id;
        expect(
          updated.bindingFor(wireId)?.toJson(),
          old.bindingFor(wireId)?.toJson(),
        );
      }
    }
    await check(after);
    expect(engine.undo(), isTrue);
    expect(engine.project.sameContent(before), isTrue);
    await check(engine.project);
    expect(engine.redo(), isTrue);
    expect(engine.project.sameContent(after), isTrue);
    await check(engine.project);
  }

  static const _transferNumbers = [
    (wireId: 'rail', number: 'FX9'),
    (wireId: 'drop', number: 'FX11'),
  ];

  Future<void> _importSheet() async {
    final source = junction.scene();
    final foreign = ProjectEngine(source)..execute([
      WireNumbering(source).preview(fixed: _transferNumbers).command,
    ]);
    final template = SheetTemplates.capture(
      foreign.project,
      foreign.project.pages.single,
      'Circuit',
    );
    final target = template.sheet.copyWith(id: 'imported', number: '6');
    final nextId = engine.project.wireNumbers!.nextId;
    await edit(
      SheetTemplates.copyContents(
        engine.project,
        template.sheet,
        target,
        origin: template.content,
        sameDocument: false,
      ),
    );
    final wires = engine.project.sheetById(target.id)!.wires;
    expect(wires, hasLength(2));
    final index = WireNumbering(engine.project);
    for (final wire in wires) {
      final binding = index.bindingFor(wire.id)!;
      expect(binding.id, greaterThanOrEqualTo(nextId));
      expect(binding.fixed, isFalse);
      expect(binding.number, startsWith('WN'));
    }
  }

  Future<void> _transfers({required bool reopen}) async {
    final fragments = <SchematicSelection>[];
    final pending = <String, WireNumberBinding>{};
    void checkPending() {
      final moves = engine.project.wireNumbers!.pendingMoves;
      expect(moves.map((m) => m.fragmentId), unorderedEquals(pending.keys));
      for (final move in moves) {
        expect(move.projectId, engine.project.id);
        expect(
          move.bindings.single.toJson(),
          pending[move.fragmentId]?.toJson(),
        );
      }
    }

    final cuts = [
      ('rail', {'west', 'east'}),
      ('drop', {'north', 'south'}),
    ]..shuffle(random);
    for (final (wire, devices) in cuts) {
      final project = engine.project;
      final fragment = SchematicSelection.capture(
        project,
        project.sheetById('diagram')!,
        {...devices, wire},
      );
      fragments.add(fragment);
      pending[fragment.sheet.id] = WireNumbering(project).bindingFor(wire)!;
      final transfer =
          WireNumberTransfer.capture(
            project,
            fragment.objectIds,
            fragment.sheet.id,
          )!;
      await edit([DeleteDevices('diagram', devices)], cut: transfer);
      checkPending();
    }
    await _importSheet();
    checkPending();
    if (reopen) {
      engine = ProjectEngine(_open(engine.project));
      await check(engine.project);
      checkPending();
    }
    for (final fragment in reopen ? fragments.reversed : fragments) {
      final ready = engine.project;
      final placement = fragment.prepareMove(
        ready,
        ready.sheetById('diagram')!,
      );
      final id = fragment.sheet.id;
      await edit(
        insertSchematicObjects(placement.preview.pages.single, Vec2.zero),
        paste: WireNumberTransfer.resume(ready, id)!,
      );
      final original = pending.remove(id)!;
      expect(
        WireNumbering(engine.project).bindingFor(original.wireId)?.toJson(),
        original.toJson(),
      );
      expect(WireNumberTransfer.resume(engine.project, id), isNull);
      checkPending();
    }
  }

  Future<void> run({required bool reopen}) async {
    final proposal = WireNumbering(engine.project).preview(
      scope: scope,
      prefix: 'WN',
      digits: 3,
      reserved: ['WN002'],
      ranges: [const WireNumberRange(4, 5)],
      fixed: [(wireId: 'w1', number: 'FX7'), ..._transferNumbers],
    );
    engine.execute([proposal.command]);
    await check(engine.project);
    await edit([const MoveWireNumber('w1', Vec2(3, -9))]);
    await edit([
      UpdateContinuationMarker(
        'sheet1',
        engine.project
            .sheetById('sheet1')!
            .continuations
            .single
            .copyWith(pairGroup: 'spare'),
      ),
    ], decision: WireNumberChangeKind.merged);
    await edit([
      DeleteDevices('sheet0', {'d0'}),
    ], decision: WireNumberChangeKind.removed);
    await edit([const SetSheetLocked('sheet1', true)]);
    final groups = <Future<void> Function()>[
      () async {
        const a = TerminalRef(deviceId: 'a', portId: 'bottom'),
            b = TerminalRef(deviceId: 'b', portId: 'top');
        final clamp = createTerminalComponent(
          componentId: 'clamp',
          deviceId: 'x',
          stripId: 'strip',
          number: '3',
          position: const Vec2(200, 250),
        );
        await edit([
          AddComponent(clamp.component),
          InsertIntoWire('sheet', from: a, to: b, device: clamp.device),
        ], decision: WireNumberChangeKind.split);
        await edit([
          DeleteDevices('sheet', {'x'}),
        ], decision: WireNumberChangeKind.merged);
      },
      () => _transfers(reopen: reopen),
      () async {
        await edit([const AssignSheetProfile('sheet2', 'draft')]);
        await edit([const AssignSheetProfile('sheet2', '')]);
      },
      () async {
        final order = engine.project.pages.map((s) => s.id).toList();
        do {
          order.shuffle(random);
        } while (listEquals(
          order,
          engine.project.pages.map((s) => s.id).toList(),
        ));
        await edit([ReorderSheets(order)]);
      },
      () async {
        final locked = engine.project;
        expect(
          () => engine.execute([const SetWireNumberVisibility(false)]),
          throwsA(
            isA<EcadException>().having((e) => e.code, 'code', 'locked_sheet'),
          ),
        );
        expect(engine.project, same(locked));
      },
    ]..shuffle(random);
    for (final group in groups) {
      await group();
    }
    await edit([const SetSheetLocked('sheet1', false)]);
    await edit([const SetWireNumberVisibility(false)]);
    await edit([const SetWireNumberVisibility(true)]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) setUpAll(ExportFonts.load);
  for (final (seed, scope) in WireNumberScope.values.indexed) {
    test(
      'wire identities, reservations and printed labels after each edit, seed $seed',
      () async {
        await _Sequence(scope, Random(seed)).run(reopen: seed.isOdd);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}

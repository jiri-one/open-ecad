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
import 'localization_test.dart' show pdfText;

EcadProject _initial() {
  final pair = pairedBook(), rail = junction.scene(crossing: false);
  final ends = terminalProject(const {
    'a': Vec2(200, 100),
    'b': Vec2(200, 400),
  });
  return pair.copyWith(
    components: [...pair.components, ...rail.components, ...ends.components],
    terminalStrips: ends.terminalStrips,
    pages: [
      ...pair.pages,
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
    final occupied = <(String, String), int>{};
    final bindings = <int>{};
    final printed = <String>[];
    final resolver = ProjectResolver(decoded);
    for (final s in decoded.pages) {
      final expected = <String>[];
      for (final path in PhysicalConnections(s).connections) {
        final b = index.bindingFor(path.steps.first.wire.id)!;
        bindings.add(b.id);
        final group = scope == WireNumberScope.sheet ? s.id : '';
        final key = wireNumberKey(b.number);
        if (!b.fixed) {
          expect(occupied.putIfAbsent((group, key), () => b.id), b.id);
        }
        expect(book.series.reserved.map(wireNumberKey), isNot(contains(key)));
        if (book.visible) expected.add(b.number);
      }
      final scene = SchematicLayout(resolver, s);
      expect(
        scene.wireNumbers.values.map((l) => l.text),
        unorderedEquals(expected),
      );
      expect(scene.unplacedWireNumbers, isEmpty);
      final paper = schematicContent(decoded, s);
      for (final label in scene.wireNumbers.values) {
        expect(label.bounds.intersect(paper), label.bounds, reason: s.id);
      }
      printed.addAll(expected);
    }
    expect(bindings, unorderedEquals(book.bindings.map((b) => b.id)));
    if (!kIsWeb) {
      final pdf = await exporter.pdf(decoded);
      expect(pdf, isNotEmpty);
      if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
        final text = await pdfText(pdf, python);
        expect(
          RegExp(r'WN[0-9]+|FX[0-9]+').allMatches(text).map((m) => m[0]),
          unorderedEquals(printed),
        );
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
      for (final b in [...current.bindings, ...?current.pendingMove?.bindings])
        b.id: b,
    };
    for (final b in [
      ...previous.bindings,
      ...?previous.pendingMove?.bindings,
    ]) {
      final updated = next[b.id];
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

  Future<void> run({required bool reopen}) async {
    final proposal = WireNumbering(engine.project).preview(
      scope: scope,
      prefix: 'WN',
      digits: 3,
      reserved: ['WN002'],
      ranges: [const WireNumberRange(4, 5)],
      fixed: [(wireId: 'w1', number: 'FX7'), (wireId: 'rail', number: 'FX9')],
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
    ], decision: WireNumberChangeKind.reconnected);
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
        ]);
      },
      () async {
        const selection = {'west', 'east', 'rail'};
        final project = engine.project;
        final fragment = SchematicSelection.capture(
          project,
          project.sheetById('diagram')!,
          selection,
        );
        final transfer = WireNumberTransfer.capture(
          project,
          fragment.objectIds,
          fragment.sheet.id,
        );
        await edit([
          DeleteDevices('diagram', {'east', 'west'}),
        ], cut: transfer);
        if (reopen) {
          engine = ProjectEngine(_open(engine.project));
          await check(engine.project);
        }
        final ready = engine.project;
        final placement = fragment.prepareMove(
          ready,
          ready.sheetById('diagram')!,
        );
        final move = WireNumberTransfer.resume(ready, fragment.sheet.id)!;
        await edit(
          insertSchematicObjects(placement.preview.pages.single, Vec2.zero),
          paste: move,
        );
        expect(WireNumbering(engine.project).bindingFor('rail')!.number, 'FX9');
      },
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
        await edit([const SetWireNumberVisibility(false)]);
        await edit([const SetWireNumberVisibility(true)]);
      },
    ]..shuffle(random);
    for (final group in groups) {
      await group();
    }
    await edit([const SetSheetLocked('sheet1', false)]);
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

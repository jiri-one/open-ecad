// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'replay_test.dart' show replay;
import 'single_line_fixture.dart';
import 'wire_insertion_test.dart' show failsWith;

EcadProject _linked({bool single = false, bool branch = false}) {
  final p = feederViews(single: single, multi: !single, branch: branch);
  return SingleLineIndex(p).preview(p.pages.first.id).result;
}

LineComparison _compare(EcadProject project) =>
    SingleLineIndex(project).compare(project.pages.last.id);

void main() {
  for (final single in [false, true]) {
    test(
      'source and both line ends survive JSON and affect content, single $single',
      () {
        final p = _linked(single: single);
        final source = p.pages.first, view = p.pages.last;
        expect(view.lineSourceId, source.id);
        expect(view.wires, isEmpty);
        expect(view.graphics, hasLength(single ? 6 : 2));
        for (final graphic in view.graphics) {
          final ends = graphic.lineEnds!;
          for (final end in [ends.from, ends.to]) {
            final d = view.deviceById(end.deviceId)!;
            expect(
              ProjectResolver(p).port(d, end.portId)!.connectable,
              isFalse,
            );
          }
        }
        final saved = EcadProject.fromJson(jsonDecode(jsonEncode(p)));
        expect(saved.sameContent(p), isTrue);
        final diff = _compare(saved);
        expect(diff.differences, isEmpty);
        expect(diff.issues, isEmpty);
        expect(diff.canRefresh, isFalse);
        expect(diff.preview, failsWith('no_line_changes'));
        final detached = p.copyWith(
          pages: [source, view.copyWith(lineSourceId: null)],
        );
        expect(detached.sameContent(p), isFalse);
        expect(() => _compare(detached), failsWith('unlinked_view'));
        final first = view.graphics.first;
        final ends = first.lineEnds!;
        final changed = view.copyWith(
          graphics: [
            first.copyWith(lineEnds: LineEnds(ends.to, ends.from)),
            ...view.graphics.skip(1),
          ],
        );
        expect(changed.sameDrawingAndMetadata(view), isFalse);
        expect(p.sameContent(p.copyWith(pages: [source, changed])), isFalse);
      },
    );

    test(
      'refresh keeps local layout, labels, styles, other graphics and physical nets, single $single',
      () {
        final p = _linked(single: single);
        final source = p.pages.first, view = p.pages.last;
        final last = view.devices.last;
        final moved = last.copyWith(
          position: const Vec2(500, 500),
          labels: DeviceLabels(caption: const Vec2(60, 40)),
        );
        final note = drawingFromPoints(
          'manual',
          DrawingGeometry(DrawingShape.line, const [
            Vec2(20, 20),
            Vec2(120, 20),
          ]),
        );
        final local = view.copyWith(
          devices: [...view.devices.take(2), moved],
          graphics: [
            for (final g in view.graphics) g.copyWith(stroke: '#AABBCC'),
            note,
          ],
        );
        final before = p.copyWith(pages: [source, local]);
        final engine = ProjectEngine(before);
        final comparison = _compare(before);
        expect(
          comparison.differences.map((d) => d.code),
          everyElement('connector_changed'),
        );
        expect(comparison.count, single ? 3 : 1);
        expect(comparison.canRefresh, isTrue);
        final preview = comparison.preview();
        expect(engine.project, same(before));
        expect(
          replay(before, preview.commands).sameContent(preview.result),
          isTrue,
        );
        preview.apply(engine);
        final after = engine.project;
        expect(after.pages.first, same(source));
        expect(after.pages.last.devices.last, same(moved));
        expect(after.pages.last.graphics.last, same(note));
        expect(after.pages.last.graphics.first, same(local.graphics.first));
        expect(
          after.pages.last.graphics.map((g) => g.id),
          local.graphics.map((g) => g.id),
        );
        expect(
          after.pages.last.graphics
              .where((g) => g.lineEnds != null)
              .map((g) => g.stroke),
          everyElement('#AABBCC'),
        );
        expect(_compare(after).differences, isEmpty);
        expect(
          ConnectivityIndex.build(after).portNodes,
          ConnectivityIndex.build(before).portNodes,
        );
        expect(
          ConnectivityIndex.build(after).wires,
          ConnectivityIndex.build(before).wires,
        );
        expect(buildBom(after).components, hasLength(3));
        expect(engine.undoHistory.single.label, preview.label.render());
        expect(() => preview.apply(engine), failsWith('stale_revision'));
        engine.undo();
        expect(engine.project.sameContent(before), isTrue);
        engine.redo();
        expect(engine.project.sameContent(after), isTrue);
      },
    );
  }

  test(
    'a removed phase, restored bundle and changed peer are distinct edits',
    () {
      final p = _linked();
      final source = p.pages.first, view = p.pages.last;
      final cut = source.copyWith(wires: source.wires.skip(1).toList());
      final broken = p.copyWith(pages: [cut, view]);
      final removal = _compare(broken);
      final removed = removal.differences.single;
      expect(removed.code, 'connector_removed');
      expect(removed.graphicId, view.graphics.first.id);
      expect(removed.text.render('cs'), contains('-Q1'));
      expect(removal.issues.map((x) => x.code), contains('incomplete_bundle'));
      expect(view.graphics, hasLength(2));
      final reduced = removal.preview().sheet;
      expect(reduced.graphics.single, same(view.graphics.last));
      final addition = _compare(p.copyWith(pages: [source, reduced]));
      expect(addition.differences.single.code, 'connector_added');
      expect(addition.differences.single.after!.from.deviceId, 'm_Q1');
      expect(_compare(addition.preview().result).differences, isEmpty);
      final rewired = source.copyWith(
        wires: [
          for (final (i, w) in source.wires.take(3).indexed)
            w.copyWith(to: source.wires[i + 3].to),
        ],
      );
      final change = _compare(p.copyWith(pages: [rewired, reduced]));
      final changed = change.differences.single;
      expect(changed.code, 'connector_changed');
      expect(changed.before!.to.deviceId, view.devices.last.id);
      expect(changed.after!.from.deviceId, 'm_Q1');
      expect(changed.text.render('en'), contains('-K1'));
      expect(changed.text.render('en'), contains('-M1'));
      expect(_compare(change.preview().result).differences, isEmpty);
    },
  );

  test(
    'new and removed source functions never cause automatic placement or deletion',
    () {
      final p = _linked(branch: true);
      final source = p.pages.first, view = p.pages.last;
      final shorter = source.copyWith(
        devices: source.devices.take(3).toList(),
        wires: source.wires.take(6).toList(),
      );
      final removal = _compare(p.copyWith(pages: [shorter, view]));
      expect(removal.differences.map((d) => d.code), [
        'function_removed',
        'connector_removed',
      ]);
      expect(removal.differences.first.componentId, 'M2');
      final withoutBranch = removal.preview().sheet;
      expect(withoutBranch.devices, view.devices);
      final partial = withoutBranch.copyWith(
        devices: withoutBranch.devices.take(3).toList(),
      );
      final added = _compare(p.copyWith(pages: [source, partial]));
      expect(added.differences.map((d) => d.code), [
        'function_added',
        'connector_added',
      ]);
      expect(
        added.differences.first.functionId,
        source.devices.last.functionId,
      );
      expect(added.differences.last.after!.to.deviceId, 'm_M2');
      expect(added.canRefresh, isFalse);
    },
  );

  test('a changed symbol with the same mapping keeps its connections', () {
    final p = _linked();
    final source = p.pages.first, view = p.pages.last;
    final q = source.devices.first;
    final changed = source.copyWith(
      devices: [
        q.copyWith(
          symbol: (q.symbol as BuiltinSymbolSpec).copyWith(
            kind: DeviceKind.fuse3,
          ),
        ),
        ...source.devices.skip(1),
      ],
    );
    final comparison = _compare(p.copyWith(pages: [changed, view]));
    expect(comparison.differences.single.code, 'function_changed');
    expect(comparison.differences.first.deviceId, q.id);
    expect(comparison.canRefresh, isFalse);
    final after =
        _compare(
          p.copyWith(
            pages: [
              changed,
              view.copyWith(graphics: [view.graphics.last]),
            ],
          ),
        ).preview().result;
    expect(after.components, p.components);
    expect(after.pages.last.devices, view.devices);
    expect(after.pages.last.graphics, hasLength(2));
    expect(after.pages.last.graphics.first, same(view.graphics.last));
    expect(after.components[1].electrical!.functions, hasLength(1));
  });

  test('incomplete custom points never infer a pole from an article', () {
    final p = _linked(single: true);
    final source = p.pages.first, view = p.pages.last;
    final q = source.devices.first;
    final block = q.symbol as PortBlockSpec;
    final partial = block.ports.skip(1).toList();
    final broken = source.copyWith(
      devices: [
        q.copyWith(
          symbol: block.copyWith(ports: partial),
          manualPorts: ManualPorts(partial.map((p) => p.id)),
        ),
        ...source.devices.skip(1),
      ],
    );
    final project = p.copyWith(
      pages: [broken, view],
      articles: const [
        Article(
          id: 'part',
          name: 'Breaker 3P',
          specification: '3P',
          unit: QuantityUnit.piece,
        ),
      ],
      components: [
        p.components.first.copyWith(articleId: 'part'),
        ...p.components.skip(1),
      ],
    );
    requireValidProject(project);
    final comparison = _compare(project);
    expect(comparison.issues.single.code, 'ambiguous_mapping');
    expect(comparison.differences.first.code, 'function_changed');
    final refreshed = comparison.preview().result;
    expect(refreshed.pages.first, same(broken));
    expect(refreshed.pages.last.devices, view.devices);
    expect(refreshed.pages.last.graphics, hasLength(3));
    expect(refreshed.components, project.components);
    final initial = SingleLineIndex(
      project.copyWith(pages: [broken]),
    ).preview(broken.id);
    expect(initial.sheet.devices.map((d) => d.componentId), ['K1', 'M1']);
    expect(initial.issues.single.code, 'ambiguous_mapping');
  });

  test(
    'locks, revisions, document identity and deleted source are respected',
    () {
      final p = _linked();
      final source = p.pages.first, view = p.pages.last.copyWith(graphics: []);
      final before = p.copyWith(pages: [source, view]);
      final preview = _compare(before).preview();
      final commands = decodeCommands(jsonDecode(jsonEncode(preview.commands)));
      expect(commands.single, isA<RefreshLineView>());
      expect(
        () => ProjectEngine(before.copyWith(id: 'other')).execute(commands),
        failsWith('stale_projection'),
      );
      expect(
        () => ProjectEngine(before).execute([...commands, ...commands]),
        failsWith('stale_projection'),
      );
      for (final page in before.pages) {
        final locked = before.copyWith(
          pages: [
            for (final item in before.pages)
              item.copyWith(locked: item == page),
          ],
        );
        expect(
          () => ProjectEngine(locked).execute(commands),
          failsWith('locked_sheet'),
        );
        final engine = ProjectEngine(before)
          ..execute([SetSheetLocked(page.id, true)]);
        final comparison = _compare(engine.project);
        expect(comparison.canRefresh, isFalse);
        expect(comparison.preview, failsWith('locked_sheet'));
        expect(() => preview.apply(engine), failsWith('stale_revision'));
        expect(() => engine.execute(commands), failsWith('stale_revision'));
        expect(engine.undoHistory, hasLength(1));
      }
      expect(
        () => preview.apply(ProjectEngine(before.copyWith(name: 'Other'))),
        failsWith('stale_projection'),
      );
      final engine = ProjectEngine(before)..execute([DeleteSheet(source.id)]);
      expect(engine.project.pages.single.lineSourceId, source.id);
      final warning = validateProject(
        engine.project,
      ).singleWhere((d) => d.code == 'invalid_line_source');
      expect(warning.sheetId, view.id);
      expect(warning.severity, DiagnosticSeverity.warning);
      engine.execute([AddSheet(source.copyWith(id: 'replacement'))]);
      expect(
        () => SingleLineIndex(engine.project).compare(view.id),
        failsWith('invalid_line_source'),
      );
      expect(engine.project.pages.first.graphics, isEmpty);
      engine.undo();
      engine.undo();
      expect(_compare(engine.project).canRefresh, isTrue);
    },
  );

  test(
    'a locked layer protects its derived line even in a decoded command',
    () {
      final p = _linked();
      final view = p.pages.last;
      final source = p.pages.first.copyWith(wires: []);
      final before = p.copyWith(pages: [source, view]);
      final commands = _compare(before).preview().commands;
      final protected = view.copyWith(
        drawingLayers: const [
          DrawingLayer(id: 'fixed', name: 'Fixed', locked: true),
        ],
        graphics: [
          view.graphics.first.copyWith(layerId: 'fixed'),
          view.graphics.last,
        ],
      );
      final project = p.copyWith(pages: [source, protected]);
      final diff = _compare(project);
      expect(diff.canRefresh, isFalse);
      expect(diff.preview, failsWith('locked_layer'));
      final engine = ProjectEngine(project);
      expect(
        () => engine.execute(decodeCommands(jsonDecode(jsonEncode(commands)))),
        failsWith('locked_layer'),
      );
      expect(engine.undoHistory, isEmpty);
      expect(engine.project, same(project));
    },
  );

  test('a line refresh cannot delete a manual path with the same id', () {
    final p = _linked();
    final view = p.pages.last;
    final source = p.pages.first.copyWith(wires: []);
    final commands =
        _compare(p.copyWith(pages: [source, view])).preview().commands;
    final manual = view.copyWith(
      graphics: [
        view.graphics.first.copyWith(lineEnds: null),
        view.graphics.last,
      ],
    );
    final engine = ProjectEngine(p.copyWith(pages: [source, manual]));
    expect(() => engine.execute(commands), failsWith('stale_projection'));
    expect(engine.undoHistory, isEmpty);
    expect(engine.project.pages.last, same(manual));
  });

  test('a decoded refresh must refer to local reference ports', () {
    final p = _linked();
    final view = p.pages.last.copyWith(graphics: []);
    final project = p.copyWith(pages: [p.pages.first, view]);
    final preview = _compare(project).preview();
    final data = jsonDecode(jsonEncode(preview.commands)) as List;
    data.single['added'][0]['lineEnds']['from']['deviceId'] =
        p.pages.first.devices.first.id;
    final engine = ProjectEngine(project);
    expect(
      () => engine.execute(decodeCommands(data)),
      failsWith('invalid_command'),
    );
    expect(engine.undoHistory, isEmpty);
    expect(engine.project, same(project));
  });

  test('a scoped comparison yields during a scan of hundreds of sheets', () {
    final p = _linked();
    final view = p.pages.last.copyWith(graphics: []);
    final project = p.copyWith(
      pages: [
        p.pages.first,
        for (var i = 0; i < 500; i++)
          Sheet(id: 'extra_$i', number: '${i + 10}', name: 'Extra'),
        view,
      ],
    );
    final steps = LineComparison.prepare(project, view.id);
    final iterator = steps.iterator;
    for (var i = 0; i < 500; i++) {
      expect(iterator.moveNext(), isTrue);
      expect(iterator.current, isNull);
    }
    late LineComparison diff;
    while (iterator.moveNext()) {
      if (iterator.current case final ready?) diff = ready;
    }
    expect(diff.count, 2);
    final call = ProjectReadTools(
      project,
    ).callSteps('list_line_differences', {'sheetId': view.id});
    expect(call.where((step) => step == null).length, greaterThan(500));
    expect(
      diff.previewSteps().where((step) => step == null).length,
      greaterThan(500),
    );
    expect(project.pages.last.graphics, isEmpty);
  });

  test(
    'copies remap local ends without duplicating physical devices or losing the source',
    () {
      final p = _linked();
      final view = p.pages.last;
      final copy = view.copyWith(id: 'duplicate', number: '5');
      final after = replay(p, SheetTemplates.copyContents(p, view, copy));
      final duplicate = after.pages.last;
      expect(after.components, p.components);
      expect(duplicate.lineSourceId, view.lineSourceId);
      expect(_compare(after).differences, isEmpty);
      expect(duplicate.devices.first.id, isNot(view.devices.first.id));
      expect(
        duplicate.graphics.first.lineEnds!.from.deviceId,
        duplicate.devices.first.id,
      );
      expect(
        duplicate.graphics.first.lineEnds!.to.deviceId,
        duplicate.devices[1].id,
      );
      expect(duplicate.graphics.first.id, isNot(view.graphics.first.id));
      expect(buildBom(after).components, hasLength(3));
      final selection = SchematicSelection.capture(p, view, {
        view.graphics.first.id,
      });
      expect(selection.sheet.graphics.single.lineEnds, isNull);
      expect(selection.sheet.lineSourceId, isNull);
    },
  );
}

// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

const _article = Article(
  id: 'article',
  name: 'T',
  unit: QuantityUnit.piece,
  dimensionsMm: DimensionsMm(width: 5.2),
);
final _empty = TerminalStrip(
  id: 'empty',
  reference: ComponentReference(localDesignation: 'X2'),
);
EcadProject _row(List<String> labels) {
  final p = terminalProject({
    for (final (i, _) in labels.indexed) 'd$i': Vec2(200 + 100.0 * i, 300),
  });
  return p.copyWith(
    terminalStrips: [...p.terminalStrips, _empty],
    articles: [_article],
    components: [
      for (final (i, c) in p.components.indexed)
        c.copyWith(terminal: c.terminal!.copyWith(number: labels[i])),
    ],
  );
}

extension on ProjectEngine {
  TerminalStripIndex get index => TerminalStripIndex(project);
  TerminalStripLayout get row => index.layout('strip');
  List<String> get numbers => row.bodies.map((b) => b.number).toList();
  void apply(TerminalStripEdit edit) => execute(edit.commandsFor(project));
}

ProjectEngine _twoLevels() {
  final engine = ProjectEngine(_row(['7']));
  engine.apply(engine.index.addLevel('component_d0', 2));
  final upper = engine.row.levels.last;
  engine.execute([
    AddDevice(
      'sheet',
      Device(
        id: 'upper',
        componentId: 'component_d0',
        functionId: upper.function.id,
        position: const Vec2(500, 300),
        symbol: TerminalSymbolSpec(
          terminalId: upper.node.id,
          sides: const {PortSide.top, PortSide.bottom},
        ),
      ),
    ),
  ]);
  return engine;
}

void main() {
  test(
    'copying a wired level without its main symbol keeps one installed body',
    () {
      final base = _twoLevels().project;
      final sheet = base.pages.single;
      final part = base.components.single;
      final source = base.copyWith(
        components: [
          part.copyWith(
            articleId: _article.id,
            terminal: part.terminal!.copyWith(
              installedReserve: true,
              order: 30,
            ),
          ),
        ],
        pages: [
          sheet.copyWith(devices: [sheet.devices.first]),
          Sheet(
            id: 'second',
            name: 'Upper',
            number: '2',
            devices: [sheet.devices.last],
          ),
        ],
      );
      requireValidProject(source);
      final upper = source.pages.last;
      expect(
        ProjectResolver(source).mainOccurrence(part.id)!.sheet.id,
        sheet.id,
      );
      final selection = SchematicSelection.capture(source, upper, {'upper'});
      final target = terminalProject({});
      final page = target.pages.single;
      final template = SheetTemplates.capture(source, upper, 'Upper');
      final copied = ProjectEngine(target)..execute(
        SheetTemplates.copyContents(
          target,
          template.sheet,
          Sheet(id: 'copy', name: 'Copy', number: '2'),
          origin: template.content,
          sameDocument: false,
        ),
      );
      for (final p in [
        selection.prepareCopy(target, page, sameDocument: false).preview,
        selection.prepareBlock(target, page, sameDocument: false).preview,
        copied.project,
      ]) {
        final row = TerminalStripIndex(p).layouts.single;
        expect(row.bodies.single.assignment.order, 30);
        expect(row.reserves, 1);
        expect(row.knownWidthMm, 5.2);
        expect(
          row.levels.last.occurrences.single.device.mode,
          OccurrenceMode.wiring,
        );
        expect(buildBom(p).articles.single.installed.knownBaseUnits, 1);
      }
      final reference = upper.copyWith(
        devices: [
          upper.devices.single.copyWith(mode: OccurrenceMode.reference),
        ],
      );
      final ref = source.copyWith(pages: [source.pages.first, reference]);
      final aux =
          SchematicSelection.capture(ref, reference, {
            'upper',
          }).data.components.single;
      expect(aux.auxiliaryOnly, isTrue);
      expect(aux.articleId, isNull);
    },
  );

  final lockedSheet = throwsA(
    isA<EcadException>().having((e) => e.code, 'code', 'locked_sheet'),
  );
  test(
    'visible mounting labels protect terminal numbers on locked cabinet sheets',
    () {
      final source = _twoLevels().project;
      final part = source.components.single;
      final cabinet = Sheet(
        id: 'cabinet',
        name: 'Mounting',
        number: '2',
        locked: true,
        type: SheetType.cabinetLayout,
        mountingView: const MountingView(
          layoutId: 'rail',
          viewport: RectUnits(x: 0, y: 0, width: 800, height: 650),
        ),
      );
      final p = source.copyWith(
        pages: [...source.pages, cabinet],
        components: [
          part.copyWith(
            mountingSizeOverrideMm: const DimensionsMm(width: 6, height: 20),
          ),
        ],
        mountingLayouts: [
          MountingLayout(
            id: 'rail',
            name: 'Rail',
            widthMm: 160,
            heightMm: 150,
            placements: [
              MountingPlacement(
                id: 'mounted',
                componentId: part.id,
                centerMm: const Vec2(25, 30),
              ),
            ],
          ),
        ],
      );
      final e = ProjectEngine(p);
      expect(() => e.index.renumber('strip'), lockedSheet);
      expect(() => e.index.updateBody(part.id, stripId: 'empty'), lockedSheet);
      expect(e.canUndo, isFalse);
      e.apply(
        e.index.changeLevel(part.id, part.electrical!.functions.last.id, 3),
      );
      expect(e.row.levels.last.key, '7@3');
    },
  );

  test(
    'locked continuation labels protect a remote terminal only when the rendered text changes',
    () {
      final source = _twoLevels().project;
      final part = source.components.single;
      final f = part.electrical!.functions.last;
      const target = ContinuationMarker(
        id: 'target',
        linkId: 'line',
        position: Vec2(500, 150),
        direction: PortSide.bottom,
      );
      final page = source.pages.single.copyWith(
        continuations: [target],
        wires: [
          Wire(
            id: 'w',
            from: const ContinuationRef(markerId: 'target'),
            to: const TerminalRef(deviceId: 'upper', portId: 'top'),
          ),
        ],
      );
      for (final format in ['{device}', '{device.short}', '{page}']) {
        final marker = ContinuationMarker(
          id: 'remote',
          linkId: 'line',
          position: const Vec2(220, 170),
          direction: PortSide.bottom,
          referenceFormat: format,
        );
        final p = source.copyWith(
          continuationLinks: const [ContinuationLink(id: 'line', label: 'S1')],
          pages: [
            page,
            Sheet(
              id: 'other',
              name: 'Other',
              number: '2',
              locked: true,
              continuations: [marker],
            ),
          ],
        );
        final e = ProjectEngine(p);
        if (format == '{page}') {
          e.apply(e.index.changeLevel(part.id, f.id, 3));
          expect(e.row.levels.last.key, '7@3');
        } else {
          expect(() => e.index.changeLevel(part.id, f.id, 3), lockedSheet);
          expect(() => e.index.renumber('strip'), lockedSheet);
          expect(e.project, same(p));
        }
      }
    },
  );

  test(
    'renumbering fixes a new body between ordered neighbours before labels change',
    () {
      final p = _row(['20', '10', '15', 'N']);
      final order = [100, 200, null, 300];
      final e = ProjectEngine(
        p.copyWith(
          components: [
            for (final (i, c) in p.components.indexed)
              c.copyWith(terminal: c.terminal!.copyWith(order: order[i])),
          ],
        ),
      );
      final ids = e.row.bodies.map((b) => b.id).toList();
      expect(e.numbers, ['20', '10', '15', 'N']);
      e.apply(e.index.renumber('strip'));
      expect(e.row.bodies.map((b) => b.id), ids);
      expect(e.numbers, ['1', '2', '3', 'N']);
      expect(e.row.bodies.map((b) => b.assignment.order), [100, 200, 250, 300]);
    },
  );

  test(
    'a large strip is arranged atomically and stale replay cannot reorder it',
    () {
      final base = _row(['1']);
      final e = ProjectEngine(base);
      e.apply(
        e.index.addReserves(
          'strip',
          count: TerminalAssignment.maxInstalledReserves,
        ),
      );
      expect(
        () => e.index.addReserves('strip', count: 1),
        throwsA(isA<EcadException>()),
      );
      expect(
        () => e.index.updateBody('component_d0', installedReserve: true),
        throwsA(isA<EcadException>()),
      );
      final previous = e.project;
      final row = e.row;
      final move = e.index.moveBefore(row.bodies.last.id, row.bodies.first.id);
      expect(move.positions, hasLength(ProjectLimits.maxCommands + 1));
      final command = EcadCommand.fromJson(
        jsonDecode(jsonEncode(move.commandsFor(previous).single.toJson())),
      );
      e.execute([command]);
      expect(e.row.bodies.first.id, row.bodies.last.id);
      final moved = e.project;
      expect(() => e.execute([command]), throwsA(isA<EcadException>()));
      expect(e.project, same(moved));
      e.apply(e.index.renumber('strip'));
      expect(e.row.bodies.first.number, '1');
      e.undo();
      expect(e.project.sameContent(moved), isTrue);
      e.undo();
      expect(e.project.sameContent(previous), isTrue);
    },
  );

  test(
    'bulk changes reject a repeated ID or a terminal from another strip',
    () {
      final p = _row(['1', '2']);
      final e = ProjectEngine(p);
      final position = (
        componentId: p.components.first.id,
        number: '4',
        order: 10,
      );
      for (final stripId in ['strip', 'empty']) {
        final command = ArrangeTerminals(
          projectId: p.id,
          baseRevision: p.revision,
          stripId: stripId,
          assignments: [position, if (stripId == 'strip') position],
        );
        expect(() => e.execute([command]), throwsA(isA<EcadException>()));
        expect(e.project, same(p));
      }
    },
  );

  test(
    'manual rows insert a number before its first peer and a new prefix last',
    () {
      final p = _row(['N2', 'PE', '2', '3', '1', 'N1', 'F1']);
      final order = [4, 1, 2, 3, null, null, null];
      final e = ProjectEngine(
        p.copyWith(
          components: [
            for (final (i, c) in p.components.indexed)
              c.copyWith(terminal: c.terminal!.copyWith(order: order[i])),
          ],
        ),
      );
      expect(e.numbers, ['PE', '1', '2', '3', 'N1', 'N2', 'F1']);
      e.apply(e.index.moveBefore('component_d2', null));
      expect(e.numbers, ['PE', '1', '3', 'N1', 'N2', 'F1', '2']);
      expect(e.row.bodies.every((b) => b.assignment.order != null), isTrue);
    },
  );

  test(
    'renumbering skips literal level keys, text and zero-padded designations',
    () {
      final e = ProjectEngine(_row(['7', '1@2', '02', 'PE']));
      e.apply(e.index.addLevel('component_d0', 2));
      e.apply(e.index.renumber('strip'));
      expect(e.project.components.map((c) => c.terminal!.number), [
        '2',
        '1@2',
        '02',
        'PE',
      ]);
      final body = e.index.body('component_d0');
      expect(body.levels.last.key, '2@2');
      expect(
        LocalDesignationSequence(
          e.project,
        ).takeTerminal(e.row.strip, preferred: '2@2'),
        isNot('2@2'),
      );
      expect(e.index.renumber('strip').commandsFor(e.project), isEmpty);
    },
  );

  test(
    'adding and removing a level changes neither wiring nor the selected article',
    () {
      final p = terminalProject(const {
        'a': Vec2(300, 120),
        'b': Vec2(300, 300),
      });
      final first = p.components.first.copyWith(articleId: _article.id);
      final second = p.components.last.copyWith(
        mountingSizeOverrideMm: const DimensionsMm(width: 6.3),
      );
      final e = ProjectEngine(
        p.copyWith(articles: [_article], components: [first, second]),
      );
      final wires =
          ConnectivityIndex.build(
            e.project,
          ).wires.map((w) => w.toJson()).toList();
      e.apply(e.index.addLevel(first.id, 2));
      expect(e.row.bodies.first.article?.id, _article.id);
      expect(e.row.bodies.last.article, isNull);
      expect(e.row.knownWidthMm, 11.5);
      expect(e.row.unknownWidths, 0);
      final upper = e.row.bodies.first.levels.last;
      expect(upper.wireEnds, 0);
      expect(e.row.bodies.first.levels.first.wireEnds, 1);
      expect(
        e.index
            .changeLevel(first.id, upper.function.id, 2)
            .commandsFor(e.project),
        isEmpty,
      );
      e.apply(e.index.changeLevel(first.id, upper.function.id, 3));
      expect(e.row.bodies.first.levels.last.key, '1@3');
      expect(e.row.bodies.first.levels.last.node.id, upper.node.id);
      e.apply(e.index.removeLevel(first.id, upper.function.id));
      expect(
        ConnectivityIndex.build(e.project).wires.map((w) => w.toJson()),
        wires,
      );
    },
  );

  test(
    'a renamed strip keeps the physical order and reserve flags on each member',
    () {
      final e = ProjectEngine(_row(['1', '2']));
      e.apply(e.index.moveBefore('component_d1', 'component_d0'));
      e.apply(e.index.updateBody('component_d0', installedReserve: true));
      final before = e.project;
      e.execute([
        UpdateTerminalStrip(
          e.row.strip.copyWith(
            reference: ComponentReference(localDesignation: 'X9'),
          ),
        ),
      ]);
      expect(e.numbers, ['2', '1']);
      expect(e.row.bodies.last.assignment.installedReserve, isTrue);
      expect(e.row.summary['designation'], '-X9');
      expect(
        () => e.execute([
          UpdateTerminalStrip(
            e.row.strip.copyWith(reference: _empty.reference),
          ),
        ]),
        throwsA(isA<EcadException>()),
      );
      e.undo();
      expect(e.project.sameContent(before), isTrue);
    },
  );

  test(
    'a purchase spare cannot own electrical levels, and overflow leaves no partial batch',
    () {
      final p = _row(['9' * 64]);
      final e = ProjectEngine(p);
      expect(
        () => e.index.addReserves('strip', count: 2),
        throwsA(isA<EcadException>()),
      );
      expect(
        () => e.execute([
          UpdateComponent(
            p.components.single.copyWith(usage: ComponentUsage.spare),
          ),
        ]),
        throwsA(isA<EcadException>()),
      );
      expect(e.project, same(p));
      expect(e.canUndo, isFalse);
    },
  );

  test(
    'paged reads join levels to their body, position and node without writing',
    () {
      final e = _twoLevels();
      e.apply(e.index.addReserves('strip', count: 1));
      e.apply(e.index.moveBefore(e.row.bodies.last.id, e.row.bodies.first.id));
      final p = e.project;
      final tools = ProjectReadTools(p);
      final reserve =
          (tools.call('list_terminal_levels', {'limit': 1})['items'] as List)
              .single;
      expect(reserve['installedReserve'], isTrue);
      final upper =
          (tools.call('list_terminal_levels', {'offset': 2})['items'] as List)
              .single;
      expect(upper['key'], '7@2');
      expect(upper['terminalId'], e.row.levels.last.node.id);
      expect(upper['position'], 2);
      final args = {'componentId': 'component_d0'};
      final functions = tools.call('list_functions', args)['items'] as List;
      expect(functions.map((r) => r['terminalLevel']), [1, 2]);
      final c = (tools.call('list_components', args)['items'] as List).single;
      expect(c['order'], upper['order']);
      expect(c['installedReserve'], isFalse);
      expect(e.project, same(p));
    },
  );

  test(
    'two isolated levels share one body and have independent printed addresses',
    () {
      final engine = _twoLevels();
      final p = engine.project;
      final resolver = ProjectResolver(p);
      expect(engine.row.levels.map((t) => t.key), ['7', '7@2']);
      expect(buildBom(p).components, hasLength(1));
      expect(
        p.components.single.electrical!.functions.first.toJson(),
        isNot(contains('terminalLevel')),
      );
      final graph = ConnectivityIndex.build(p);
      final a = resolver.endpointByDesignation('sheet', '-X1:7:1');
      final b = resolver.endpointByDesignation('sheet', '-X1:7@2:1');
      expect(resolver.endpointByDesignation('sheet', 'x001:7@2:1'), b);
      expect(
        () => resolver.endpointByDesignation('sheet', 'x001:07@2:1'),
        throwsA(isA<EcadException>()),
      );
      expect(designationKey('+CAB01-X1:PIN-01'), '+cab01-x1:pin-01');
      expect(
        graph.connected(graph.portNodes[a]!, graph.portNodes[b]!),
        isFalse,
      );
      expect(
        graph.connected(
          graph.portNodes[b]!,
          graph.portNodes[resolver.endpointByDesignation(
            'sheet',
            '-X1:7@2:2',
          )]!,
        ),
        isTrue,
      );
      final oldId = engine.row.levels.last.node.id;
      engine.apply(
        engine.index.updateBody('component_d0', number: '9', stripId: 'empty'),
      );
      expect(engine.row.bodies, isEmpty);
      expect(engine.index.layout('empty').levels.map((t) => t.key), [
        '9',
        '9@2',
      ]);
      expect(
        ProjectResolver(
          engine.project,
        ).endpointByDesignation('sheet', '-X2:9@2:1'),
        b,
      );
      expect(engine.index.layout('empty').levels.last.node.id, oldId);
      engine.undo();
      expect(engine.project.sameContent(p), isTrue);
      engine.redo();
      expect(engine.index.layout('empty').levels.last.node.id, oldId);
    },
  );

  test(
    'the labels on different levels cannot collide with literal terminal text',
    () {
      final e = ProjectEngine(_row(['1', '1@2']));
      expect(e.row.levels.last.function.level, 1);
      expect(
        () => e.index.addLevel('component_d0', 2),
        throwsA(isA<EcadException>()),
      );
      expect(e.canUndo, isFalse);
    },
  );

  test(
    'upper-only bodies expose gaps without adding a missing physical node',
    () {
      final engine = ProjectEngine(_row(['1']));
      final original = engine.project;
      final c = original.components.single;
      final f = c.electrical!.functions.single;
      engine.execute([UpdateComponent(c.withTerminalLevel(f.id, 3))]);
      expect(engine.row.levels.single.key, '1@3');
      expect(engine.project.sameContent(original), isFalse);
      expect(
        validateProject(engine.project).map((d) => d.code),
        contains('missing_terminal_level'),
      );
      expect(
        () => engine.index.addLevel(c.id, 3),
        throwsA(isA<EcadException>()),
      );
      for (final level in [0, 10]) {
        expect(
          () => engine.index.addLevel(c.id, level),
          throwsA(isA<EcadException>()),
        );
      }
      engine.apply(engine.index.addLevel(c.id, 1));
      final first = engine.row.levels.first.function;
      expect(first.level, 1);
      expect(
        () => engine.index.removeLevel(c.id, f.id),
        throwsA(isA<EcadException>()),
      );
      engine.apply(engine.index.removeLevel(c.id, first.id));
      expect(engine.row.levels.single.function.id, f.id);
      expect(
        () => engine.index.removeLevel(c.id, f.id),
        throwsA(isA<EcadException>()),
      );
      engine.undo();
      final model = engine.project.components.single.electrical!;
      final shared = model.copyWith(
        functions: [f, first.copyWith(terminalIds: f.terminalIds)],
      );
      expect(
        () => engine.execute([UpdateComponent(c.copyWith(electrical: shared))]),
        throwsA(isA<EcadException>()),
      );
    },
  );

  test(
    'natural numbering, sparse moves and edits keep all levels together',
    () {
      final engine = ProjectEngine(_row(['1', 'PE', '10', '2']));
      expect(engine.numbers, ['1', '2', '10', 'PE']);
      engine.apply(engine.index.addLevel('component_d2', 2));
      final initial = engine.project;
      final first = engine.index.moveBefore('component_d2', 'component_d3');
      engine.apply(first);
      expect(engine.numbers, ['1', '10', '2', 'PE']);
      expect(engine.row.levels.map((t) => t.key), [
        '1',
        '10',
        '10@2',
        '2',
        'PE',
      ]);
      expect(engine.project.sameContent(initial), isFalse);
      expect(
        () => first.commandsFor(engine.project),
        throwsA(isA<EcadException>()),
      );
      final second = engine.index.moveBefore('component_d3', 'component_d0');
      expect(second.positions, hasLength(1));
      engine.apply(second);
      expect(engine.numbers, ['2', '1', '10', 'PE']);
      final previous = engine.project;
      engine.apply(engine.index.renumber('strip'));
      expect(engine.numbers, ['1', '2', '3', 'PE']);
      expect(engine.row.levels.last.key, 'PE');
      expect(engine.row.levels.elementAt(3).key, '3@2');
      expect(
        engine.index.renumber('strip').commandsFor(engine.project),
        isEmpty,
      );
      expect(
        engine.index
            .moveBefore('component_d1', null)
            .commandsFor(engine.project),
        isEmpty,
      );
      engine.undo();
      expect(engine.project.sameContent(previous), isTrue);
      engine.redo();
      expect(engine.numbers, ['1', '2', '3', 'PE']);
      engine.apply(engine.index.addReserves('strip', count: 1));
      expect(engine.numbers, ['1', '2', '3', '4', 'PE']);
      final newBody = engine.row.bodies[3];
      engine.apply(engine.index.updateBody(newBody.id, stripId: 'empty'));
      expect(
        () => engine.index.moveBefore('component_d1', newBody.id),
        throwsA(isA<EcadException>()),
      );
    },
  );

  test(
    'a dense order is spread once and duplicate positions fail atomically',
    () {
      final p = _row(['1', '2', '3']);
      final parts = [
        for (final (i, c) in p.components.indexed)
          c.copyWith(terminal: c.terminal!.copyWith(order: i + 1)),
      ];
      final e = ProjectEngine(p.copyWith(components: parts));
      final before = e.project;
      expect(
        () => e.execute([
          UpdateComponent(
            parts.last.copyWith(
              terminal: parts.last.terminal!.copyWith(order: 2),
            ),
          ),
        ]),
        throwsA(isA<EcadException>()),
      );
      expect(e.project, same(before));
      e.apply(e.index.moveBefore(parts.last.id, parts.first.id));
      expect(e.numbers, ['3', '1', '2']);
      expect(e.row.bodies.every((b) => b.assignment.order! > 3), isTrue);
      e.undo();
      expect(e.project.sameContent(before), isTrue);
    },
  );

  test(
    'installed reserves start after the maximum, consume width once and stay in the BOM',
    () {
      final p = _row(['1', 'PE', '8']);
      final e = ProjectEngine(p);
      expect(e.index.layout('empty').summary['bodies'], 0);
      for (final count in [0, 1001]) {
        expect(
          () => e.index.addReserves('strip', count: count),
          throwsA(isA<EcadException>()),
        );
      }
      e.apply(e.index.addReserves('strip', count: 2, articleId: 'article'));
      expect(e.numbers, ['1', '8', '9', '10', 'PE']);
      final added = e.row.bodies[2];
      expect(added.component.usage, ComponentUsage.installed);
      expect(added.assignment.installedReserve, isTrue);
      expect(added.levels.single.contacts, isEmpty);
      expect(e.row.reserves, 2);
      expect(e.row.knownWidthMm, 10.4);
      expect(e.row.unknownWidths, 3);
      expect(e.project.pages.single.devices, hasLength(3));
      expect(buildBom(e.project).components, hasLength(5));
      e.undo();
      expect(e.project.sameContent(p), isTrue);
      e.redo();
      e.apply(e.index.addLevel(added.id, 2));
      expect(e.row.knownWidthMm, 10.4);
      expect(e.row.reserves, 2);
      e.apply(e.index.addReserves('empty', count: 1));
      expect(e.index.layout('empty').bodies.single.number, '1');
      final saved = EcadProject.fromJson(jsonDecode(jsonEncode(e.project)));
      expect(saved.sameContent(e.project), isTrue);
      expect(
        TerminalStripIndex(saved).layout('strip').rows.toList(),
        e.row.rows.toList(),
      );
    },
  );

  test(
    'automatic conductors count by point, excluding references and drafts',
    () {
      final p = terminalProject(const {
        'a': Vec2(300, 120),
        'b': Vec2(300, 300),
        'c': Vec2(300, 500),
      });
      final sheet = p.pages.single;
      final ref = sheet.devices[1].copyWith(
        id: 'ref',
        mode: OccurrenceMode.reference,
        position: const Vec2(700, 300),
      );
      final e = ProjectEngine(p)..execute([AddDevice(sheet.id, ref)]);
      final tier = e.row.bodies[1].levels.single;
      expect(tier.occurrences, hasLength(2));
      expect(tier.contacts.map((c) => c.wireEnds), [1, 1]);
      expect(e.row.summary['occupied'], 4);
      expect(e.row.summary['contacts'], 6);
      e.apply(e.index.updateBody('component_b', installedReserve: true));
      expect(
        validateProject(
          e.project,
        ).where((d) => d.code == 'connected_terminal_reserve'),
        hasLength(1),
      );
      final draft = e.project.copyWith(
        pages: [sheet.copyWith(profileId: 'draft')],
        sheetProfiles: [
          const SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
      );
      requireValidProject(draft);
      expect(TerminalStripIndex(draft).layouts.single.summary['wireEnds'], 0);
      expect(
        TerminalStripIndex(
          draft,
        ).layouts.single.levels.every((t) => t.occurrences.isEmpty),
        isTrue,
      );
    },
  );

  test(
    'unwired is not a reserve and a connected reserve is never inferred',
    () {
      final e = ProjectEngine(_row(['1']));
      final p = e.project;
      expect(e.row.reserves, 0);
      expect(
        validateProject(p).map((d) => d.code),
        contains('unconnected_port'),
      );
      e.apply(e.index.updateBody('component_d0', installedReserve: true));
      expect(e.project.sameContent(p), isFalse);
      expect(
        validateProject(e.project).map((d) => d.code),
        isNot(contains('unconnected_port')),
      );
      e.undo();
      expect(e.row.reserves, 0);
    },
  );

  test('a locked upper occurrence protects its number and level', () {
    final p = _twoLevels().project;
    final locked = p.copyWith(pages: [p.pages.single.copyWith(locked: true)]);
    final e = ProjectEngine(locked);
    expect(() => e.index.renumber('strip'), throwsA(isA<EcadException>()));
    final c = p.components.single;
    expect(
      () => e.execute([
        UpdateComponent(
          c.withTerminalLevel(c.electrical!.functions.last.id, 3),
        ),
      ]),
      throwsA(isA<EcadException>()),
    );
    expect(e.project, same(locked));
  });

  test(
    'copy, reusable block and sheet template keep levels, reserve and position with fresh IDs',
    () {
      final e = _twoLevels();
      final original = e.project.components.single;
      e.execute([
        UpdateComponent(
          original.copyWith(
            terminal: original.terminal!.copyWith(
              order: 50,
              installedReserve: true,
            ),
          ),
        ),
      ]);
      final p = e.project;
      final sheet = p.pages.single;
      final target = _row([]);
      final page = target.pages.single;
      final selection = SchematicSelection.capture(p, sheet, {'d0', 'upper'});
      final template = SheetTemplates.capture(p, sheet, 'Row');
      final restored = SheetTemplate.fromJson(
        jsonDecode(jsonEncode(template.toJson())),
      );
      final copied = ProjectEngine(target)..execute(
        SheetTemplates.copyContents(
          target,
          restored.content.pages.single,
          Sheet(id: 'second', name: 'Copy', number: '2'),
          origin: restored.content,
          sameDocument: false,
        ),
      );
      for (final next in [
        selection.prepareCopy(target, page, sameDocument: false).preview,
        selection.prepareBlock(target, page, sameDocument: false).preview,
        copied.project,
      ]) {
        requireValidProject(next);
        final body = TerminalStripIndex(next).layout('strip').bodies.single;
        expect(body.assignment.order, 50);
        expect(body.assignment.installedReserve, isTrue);
        expect(body.levels.map((l) => l.key), ['7', '7@2']);
        expect(body.id, isNot(original.id));
        for (final tier in body.levels) {
          expect(tier.occurrences.single.device.functionId, tier.function.id);
          expect(
            tier.node.id,
            isNot(e.row.levels.elementAt(tier.function.level - 1).node.id),
          );
        }
      }
      final inPlace =
          selection
              .prepareBlock(p, sheet, sameDocument: true)
              .preview
              .components
              .single;
      expect(inPlace.terminal!.order, isNull);
      expect(inPlace.terminal!.number, isNot('7'));
    },
  );
}

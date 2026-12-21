// SPDX-License-Identifier: GPL-3.0-or-later
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../packages/ecad_core/test/block_command_fixture.dart';
import '../packages/ecad_core/test/contact_image_fixture.dart' as relay;
import '../packages/ecad_core/test/single_line_fixture.dart';
import '../packages/ecad_core/test/support.dart';
import 'block_print_fixture.dart';

EcadProject _withBlocks(EcadProject source, EcadProject blocks) {
  final linked = blocks.pages.last;
  final parts = linked.devices.map((d) => d.componentId).toSet();
  return source.copyWith(
    pages: [...source.pages, linked],
    components: [
      ...source.components,
      ...blocks.components.where((c) => parts.contains(c.id)),
    ],
    articles: blocks.articles,
    blockDefinitions: blocks.blockDefinitions,
  );
}

Iterable<(EcadProject, List<EcadCommand>)> _scenarios(EcadProject base) sync* {
  final parts = blockCommandSamples(base);
  T one<T>() => parts.whereType<T>().single;
  final linked = base.pages.last, b = linked.blocks.first;
  final label = linked.graphics.first;
  final symbol = one<InstallSymbol>().symbol.copyWith(library: 'Motors');
  final layout = MountingLayout(
    id: 'panel-extra',
    name: 'Extra',
    widthMm: 200,
    heightMm: 200,
  );
  const link = ContinuationLink(id: 'aux-link', label: 'Auxiliary');
  final marker = ContinuationMarker(
    id: 'extra-marker',
    linkId: link.id,
    position: const Vec2(800, 500),
  );
  final part = one<AddArticle>();
  final d = createBuiltinComponent(
    componentId: 'aux',
    deviceId: 'aux-device',
    kind: DeviceKind.fuse,
    designation: '-F990',
    position: const Vec2(200, 510),
  );
  final wire = base.pages.first.wires.first;
  final id = base.pages.first.id;
  for (final batch in <List<EcadCommand>>[
    [one<DefineSheetProfile>(), one<AssignSheetProfile>()],
    [one<DefineSheetProfile>(), one<DeleteSheetProfile>()],
    [one<AddSheetTemplate>(), one<DeleteSheetTemplate>()],
    [
      one<AddFrameTemplate>(),
      one<UpdateFrameTemplate>(),
      one<DeleteFrameTemplate>(),
    ],
    [one<AddHarness>(), one<UpdateHarness>()],
    [one<AddHarness>(), one<DeleteHarness>()],
    [one<AddTerminalStrip>(), one<UpdateTerminalStrip>()],
    [part, DeleteArticle(part.article.id)],
    [AddMountingLayout(layout), DeleteMountingLayout(layout.id)],
    [const AddContinuationLink(link), AddContinuationMarker(linked.id, marker)],
    [const AddContinuationLink(link), DeleteContinuationLink(link.id)],
    [AddComponent(d.component), AddDevice(linked.id, d.device)],
    [AddComponent(d.component), DeleteComponent(d.component.id)],
    [DetachBlock(linked.id, b.id), LinkBlock(linked.id, b)],
    [DeleteBlock(base.blockDefinitions.single.variantId, detach: true)],
    [UpdateGraphic(linked.id, label.copyWith(opacity: 0))],
    [
      UpdateGraphics(linked.id, [label.copyWith(text: 'Local')]),
    ],
    [
      MoveGraphics(linked.id, {label.id: const Vec2(350, 400)}),
    ],
    [
      DeleteGraphics(linked.id, {label.id}),
    ],
    [
      one<AddConnectionCorner>(),
      one<UpdateConnectionCorner>(),
      one<DeleteConnectionCorner>(),
    ],
    [
      InstallSymbol(symbol),
      one<MoveSymbolLibrary>(),
      one<MoveSymbol>(),
      one<RemoveSymbol>(),
    ],
    [
      InstallSymbol(symbol),
      ReplaceSymbols(
        linked.id,
        [linked.devices.first.id],
        DeviceKind.coil,
        snapshot: symbol,
      ),
    ],
    [DeleteWire(id, wire.id), AddWire(id, wire)],
    [DeleteWire(id, wire.id), Connect(id, from: wire.from, to: wire.to)],
    [DeviceNumbering(base).preview(start: 50).command],
  ]) {
    yield (base, batch);
  }
  final numbers = ProjectEngine(base)..execute([one<RenumberWires>()]);
  for (final command in [
    one<SetWireNumberVisibility>(),
    one<MoveWireNumber>(),
    one<ClearWireNumbers>(),
  ]) {
    yield (numbers.project, [command]);
  }
  final cutNumbers =
      WireNumberTransfer.capture(numbers.project, {
        wire.from.ownerId,
        wire.to.ownerId,
      }, 'move')!;
  numbers.execute([DeleteWire(id, wire.id)], cutNumbers: cutNumbers);
  yield (numbers.project, [one<EndWireMove>()]);
  yield (
    base,
    [
      one<NumberPastedWires>(),
      DeleteWire(id, wire.id),
      Connect(id, from: wire.from, to: wire.to),
    ],
  );
  final plain = placedCommandBlocks();
  yield (
    plain,
    [SaveBlock(plain.pages.last.id, plain.pages.last.blocks.first.id)],
  );
  final plugs = _withBlocks(contactProject(), base);
  yield (
    plugs,
    [const PairConnectors(ConnectorPair('M', 'F')), const UnpairConnector('M')],
  );
  const start = TerminalRef(deviceId: 'a', portId: 'bottom');
  const end = TerminalRef(deviceId: 'b', portId: 'top');
  final row = terminalProject(
    const {'a': Vec2(200, 100), 'b': Vec2(200, 500), 'c': Vec2(420, 100)},
    wires: [Wire(id: 'run', from: start, to: end)],
  );
  const at = Vec2(200, 300);
  final fuse = syntheticDevice(
    id: 'f',
    kind: DeviceKind.fuse,
    position: const Vec2(510, 300),
  );
  final circuit = _withBlocks(
    row.copyWith(
      pages: [
        row.pages.single.copyWith(
          structure: StructureContext(locationPath: ['A']),
          devices: [...row.pages.single.devices, fuse],
        ),
      ],
      components: [...row.components, syntheticComponent(fuse)],
    ),
    base,
  );
  yield (circuit, [one<RenameStructureBranch>()]);
  yield (
    circuit,
    [
      one<MoveStructureBranch>(),
      ApplyStructureSuggestions(circuit.pages.first.id),
    ],
  );
  yield (
    base,
    [one<SetPropertyBook>(), one<WriteProperty>(), one<SetCaptionOverride>()],
  );
  BridgeEnd pin(int i) => BridgeEnd(
    row.components[i].id,
    row.components[i].electrical!.terminals.first.id,
  );
  final first = TerminalBridge(pin(0), pin(1)),
      second = TerminalBridge(pin(1), pin(2));
  yield (circuit, [AddTerminalBridge(first), RemoveTerminalBridge(first)]);
  yield (
    circuit,
    [
      AddTerminalBridge(first),
      AddTerminalBridge(second),
      BypassBridgeMember(pin(1)),
    ],
  );
  yield (
    circuit,
    [
      ArrangeTerminals(
        projectId: circuit.id,
        baseRevision: circuit.revision,
        stripId: 'strip',
        assignments: [
          for (final (i, c) in row.components.indexed)
            (componentId: c.id, number: '${10 + i}', order: i + 1),
        ],
      ),
    ],
  );
  final cut = syntheticDevice(id: 'cut', kind: DeviceKind.fuse, position: at);
  yield (
    circuit,
    [
      AddComponent(syntheticComponent(cut)),
      InsertIntoWire('sheet', from: start, to: end, device: cut),
    ],
  );
  yield (
    circuit,
    [MoveIntoWire(WireInsertion.moveTarget(circuit, 'sheet', 'f', at)!)],
  );
  yield (
    circuit,
    JunctionPlacement(
      circuit,
      'sheet',
      const ConnectionCorner(id: 'node', position: at, kind: JunctionKind.tee),
    ).choices(),
  );
  final contact = relay.contactProject();
  final recipient = Component(
    id: 'recipient',
    designation: '-K999',
    electrical: ElectricalModel(
      terminals: const [
        ComponentTerminal(id: 'p', designation: '13'),
        ComponentTerminal(id: 'q', designation: '14'),
      ],
    ),
  );
  final transfer = _withBlocks(
    contact.copyWith(components: [...contact.components, recipient]),
    base,
  );
  yield (
    transfer,
    [
      TransferFunction(
        transfer.id,
        transfer.revision,
        'relay',
        functionId: 'open',
        targetId: 'recipient',
        terminals: {'open_in': 'p', 'open_out': 'q'},
      ),
    ],
  );
  final feeder = feederViews(single: false);
  final views = SingleLineIndex(feeder).preview('m').result;
  final view = views.pages.last;
  final outdated = _withBlocks(
    views.copyWith(
      pages: [
        views.pages.first,
        view.copyWith(graphics: view.graphics.skip(1).toList()),
      ],
    ),
    base,
  );
  yield (
    outdated,
    SingleLineIndex(outdated).compare(view.id).preview().commands,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('generated command sequences agree with the fields in actual SVG', () {
    final base = placedCommandBlocks(printed: true);
    final types = <String>{}, accepted = <String>{};
    for (final seed in [8831, 42589]) {
      final random = Random(seed);
      final engine = ProjectEngine(base);
      final order = List.generate(blockCommandSamples(base).length, (i) => i)
        ..shuffle(random);
      for (final i in order) {
        final page = engine.project.pages.last;
        final b = page.blocks[random.nextInt(page.blocks.length)];
        final label = page.graphics.firstWhere((g) => g.id == b.ids['label']);
        final mutations = <EcadCommand>[
          UpdateBlock([b.id], values: {'V': '${10 + random.nextInt(220)}'}),
          UpdateBlock(
            [b.id],
            values: {'PART': random.nextBool() ? 'partA' : 'partB'},
          ),
          UpdateBlock([b.id], values: {'SIGNAL': 'S${random.nextInt(18)}'}),
          UpdateGraphic(
            page.id,
            label.copyWith(opacity: label.opacity == 0 ? 1 : 0),
          ),
          UpdateGraphic(
            page.id,
            label.copyWith(text: 'Local ${random.nextInt(100)}'),
          ),
          if (b.textStates['label'] != null)
            UpdateBlock([b.id], restoreText: {'label'}),
        ];
        applyWithSvgCheck(engine, [
          mutations[random.nextInt(mutations.length)],
        ]);
        final before = engine.project;
        final sample = blockCommandSamples(before)[i];
        final json = jsonDecode(jsonEncode(sample)) as Map<String, dynamic>;
        final type = json['type'] as String;
        types.add(type);
        final command = EcadCommand.fromJson(json);
        try {
          applyWithSvgCheck(engine, [command]);
          accepted.add(type);
        } on EcadException catch (error) {
          expect(engine.project, same(before), reason: '$type $error');
          continue;
        }
        if (identical(engine.project, before)) continue;
        checkPrintedFields(
          engine,
          (approve) => engine.undo(confirmBlockText: approve),
        );
        if (random.nextBool()) {
          checkPrintedFields(
            engine,
            (approve) => engine.redo(confirmBlockText: approve),
          );
          checkPrintedFields(
            engine,
            (approve) => engine.undo(confirmBlockText: approve),
          );
        }
        expect(engine.project.sameContent(before), isTrue, reason: type);
      }
    }
    final scenarios = _scenarios(base).toList()..shuffle(Random(8811));
    for (final (source, commands) in scenarios) {
      final batch =
          commands
              .map((c) => EcadCommand.fromJson(jsonDecode(jsonEncode(c))))
              .toList();
      final e = ProjectEngine(source);
      applyWithSvgCheck(e, batch);
      accepted.addAll(batch.map((c) => c.toJson()['type'] as String));
      if (e.canUndo) {
        checkPrintedFields(e, (approve) => e.undo(confirmBlockText: approve));
      }
    }
    final codec =
        File('packages/ecad_core/lib/src/commands.dart').readAsStringSync();
    expect(
      types,
      unorderedEquals(
        RegExp(r"case '([^']+)':").allMatches(codec).map((m) => m[1]!),
      ),
    );
    expect(accepted, unorderedEquals(types));
  }, timeout: const Timeout(Duration(minutes: 3)));
}

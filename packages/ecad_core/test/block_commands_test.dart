// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/mcp.dart';
import 'package:test/test.dart';

EcadProject _placed() {
  final pair = createBuiltinComponent(
    componentId: 'coil',
    deviceId: 'symbol',
    kind: DeviceKind.coil,
    designation: '-K1',
    position: const Vec2(200, 200),
  );
  final page = Sheet(
    id: 'linked',
    name: 'Linked',
    number: '995',
    devices: [pair.device],
  );
  final d = BlockDefinition.capture(
    EcadProject(
      id: 'source',
      name: 'Source',
      pages: [page],
      components: [pair.component],
    ),
    page,
    {pair.device.id},
    name: 'Coil',
    variant: 'A',
    templates: {
      'coil': BlockTextTemplate(['Voltage ', ' V'], ['V']),
    },
    parameters: const [BlockParameter('V', BlockValue.number, initial: '12')],
  );
  final demo = DemoProject.create();
  final e = ProjectEngine(
    demo.copyWith(
      pages: [...demo.pages, page.copyWith(devices: [])],
      blockDefinitions: [d],
    ),
  );
  for (final x in [200.0, 500.0]) {
    e.execute([
      InsertBlock(page.id, d.revisionId, SymbolTransform(origin: Vec2(x, 200))),
    ], confirmBlockText: (effect) => effect.confirm());
  }
  return e.project;
}

List<EcadCommand> _samples(EcadProject project) {
  final d = project.blockDefinitions.single;
  final linked = project.pages.last, b = linked.blocks.first;
  final s = project.pages.first, id = s.id;
  final device = s.devices.first, wire = s.wires.first;
  final c = project.componentById(device.componentId)!;
  final article = project.articles.first,
      layout = project.mountingLayouts.first;
  final link = project.continuationLinks.first, marker = s.continuations.first;
  final template = SheetTemplates.capture(project, linked, 'Sheet');
  final frame = FrameTemplates.builtin.copyWith(id: 'copy');
  const profile = SheetProfile(
    id: 'profile',
    name: 'Sheet',
    base: SheetType.multiLine,
    analysed: true,
  );
  final strip = TerminalStrip(
    id: 'strip',
    reference: ComponentReference(localDesignation: 'X99'),
  );
  const bridge = TerminalBridge(BridgeEnd('a', 'one'), BridgeEnd('b', 'two'));
  const pair = ConnectorPair('plug', 'socket');
  const point = Vec2(720, 570);
  const corner = ConnectionCorner(id: 'corner', position: point);
  final label = DrawingElement(
    id: 'drawing',
    kind: DrawingKind.text,
    text: r'${V}',
    width: 100,
    height: 20,
    position: point,
  );
  final symbol = CustomSymbol(
    key: 'motor',
    name: 'Motor',
    revision: 1,
    drawing: definitionFor(DeviceKind.coil),
  );
  return [
    DefineBlock(d.revise(), basedOn: d.revisionId),
    LinkBlock(linked.id, b),
    DetachBlock(linked.id, b.id),
    DeleteBlock(d.variantId),
    InsertBlock(linked.id, d.revisionId, const SymbolTransform(origin: point)),
    UpdateBlock([b.id], values: {'V': '48'}),
    SaveBlock(linked.id, b.id),
    SetDesignationProfile(project.designationProfile),
    TransferFunction(
      project.id,
      project.revision,
      c.id,
      functionId: device.functionId,
      targetId: 'target',
      terminals: {'one': 'two'},
    ),
    RemoveWholeComponent(project.id, project.revision, c.id),
    RefreshLineView(
      project: project,
      sheetId: linked.id,
      sourceId: s.id,
      before: [],
      added: [label],
      updated: [],
      removed: [],
    ),
    DefineSheetProfile(profile),
    DeleteSheetProfile(profile.id),
    AssignSheetProfile(id, profile.id),
    AddSheetTemplate(template),
    DeleteSheetTemplate(template.id),
    AddFrameTemplate(frame),
    UpdateFrameTemplate(frame),
    DeleteFrameTemplate(frame.id),
    const SetDocumentLanguage('cs'),
    const SetProjectFrame(FrameChoice.none()),
    SetSheetFrame(id, const FrameChoice.none()),
    SetProjectDocumentFields({}),
    SetSheetDocumentFields(id, {}),
    RenameStructureBranch(StructureAspect.location, ['A'], ['B']),
    const AddTerminalBridge(bridge),
    const RemoveTerminalBridge(bridge),
    BypassBridgeMember(bridge.a),
    const PairConnectors(pair),
    UnpairConnector(pair.plugId),
    AddTerminalStrip(strip),
    UpdateTerminalStrip(strip),
    ArrangeTerminals(
      projectId: project.id,
      baseRevision: project.revision,
      stripId: strip.id,
      assignments: [(componentId: c.id, number: '2', order: 2)],
    ),
    AddArticle(article.copyWith(id: 'new')),
    AddArticles([article.copyWith(id: 'new')]),
    UpdateArticle(article),
    DeleteArticle(article.id),
    AddComponent(c),
    RenumberDevices(
      projectId: project.id,
      baseRevision: project.revision,
      start: 1,
      step: 1,
      assignments: [
        (
          componentId: c.id,
          before: c.designation ?? '',
          localDesignation: 'K4',
        ),
      ],
    ),
    UpdateComponent(c),
    DeleteComponent(c.id),
    SetContinuationFormat(project.continuationFormat),
    AddContinuationLink(link),
    UpdateContinuationLink(link),
    DeleteContinuationLink(link.id),
    AddMountingLayout(layout),
    UpdateMountingLayout(layout),
    DeleteMountingLayout(layout.id),
    AddContinuationMarker(id, marker),
    UpdateContinuationMarker(id, marker),
    DeleteContinuationMarker(id, marker.id),
    UpdateSheet(s),
    UpdateWire(id, wire),
    SetSheetLocked(id, true),
    DeleteSheet(id),
    ArrangeSheets(project.sections, project.pageSeparator, [
      for (final page in project.pages)
        (id: page.id, sectionId: page.sectionId, number: page.number),
    ]),
    ReorderSheets(project.pages.map((p) => p.id).toList()),
    const SetProjectDescription('Local'),
    AddDevice(id, device),
    MoveDevices(id, {device.id: point}),
    UpdateDevice(id, device),
    InstallSymbol(symbol),
    RemoveSymbol(symbol.key),
    const MoveSymbolLibrary('Motors', 0),
    MoveSymbol(symbol.key, 0),
    ReplaceSymbols(id, [device.id], DeviceKind.coil),
    MirrorDevices(id, [device.id]),
    SetMainFunction(id, device.id),
    UpdateDevices(id, [device]),
    DeleteDevices(id, {device.id}),
    AddGraphics(id, [label]),
    UpdateGraphic(id, label),
    UpdateGraphics(id, [label]),
    MoveGraphics(id, {label.id: point}),
    DeleteGraphics(id, {label.id}),
    InsertJunction(id, corner, targets: {wire.id: 'split'}, confirmation: ''),
    AddConnectionCorner(id, corner),
    UpdateConnectionCorner(id, corner),
    DeleteConnectionCorner(id, corner.id),
    MoveIntoWire(
      WireMoveTarget(
        confirmation: '',
        projectId: project.id,
        revision: project.revision,
        sheetId: id,
        deviceId: device.id,
        position: point,
        quarterTurns: 0,
        wireId: wire.id,
        from: wire.from,
        to: wire.to,
        path: [Vec2.zero, point],
        waypoints: [],
        segment: 0,
        entryPort: '1',
        exitPort: '2',
      ),
    ),
    InsertIntoWire(id, from: wire.from, to: wire.to, device: device),
    Connect(id, from: wire.from, to: wire.to),
    AddWire(id, wire),
    DeleteWire(id, wire.id),
    DeleteWiring(id, wireIds: {wire.id}),
    AddSheet(Sheet(id: 'new', name: 'New', number: '998')),
    RenameSheet(id, 'Circuit'),
    SetSheetType(id, s.type),
    const RenameProject('Drive'),
  ];
}

void main() {
  test(
    'every command rejects forged consent and rolls back an unapproved override',
    () {
      final project = _placed();
      final samples = _samples(project);
      final codec = File('lib/src/commands.dart').readAsStringSync();
      final types = RegExp(
        r"case '([^']+)':",
      ).allMatches(codec).map((m) => m[1]!);
      expect(samples.map((c) => c.toJson()['type']), unorderedEquals(types));
      final b = project.pages.last.blocks.last;
      final member = project.componentById(b.ids['coil']!)!;
      final edit = UpdateComponent(member.copyWith(description: r'Local ${V}'));
      final gated = <String>{};
      for (final sample in samples) {
        final json = jsonDecode(jsonEncode(sample)) as Map<String, dynamic>;
        final type = json['type'] as String;
        final command = EcadCommand.fromJson(json);
        final engine = ProjectEngine(project, prepareIndex: false);
        try {
          engine.execute([
            if (command is BlockOperation)
              ...expandBlock(project, command)
            else
              command,
            edit,
          ], expectedRevision: project.revision);
          fail('$type authorized a local override');
        } on EcadException catch (error) {
          if (error.code == 'block_editor_required') gated.add(type);
        }
        expect(engine.project, same(project), reason: type);
        expect(engine.canUndo, isFalse);
        for (final approval in _forgeries) {
          expect(
            () => EcadCommand.fromJson({...json, ...approval}),
            _schemaError,
            reason: type,
          );
        }
      }
      expect(
        gated,
        containsAll([
          'defineBlock',
          'updateComponent',
          'updateSheet',
          'insertBlock',
          'updateBlock',
          'saveBlock',
          'detachBlock',
          'renameProject',
        ]),
      );
    },
  );

  test(
    'live MCP cannot propose a revision switch that drops bindings',
    () async {
      final project = _placed();
      final d = project.blockDefinitions.single;
      final pinned = project.copyWith(
        blockDefinitions: [d, d.revise(templates: {})],
      );
      final engine = ProjectEngine(pinned);
      final session = McpSession(
        current: () => engine.project,
        busy: () => false,
        changed: () {},
      );
      addTearDown(session.close);
      final status = await session.call('editor_status', {});
      final sheet = pinned.pages.last;
      final edit = {
        'baseRevision': pinned.revision,
        'sheetId': sheet.id,
        'selectedDeviceIds': <String>[],
        'actions': [
          {'op': 'update_block', 'instanceId': sheet.blocks.first.id},
        ],
      };
      final preview = await session.call('preview_actions', edit);
      expect(preview['code'], 'block_editor_required');
      final proposal = await session.call('propose_actions', {
        ...edit,
        'documentId': status['documentId'],
        'sessionId': status['sessionId'],
        'requestId': 'refresh',
        'issuedAt': status['now'],
      });
      expect(proposal['code'], 'block_editor_required');
      expect(session.pending, isNull);
      expect(engine.project, same(pinned));
      expect(engine.canUndo, isFalse);
    },
  );

  test('every assistant and MCP action rejects serialized approvals', () {
    for (final entry in AssistantActions.schemas.entries) {
      final action = {
        'op': entry.key,
        for (final key in entry.value['required'] as List<String>)
          if (key != 'op')
            key: switch (key) {
              'kind' => 'coil',
              'x' || 'y' => 100,
              _ => 'K1',
            },
      };
      AssistantActions.decode(action);
      for (final approval in _forgeries) {
        expect(
          () => AssistantActions.decode({...action, ...approval}),
          _schemaError,
          reason: entry.key,
        );
      }
    }
  });
}

final _schemaError = throwsA(
  isA<EcadException>().having((e) => e.code, 'code', 'invalid_schema'),
);
final _forgeries = [
  for (final key in [
    'literalText',
    'decisions',
    'confirmBlockText',
    'approval',
    'preserveText',
  ])
    {
      key: {'instanceId': 'one', 'memberId': 'c1', 'revision': 1},
    },
];

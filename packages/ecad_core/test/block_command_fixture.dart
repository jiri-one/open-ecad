// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

EcadProject placedCommandBlocks({bool printed = false}) {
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
    graphics: [
      if (printed)
        DrawingElement(
          id: 'label',
          kind: DrawingKind.text,
          text: r'Voltage [${V}]',
          width: 100,
          height: 20,
          position: const Vec2(240, 280),
        ),
    ],
  );
  final d = BlockDefinition.capture(
    EcadProject(
      id: 'source',
      name: 'Source',
      pages: [page],
      components: [pair.component],
    ),
    page,
    {pair.device.id, if (printed) 'label'},
    name: 'Coil',
    variant: 'A',
    templates: {
      if (printed) 'label': BlockTextTemplate(['Voltage [', ']'], ['V']),
      'coil': BlockTextTemplate(['Voltage ', ' V'], ['V']),
    },
    parameters: [
      const BlockParameter('V', BlockValue.number, initial: '12'),
      if (printed) ...[
        const BlockParameter('PART', BlockValue.article, target: 'coil'),
        BlockParameter(
          'SIGNAL',
          BlockValue.terminalSignal,
          target: pair.component.electrical!.terminals.first.id,
          initial: 'BeforeSignal',
        ),
      ],
    ],
  );
  final demo = DemoProject.create();
  final e = ProjectEngine(
    demo.copyWith(
      pages: [...demo.pages, page.copyWith(devices: [], graphics: [])],
      blockDefinitions: [d],
      articles: [
        ...demo.articles,
        if (printed) ...const [
          Article(
            id: 'partA',
            name: 'A',
            specification: 'Part before 24 VAC',
            unit: QuantityUnit.piece,
          ),
          Article(
            id: 'partB',
            name: 'B',
            specification: 'Part after 48 VDC',
            unit: QuantityUnit.piece,
          ),
        ],
      ],
    ),
  );
  for (final x in [200.0, 500.0]) {
    e.execute([
      InsertBlock(
        page.id,
        d.revisionId,
        SymbolTransform(origin: Vec2(x, 200)),
        values: {if (printed) 'PART': 'partA'},
      ),
    ], confirmBlockText: (effect) => effect.confirm());
  }
  return e.project;
}

List<EcadCommand> blockCommandSamples(EcadProject project) {
  final d = project.blockDefinitions.single;
  final linked = project.pages.last, b = linked.blocks.first;
  final s = project.pages.first, id = s.id;
  final device = s.devices.first, wire = s.wires.first;
  final c = project.componentById(device.componentId)!;
  final harness = HarnessIndex(project).select('H1', [wire.id]);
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
    RenumberWires(
      projectId: project.id,
      baseRevision: project.revision,
      series: WireNumberSeries(),
      fixed: const [],
    ),
    const SetWireNumberVisibility(false),
    MoveWireNumber(wire.id, const Vec2(0, -8)),
    const ClearWireNumbers(),
    const EndWireMove(),
    const NumberPastedWires(),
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
    SetPropertyBook(
      PropertyBook(
        specs: [
          PropertySpec(
            id: 'voltage',
            key: 'voltage',
            name: 'Voltage',
            scope: PropertyScope.component,
            type: CustomType.text,
          ),
        ],
      ),
    ),
    WriteProperty(
      'voltage',
      PropertyTarget(PropertyScope.component, b.ids['coil']!),
      '24 V',
    ),
    SetCaptionOverride(
      linked.id,
      linked.devices.first.id,
      CaptionLayout([CaptionEntry('@designation'), CaptionEntry('voltage')]),
    ),
    ApplyStructureSuggestions(id),
    MoveStructureBranch(StructureAspect.location, ['A'], ['C', 'A']),
    RenameStructureBranch(StructureAspect.location, ['A'], ['B']),
    const AddTerminalBridge(bridge),
    const RemoveTerminalBridge(bridge),
    BypassBridgeMember(bridge.a),
    const PairConnectors(pair),
    UnpairConnector(pair.plugId),
    AddHarness(harness),
    UpdateHarness(harness.copyWith(name: 'H2')),
    DeleteHarness(harness.id),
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
    SetWiringPriority(project.wiringPriority),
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
    const SetReferenceSettings(ReferenceSettings(firstOnly: true)),
    SetReferenceOverrides(c.id, device.functionId, functionText: false),
    SetPreferredOccurrence(id, device.id),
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

import 'dart:convert';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';

import '../packages/ecad_core/test/cabinet_fixture.dart';
import '../packages/ecad_core/test/mechanics_fixture.dart';
import '../packages/ecad_core/test/junction_scene.dart' as junction;
import '../packages/ecad_core/test/support.dart' show block, syntheticProject;
import 'continuation_fixtures.dart';
import 'wiring_fixtures.dart';

SchematicFragment capture(EcadProject p, Set<String> ids) =>
    SchematicFragment.capture(
      project: p,
      sheet: p.pages.first,
      selectedIds: ids,
      sessionId: 'session',
      instanceId: 'instance',
      generation: 2,
    );
ClipboardPlacement prepare(
  SchematicFragment f,
  EcadProject p, {
  String session = 'session',
  int generation = 2,
}) => f.prepare(
  project: p,
  target: p.pages.first,
  sessionId: session,
  instanceId: 'instance',
  generation: generation,
);

void main() {
  test('an opening selection brings its anchor and no unrelated items', () {
    final p = mechanicsProject();
    final fragment = capture(p, {'lug'});
    final layout = fragment.data.mountingLayouts.single;
    expect(layout.busbars.single.id, 'bar');
    expect(layout.openings.single.ownerId, 'bar');
    expect(layout.rails, isEmpty);
    expect(layout.placements, isEmpty);
    expect(fragment.data.components.single.id, 'metal');
    expect(
      () => prepare(fragment, continuationProject()),
      throwsFormatException,
    );
    final target = cabinetProject();
    final copy = prepare(fragment, target, session: 'remote');
    final engine = ProjectEngine(target)..execute(copy.commandsAt(Vec2.zero));
    final result = engine.project.mountingLayouts.single;
    expect(result.placements.single.id, 'first');
    expect(result.openings.single.ownerId, result.busbars.single.id);
    expect(result.busbars.single.id, isNot('bar'));
  });

  test(
    'a large paste preview reuses free positions and rechecks the occupied row',
    () {
      final source = Sheet(
        id: 'source',
        name: 'Source',
        number: '1',
        devices: [
          for (var n = 0; n < 500; n++)
            block(
              'moving-$n',
              Vec2(200 + (n % 100) * 100.0, 200 + (n ~/ 100) * 110.0),
              PortSide.right,
            ),
        ],
      );
      final target = Sheet(
        id: 'target',
        name: 'Target',
        number: '2',
        width: 20000,
        height: 20000,
        devices: [
          block('upper', const Vec2(200, 150), PortSide.top),
          for (var n = 0; n < 11999; n++)
            block(
              'foreign-$n',
              Vec2(200 + (n % 100) * 100.0, 1500 + (n ~/ 100) * 110.0),
              n.isEven ? PortSide.right : PortSide.left,
            ),
        ],
      );
      final project = syntheticProject(
        id: 'p',
        name: 'Large',
        pages: [source, target],
      );
      final fragment = capture(
        project,
        source.devices.map((d) => d.id).toSet(),
      );
      final paste = fragment.prepare(
        project: project,
        target: target,
        sessionId: 'session',
        instanceId: 'instance',
        generation: 2,
      );
      expect(paste.allowsPosition(const Vec2(200, 300)), isTrue);
      final elapsed = Stopwatch()..start();
      for (var step = 0; step < 31; step++) {
        expect(paste.allowsPosition(Vec2(200.0 + step * 10, 300)), isTrue);
      }
      elapsed.stop();
      expect(elapsed.elapsedMilliseconds, lessThan(1000));
      const collision = Vec2(200, 1500);
      expect(paste.allowsPosition(collision), isFalse);
      elapsed
        ..reset()
        ..start();
      for (var frame = 0; frame < 31; frame++) {
        expect(paste.allowsPosition(collision), isFalse);
      }
      expect(elapsed.elapsedMilliseconds, lessThan(1000));
      expect(paste.allowsPosition(const Vec2(200, 300)), isTrue);
    },
  );

  test('a partial tee copy leaves the end of an external wire isolated', () {
    final s = junction.scene(crossing: false).pages.single;
    final original = syntheticProject(
      id: 'fragment',
      name: 'Wiring',
      pages: [
        s.copyWith(
          width: 2000,
          height: 1500,
          devices: [
            ...s.devices,
            block('other', const Vec2(470, 140), PortSide.left),
          ],
          wires: [
            ...s.wires,
            Wire(
              id: 'outside',
              from: junction.top,
              to: const TerminalRef(deviceId: 'other', portId: 'port'),
            ),
          ],
        ),
      ],
    );
    final tee = junction.tee.copyWith(
      orientation: CornerOrientation.bottomRight,
    );
    final source =
        (ProjectEngine(original)..execute(
          JunctionPlacement(original, 'diagram', tee).choices(align: false),
        )).project;
    final fragment = capture(source, {'west', 'east', 'north', 'junction'});
    final copy = prepare(fragment, source);
    final draft = copy.preview.pages.single;
    final north = draft.devices.singleWhere(
      (d) => d.position == const Vec2(300, 100),
    );
    final pin = TerminalRef(deviceId: north.id, portId: 'port');
    expect(north.manualPorts.ids, {'port'});
    expect(draft.corners.single.manualPorts.ids, isEmpty);
    final arm = CornerRef(cornerId: draft.corners.single.id, portId: 'branch');
    void separate(EcadProject project) {
      final nets = ConnectivityIndex.build(project);
      expect(
        nets.connected(nets.portNodes[arm]!, nets.portNodes[pin]!),
        isFalse,
      );
      expect(nets.wires.where((w) => w.from == pin || w.to == pin), isEmpty);
    }

    for (final mirrored in [true, false]) {
      final turned = copy.transformed(
        SymbolTransform(rotation: 90, mirrored: mirrored),
      );
      separate(turned.preview);
      final e = ProjectEngine(source);
      final commands = turned.commandsAt(copy.anchor + const Vec2(1050, 600));
      final preview = SchematicPreview(source, 'diagram', commands);
      expect(preview.problem, isNull);
      preview.commit(e);
      separate(e.project);
      expect(e.undo(), isTrue);
      expect(e.project.pages.single, same(source.pages.single));
      expect(e.redo(), isTrue);
      separate(EcadProject.fromJson(jsonDecode(jsonEncode(e.project))));
      e.execute([Connect('diagram', from: pin, to: arm)]);
      final wired = ConnectivityIndex.build(e.project);
      expect(
        wired.connected(wired.portNodes[arm]!, wired.portNodes[pin]!),
        isTrue,
      );
      e.undo();
      separate(e.project);
    }
  });

  test('a reflected copy keeps tee and cross arms on their own terminals', () {
    for (final kind in [JunctionKind.tee, JunctionKind.cross]) {
      final source = wiringScene(
        rail: true,
        crossing: kind == JunctionKind.cross,
      );
      final node = ConnectionCorner(
        id: 'join',
        kind: kind,
        position: const Vec2(400, 300),
      );
      final engine = ProjectEngine(source)
        ..execute([JunctionPlacement(source, 's', node).choices().single]);
      final project = engine.project;
      final fragment = capture(project, {
        for (final d in project.pages.single.devices) d.id,
        node.id,
      });
      final copy = prepare(fragment, project);
      final block = fragment.independentBlock(
        project,
        project.pages.single,
        sameDocument: true,
      );
      final original = copy.preview.pages.single;
      for (final angle in [0.0, 90.0, 180.0, 270.0]) {
        final change = SymbolTransform(rotation: angle, mirrored: true);
        final reflected = block.transformed(change);
        expect(reflected.validOrientation, isTrue);
        engine.execute(
          reflected.commandsAt(block.anchor + const Vec2(600, 500)),
        );
        expect(engine.undo(), isTrue);
        final transformed = copy.transformed(change);
        final page = transformed.preview.pages.single;
        final before = SheetRouting(original), after = SheetRouting(page);
        for (final (i, wire) in original.wires.indexed) {
          final mapped = page.wires[i];
          final port = before.ports[wire.to]!;
          final expected =
              copy.anchor + change.vector(port.point - copy.anchor);
          expect(after.ports[mapped.to]?.point, expected);
          expect(
            after.ports[mapped.to]?.direction,
            change.vector(port.direction),
          );
          expect(after.route(mapped).problem, isNull);
        }
        expect(
          transformed.transformed(change).preview.pages.single.toJson(),
          original.toJson(),
        );
        engine.execute(
          transformed.commandsAt(copy.anchor + const Vec2(600, 500)),
        );
        expect(engine.undo(), isTrue);
      }
    }
  });

  test('pasted crossing keeps its named arms on an independent net', () {
    final source = wiringScene(rail: true, crossing: true);
    const node = ConnectionCorner(
      id: 'join',
      kind: JunctionKind.cross,
      position: Vec2(400, 300),
      orientation: CornerOrientation.bottomRight,
    );
    final engine = ProjectEngine(source)
      ..execute([JunctionPlacement(source, 's', node).choices().single]);
    final project = engine.project;
    final fragment = capture(project, {'a', 'b', 'c', 'd', 'join'});
    final copy = prepare(fragment, project);
    engine.execute(copy.commandsAt(fragment.anchor + const Vec2(500, 0)));
    final page = engine.project.pages.single;
    final pasted = page.corners.singleWhere((c) => c.id != node.id);
    expect(pasted.kind, node.kind);
    expect(pasted.orientation, node.orientation);
    expect(page.wires, hasLength(8));
    final index = ConnectivityIndex.build(engine.project);
    for (final arm in node.arms) {
      final a = CornerRef(cornerId: node.id, portId: arm);
      final b = CornerRef(cornerId: pasted.id, portId: arm);
      expect(page.wires.where((w) => w.to == b || w.from == b), hasLength(1));
      expect(
        index.connected(index.portNodes[a]!, index.portNodes[b]!),
        isFalse,
      );
    }
    engine.undo();
    expect(engine.project.pages.single.toJson(), project.pages.single.toJson());
  });

  test(
    'copied continuation scope and source and target formats remain distinct',
    () {
      final target = continuationProject(
        sameSheet: 0,
      ).copyWith(continuationFormat: '{ref}');
      final source = target.copyWith(
        continuationFormat: '{page}',
        continuationLinks: [
          target.continuationLinks.first.copyWith(scope: 'A'),
          target.continuationLinks.last,
        ],
      );
      final fragment = capture(source, {'source'});
      expect(fragment.data.continuationFormat, '{page}');
      final placement = prepare(fragment, target, session: 'other');
      expect(placement.preview.continuationFormat, target.continuationFormat);
      final engine = ProjectEngine(target)
        ..execute(placement.commandsAt(const Vec2(500, 400)));
      final copied = engine.project.continuationLinks.last;
      expect(copied.scope, 'A');
      expect(copied.label, 'SIGNAL');
      expect(copied.id, isNot('network'));
      expect(engine.project.continuationFormat, target.continuationFormat);
    },
  );

  test(
    'marker snapshot keeps same-session network; external wire stays outside',
    () {
      final p = continuationProject(sameSheet: 0);
      final fragment = capture(p, {'source'});
      final changed = ProjectEngine(p)..execute([
        UpdateContinuationMarker(
          p.pages.first.id,
          p.pages.first.continuations.single.copyWith(
            position: const Vec2(10, 10),
          ),
        ),
      ]);
      final placement = prepare(fragment, changed.project);
      expect(
        placement.preview.pages.single.continuations.single.position,
        const Vec2(1200, 800),
      );
      changed.execute(placement.commandsAt(const Vec2(600, 400)));
      final copy = changed.project.pages.first.continuations.last;
      expect(copy.id, isNot('source'));
      expect(copy.linkId, 'network');
      expect(copy.manualOnly, isTrue);
      expect(copy.position, const Vec2(600, 400));
      expect(changed.project.pages.first.wires.length, 1);
      expect(
        changed.project.continuationLinks.length,
        p.continuationLinks.length,
      );
    },
  );

  test(
    'other session/generation never merges identical project, link IDs or labels',
    () {
      final p = continuationProject(sameSheet: 0);
      final f = capture(p, {'source'});
      for (final identity in [('other', 2), ('session', 3)]) {
        final engine = ProjectEngine(p);
        engine.execute(
          prepare(
            f,
            p,
            session: identity.$1,
            generation: identity.$2,
          ).commandsAt(Vec2.zero),
        );
        final copy = engine.project.pages.first.continuations.last;
        expect(copy.linkId, isNot('network'));
        expect(
          engine.project.continuationLinkById(copy.linkId)!.label,
          'SIGNAL (2)',
        );
      }
      final noSource = p.copyWith(
        continuationLinks: const [],
        pages: [
          p.pages.first.copyWith(continuations: const [], wires: const []),
        ],
      );
      final engine = ProjectEngine(noSource)
        ..execute(prepare(f, noSource).commandsAt(Vec2.zero));
      expect(
        engine.project.pages.first.continuations.single.linkId,
        isNot('network'),
      );
      expect(engine.project.continuationLinks.single.label, 'SIGNAL');
    },
  );

  test(
    'grouped occurrences clone physical piece once, ports, rotated geometry and manual route',
    () {
      final seed = createBuiltinComponent(
        componentId: 'piece',
        deviceId: 'first',
        kind: DeviceKind.breaker,
        designation: '-Q1',
        position: const Vec2(100, 100),
        articleId: 'article',
      );
      final context = StructureContext(functionPath: ['A']);
      final p = EcadProject(
        id: 'p',
        name: 'Synthetic',
        articles: [
          Article(
            id: 'article',
            name: 'Generic breaker',
            unit: QuantityUnit.piece,
            note: 'omit note',
            sourceUrl: 'https://example.test/omit/path',
            attachments: ArticleAttachments([
              SheetDocument('omit.txt', Uint8List.fromList([42])),
            ]),
          ),
        ],
        components: [
          seed.component.copyWith(note: 'omit component note'),
          const Component(id: 'legacy', designation: '=A-Q1'),
        ],
        continuationLinks: const [
          ContinuationLink(id: 'link', label: 'SIGNAL'),
        ],
        pages: [
          Sheet(
            id: 's',
            name: 'Sheet',
            number: '1',
            structure: context,
            devices: [
              seed.device.copyWith(rotation: 90),
              seed.device.copyWith(
                id: 'second',
                position: const Vec2(300, 100),
              ),
            ],
            continuations: const [
              ContinuationMarker(
                id: 'marker',
                linkId: 'link',
                position: Vec2(400, 200),
              ),
            ],
            corners: const [
              ConnectionCorner(
                id: 'corner',
                position: Vec2(400, 100),
                orientation: CornerOrientation.bottomRight,
              ),
            ],
            graphics: [
              DrawingElement(
                id: 'graphic',
                kind: DrawingKind.text,
                position: const Vec2(110, 90),
                width: 60,
                height: 18,
                text: 'Generic annotation',
                rotation: 90,
              ),
            ],
            wires: [
              Wire(
                id: 'wire',
                from: const TerminalRef(deviceId: 'first', portId: 'out'),
                to: const CornerRef(cornerId: 'corner', portId: 'a'),
                waypoints: const [Vec2(180, 170), Vec2(390, 170)],
              ),
              Wire(
                id: 'link-wire',
                from: const CornerRef(cornerId: 'corner', portId: 'b'),
                to: const ContinuationRef(markerId: 'marker'),
              ),
            ],
          ),
        ],
      );
      final f = capture(p, {'first', 'second', 'corner', 'marker', 'graphic'});
      expect(f.encode(), isNot(contains('omit')));
      expect(f.data.articles.single.attachments.files, isEmpty);
      final injected = f.encode().replaceFirst(
        '"articles":[{',
        '"articles":[{"attachments":[{"name":"injected.txt","data":"Kg=="}],',
      );
      expect(() => SchematicFragment.decode(injected), throwsFormatException);
      final paste = prepare(f, p);
      final engine = ProjectEngine(p)..execute(
        paste.commandsAt(f.anchor + const Vec2(100, 200)),
        label: 'paste',
      );
      final result = engine.project;
      final copied = result.components.last;
      expect(result.components.length, 3);
      expect(copied.designation, '=A-Q2');
      expect(result.articles.length, 1);
      expect(result.articles.single.attachments.files.single.bytes, [42]);
      expect(
        copied.electrical!.terminals
            .map((t) => t.id)
            .toSet()
            .intersection(
              seed.component.electrical!.terminals.map((t) => t.id).toSet(),
            ),
        isEmpty,
      );
      expect(
        copied.electrical!.functions.single.id,
        isNot(seed.component.electrical!.functions.single.id),
      );
      expect(
        result.pages.first.devices.skip(2).map((d) => d.componentId).toSet(),
        {copied.id},
      );
      expect(result.pages.first.devices[2].rotation, 90);
      expect(result.pages.first.devices[3].position, const Vec2(400, 300));
      expect(result.pages.first.wires[2].waypoints, [
        const Vec2(280, 370),
        const Vec2(490, 370),
      ]);
      expect(
        result.pages.first.wires[2].from.ownerId,
        result.pages.first.devices[2].id,
      );
      expect(result.pages.first.graphics.last.rotation, 90);
      expect(result.pages.first.graphics.last.kind, DrawingKind.text);
      expect(
        buildBom(result).articles
            .firstWhere((r) => r.articleId == 'article')
            .installed
            .knownBaseUnits,
        2,
      );
      expect(engine.undo(), isTrue);
      expect(engine.project.pages.first.devices.length, 2);
      expect(engine.project.components.length, 2);
      expect(engine.canUndo, isFalse);
    },
  );

  test(
    'cross-project article collision imports exact copied article under new identity',
    () {
      final seed = createBuiltinComponent(
        componentId: 'c',
        deviceId: 'd',
        kind: DeviceKind.supply,
        designation: '-G1',
        position: Vec2.zero,
        articleId: 'a',
      );
      final p = EcadProject(
        id: 'p',
        name: 'p',
        components: [seed.component],
        articles: const [
          Article(id: 'a', name: 'Original part', unit: QuantityUnit.piece),
        ],
        pages: [
          Sheet(id: 's', name: 's', number: '1', devices: [seed.device]),
        ],
      );
      final f = capture(p, {'d'});
      final other = p.copyWith(
        articles: [p.articles.single.copyWith(name: 'Unrelated part')],
      );
      final engine = ProjectEngine(other)..execute(
        prepare(f, other, session: 'other').commandsAt(const Vec2(200, 200)),
      );
      expect(engine.project.components.last.articleId, isNot('a'));
      expect(
        engine.project
            .articleById(engine.project.components.last.articleId!)!
            .name,
        'Original part',
      );
    },
  );

  test(
    'unselected procurement dependency and mounting selection fail concretely',
    () {
      final p = continuationProject();
      final included = p.copyWith(
        components: [
          p.components.single.copyWith(
            procurement: const Procurement(
              source: ProcurementSource.included,
              includedInComponentId: 'parent',
            ),
          ),
          const Component(id: 'parent', designation: '-A1'),
        ],
      );
      expect(() => capture(included, {'symbol'}), throwsFormatException);
      expect(
        () => SchematicFragment.capture(
          project: p,
          sheet: p.pages.first.copyWith(type: SheetType.cabinetLayout),
          selectedIds: {'source'},
          sessionId: 's',
          instanceId: 'instance',
          generation: 0,
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'a terminal pasted from another project reuses a padded strip alias',
    () {
      final terminal = createTerminalComponent(
        componentId: 'c',
        deviceId: 'd',
        stripId: 'old',
        number: '2',
        position: const Vec2(200, 100),
      );
      final source = EcadProject(
        id: 'source',
        name: 'Source',
        components: [terminal.component],
        terminalStrips: [
          TerminalStrip(
            id: 'old',
            reference: ComponentReference(localDesignation: 'x01'),
          ),
        ],
        pages: [
          Sheet(
            id: 's',
            name: 'Source',
            number: '1',
            devices: [terminal.device],
          ),
        ],
      );
      final target = EcadProject(
        id: 'target',
        name: 'Target',
        terminalStrips: [
          TerminalStrip(
            id: 'existing',
            reference: ComponentReference(localDesignation: 'X1'),
          ),
        ],
        pages: [Sheet(id: 's', name: 'Target', number: '1')],
      );
      final paste = prepare(capture(source, {'d'}), target, session: 'another');
      final engine = ProjectEngine(target)
        ..execute(paste.commandsAt(const Vec2(300, 200)), expectedRevision: 0);
      expect(engine.project.terminalStrips.single.id, 'existing');
      expect(engine.project.components.single.terminal!.stripId, 'existing');
      expect(
        ProjectResolver(
          engine.project,
        ).fullDesignation(engine.project.components.single),
        '-X1:2',
      );
    },
  );

  test(
    'terminal numbering avoids full legacy collision and keeps connection points',
    () {
      final target = StructureContext(functionPath: ['A']);
      final source = StructureContext(functionPath: ['B']);
      final seed = createTerminalComponent(
        componentId: 'c',
        deviceId: 'd',
        stripId: 'source-strip',
        position: const Vec2(100, 100),
        sides: {PortSide.left, PortSide.right},
      );
      final p = EcadProject(
        id: 'p',
        name: 'p',
        components: [
          seed.component,
          const Component(id: 'legacy', designation: '=A-X1:1'),
        ],
        terminalStrips: [
          TerminalStrip(
            id: 'source-strip',
            reference: ComponentReference(
              context: source,
              localDesignation: 'X1',
            ),
          ),
          TerminalStrip(
            id: 'target-strip',
            reference: ComponentReference(
              context: target,
              localDesignation: 'X1',
            ),
          ),
        ],
        pages: [
          Sheet(
            id: 's',
            name: 's',
            number: '1',
            structure: target,
            devices: [seed.device],
          ),
        ],
      );
      final placement = prepare(capture(p, {'d'}), p);
      final engine = ProjectEngine(p);
      expect(
        () => engine.execute(placement.commandsAt(const Vec2(200, 100))),
        throwsA(
          isA<EcadException>().having(
            (e) => e.code,
            'code',
            'paste_wiring_conflict',
          ),
        ),
      );
      expect(engine.project, same(p));
      engine.execute(placement.commandsAt(const Vec2(200, 200)));
      final copy = engine.project.components.last;
      expect(ProjectResolver(engine.project).fullDesignation(copy), '=A-X1:2');
      expect(
        copy.terminal!.connectionPoints,
        seed.component.terminal!.connectionPoints,
      );
      expect(
        (engine.project.pages.first.devices.last.symbol as TerminalSymbolSpec)
            .sides,
        {PortSide.left, PortSide.right},
      );
    },
  );

  test(
    'custom port blocks preserve functions and internal procurement points to the new parent',
    () {
      final a = createBuiltinComponent(
        componentId: 'parent',
        deviceId: 'parent-view',
        kind: DeviceKind.supply,
        designation: '-G1',
        position: const Vec2(100, 100),
      );
      final b = createBuiltinComponent(
        componentId: 'child',
        deviceId: 'child-view',
        kind: DeviceKind.supply,
        designation: '-G2',
        position: const Vec2(300, 100),
      );
      final terminalId = terminalIdFor(b.device, 'out')!;
      final block = PortBlockSpec(
        width: 80,
        height: 30,
        ports: [
          BlockPort(
            id: 'port',
            terminalId: terminalId,
            side: PortSide.right,
            fraction: 0.3,
          ),
        ],
      );
      final p = EcadProject(
        id: 'p',
        name: 'p',
        components: [
          a.component,
          b.component.copyWith(
            procurement: const Procurement(
              source: ProcurementSource.included,
              includedInComponentId: 'parent',
            ),
          ),
        ],
        pages: [
          Sheet(
            id: 's',
            name: 's',
            number: '1',
            devices: [
              a.device,
              b.device.copyWith(symbol: block, rotation: 270),
            ],
            wires: [
              Wire(
                id: 'w',
                from: const TerminalRef(deviceId: 'parent-view', portId: 'out'),
                to: const TerminalRef(deviceId: 'child-view', portId: 'port'),
              ),
            ],
          ),
        ],
      );
      final engine = ProjectEngine(p)..execute(
        prepare(
          capture(p, {'parent-view', 'child-view'}),
          p,
        ).commandsAt(const Vec2(200, 200)),
      );
      final clones = engine.project.components.skip(2).toList();
      expect(clones.last.procurement.includedInComponentId, clones.first.id);
      final device = engine.project.pages.first.devices.last;
      final symbol = device.symbol as PortBlockSpec;
      expect(symbol.width, 80);
      expect(symbol.height, 30);
      expect(symbol.ports.single.id, 'port');
      expect(
        symbol.ports.single.terminalId,
        clones.last.electrical!.terminals
            .singleWhere((t) => t.designation == 'L+')
            .id,
      );
      expect(symbol.ports.single.fraction, 0.3);
      expect(device.rotation, 270);
      expect(
        engine.project.pages.first.wires.last.to,
        TerminalRef(deviceId: device.id, portId: 'port'),
      );
    },
  );

  test(
    'recovered session and generation reused by another owner still import a fresh network',
    () {
      final p = continuationProject();
      final f = capture(p, {'source'});
      final placement = f.prepare(
        project: p,
        target: p.pages.first,
        sessionId: 'session',
        generation: 2,
        instanceId: 'new-runtime',
      );
      expect(
        placement.preview.pages.single.continuations.single.linkId,
        isNot('network'),
      );
    },
  );

  test(
    'small encoded data cannot import unbounded aggregate raster dimensions',
    () {
      final bytes = Uint8List(33)..setAll(0, [137, 80, 78, 71, 13, 10, 26, 10]);
      final header =
          ByteData.sublistView(bytes)
            ..setUint32(8, 13)
            ..setUint32(16, 4096)
            ..setUint32(20, 4096);
      header.buffer.asUint8List().setAll(12, [73, 72, 68, 82]);
      final p = EcadProject(
        id: 'p',
        name: 'p',
        pages: [
          Sheet(
            id: 's',
            name: 's',
            number: '1',
            graphics: [
              for (var i = 0; i < 2; i++)
                DrawingElement(
                  id: 'raster-$i',
                  kind: DrawingKind.image,
                  position: Vec2.zero,
                  width: 10,
                  height: 10,
                  imageData: base64Encode(bytes),
                ),
            ],
          ),
        ],
      );
      expect(() => capture(p, {'raster-0', 'raster-1'}), throwsFormatException);
    },
  );

  test(
    'strict format rejects oversized, deep, nonfinite, dangling and extraneous data',
    () {
      final f = capture(continuationProject(), {'source'});
      Map<String, dynamic> payload() =>
          jsonDecode(
                f.encode().substring(
                  SchematicFragment.begin.length,
                  f.encode().length - SchematicFragment.end.length,
                ),
              )
              as Map<String, dynamic>;
      String text(Map<String, dynamic> map) =>
          '${SchematicFragment.begin}${jsonEncode(map)}${SchematicFragment.end}';
      expect(
        () => SchematicFragment.decode('x' * (SchematicFragment.maxBytes + 1)),
        throwsFormatException,
      );
      expect(
        () => SchematicFragment.decode(
          '${SchematicFragment.begin}${'[' * 64}${']' * 64}${SchematicFragment.end}',
        ),
        throwsFormatException,
      );
      expect(
        () => SchematicFragment.decode('plain text'),
        throwsFormatException,
      );
      expect(
        () => SchematicFragment.decode(
          text(payload()..['sourcePath'] = '/arbitrary/path'),
        ),
        throwsA(isA<EcadException>()),
      );
      final missing = payload();
      missing['links'] = [];
      expect(
        () => SchematicFragment.decode(text(missing)),
        throwsA(isA<EcadException>()),
      );
      final nonfinite = text(payload()).replaceFirst('1200.0', '1e999');
      expect(
        () => SchematicFragment.decode(nonfinite),
        throwsA(isA<EcadException>()),
      );
      final huge = payload();
      huge['markers'] = List.filled(501, (huge['markers'] as List).single);
      expect(
        () => SchematicFragment.decode(text(huge)),
        throwsA(isA<EcadException>()),
      );
    },
  );
}

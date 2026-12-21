// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'contact_image_fixture.dart' as contacts;
import 'junction_scene.dart' as junction;
import 'support.dart';

const _draft = SheetProfile(
  id: 'draft',
  base: SheetType.multiLine,
  name: 'Draft',
  analysed: false,
);

EcadProject _atFileLimit(EcadProject project) {
  const copies = 6;
  EcadProject withDocument(int bytes) {
    final document = SheetDocument('note.txt', Uint8List(bytes));
    final page = Sheet(
      id: 'note',
      name: 'Note',
      number: '1',
      type: SheetType.form,
      document: document,
      graphics: [document.caption('caption')],
    );
    return project.copyWith(
      revision: 8,
      description: '',
      sheetTemplates: [
        for (var i = 0; i < copies; i++)
          SheetTemplate(EcadProject(id: 't$i', name: 'T$i', pages: [page])),
      ],
    );
  }

  // Share the attachment and only encode the empty envelopes.
  final room =
      ProjectLimits.maxFileBytes -
      utf8.encode(jsonEncode(withDocument(0))).length;
  final groups = room ~/ (4 * copies);
  return withDocument(
    groups * 3,
  ).copyWith(description: 'a' * (room % (4 * copies)));
}

EcadProject _network() {
  final base = terminalProject({
    for (var i = 0; i < 6; i++)
      for (var j = 0; j < 4; j++)
        'd$i-$j': Vec2(200.0 + j ~/ 2 * 300, 120.0 + j % 2 * 280),
  });
  final devices = base.pages.single.devices;
  return base.copyWith(
    continuationLinks: [
      for (var i = 0; i < 5; i++) ContinuationLink(id: 'l$i', label: 'Line $i'),
    ],
    pages: [
      for (var i = 0; i < 6; i++)
        Sheet(
          id: 's$i',
          name: 'Page $i',
          number: '$i',
          devices: [
            ...devices.skip(i * 4).take(4),
            devices[((i + 1) % 6) * 4].copyWith(
              id: 'alias$i',
              isMainFunction: false,
              position: const Vec2(780, 400),
            ),
          ],
          continuations: [
            ContinuationMarker(
              id: 'm$i',
              linkId: 'l${i % 3}',
              position: const Vec2(780, 120),
              direction: PortSide.bottom,
            ),
          ],
          wires: [
            Wire(
              id: 'w$i',
              from: TerminalRef(deviceId: 'd$i-0', portId: 'bottom'),
              to: TerminalRef(deviceId: 'd$i-1', portId: 'top'),
            ),
          ],
        ),
    ],
  );
}

String? _attempt(ProjectEngine engine, List<EcadCommand> commands) {
  try {
    engine.execute(commands);
    return null;
  } on EcadException catch (error) {
    return error.code;
  }
}

class _UnrelatedSheet extends Sheet {
  _UnrelatedSheet() : super(id: 'unrelated', number: '7', name: 'Unrelated');
  int reads = 0;
  @override
  List<Device> get devices {
    reads++;
    return super.devices;
  }
}

void main() {
  test('unused and placed blocks keep device edits and history local', () {
    final other = _UnrelatedSheet();
    final coil = createBuiltinComponent(
      componentId: 'c',
      deviceId: 'd',
      kind: DeviceKind.coil,
      designation: '-K1',
      position: const Vec2(200, 100),
    );
    final sheet = Sheet(
      id: 's',
      name: 'S',
      number: '1',
      devices: [coil.device],
    );
    final base = EcadProject(
      id: 'p',
      name: 'P',
      components: [coil.component],
      pages: [sheet, other],
    );
    final d = BlockDefinition.capture(
      base,
      sheet,
      {'d'},
      name: 'Coil',
      variant: 'A',
    );
    final engine = ProjectEngine(base.copyWith(blockDefinitions: [d]));
    other.reads = 0;
    engine.execute([
      UpdateSheet(moveSchematicSelection(sheet, const {'d': Vec2(220, 100)})),
    ]);
    engine.execute([
      MoveDevices('s', const {'d': Vec2(240, 100)}),
    ]);
    engine.undoSteps(2);
    engine.redoSteps(2);
    expect(other.reads, 0);
    final original = engine.project;
    final instance = BlockInstance(
      id: 'group',
      revisionId: d.revisionId,
      textStates: {for (final key in d.textByKey.keys) key: null},
      transform: const SymbolTransform(origin: Vec2(240, 100)),
      ids: {for (final key in d.members) key: key},
      values: {},
    );
    final linked = original.pages.first.copyWith(blocks: [instance]);
    final editor = ProjectEngine(original.copyWith(pages: [linked, other]));
    other.reads = 0;
    editor.execute([
      UpdateSheet(moveSchematicSelection(linked, const {'d': Vec2(260, 100)})),
    ]);
    expect(
      editor.project.pages.first.blocks.single.transform.origin,
      const Vec2(260, 100),
    );
    editor.undo();
    editor.redo();
    expect(other.reads, 0);

    for (final id in [d.variantId, d.familyId, d.revisionId]) {
      expect(
        _attempt(engine, [
          UpdateSheet(sheet.copyWith(devices: [coil.device.copyWith(id: id)])),
        ]),
        isNotNull,
      );
    }
  });

  test('a rejected copy leaves the index ready for an explicit connection', () {
    final copy = block('copy', const Vec2(200, 300), PortSide.right);
    final peer = block('peer', const Vec2(800, 300), PortSide.left);
    final original = EcadProject(
      id: 'drawing',
      name: 'Plan',
      components: [syntheticComponent(copy), syntheticComponent(peer)],
      pages: [
        Sheet(id: 's', name: 'S', number: '1', devices: [peer]),
      ],
    );
    final engine = ProjectEngine(original);
    final add = AddDevice('s', copy, copyGroup: 'selection');
    final connect = Connect(
      's',
      from: const TerminalRef(deviceId: 'copy', portId: 'port'),
      to: const TerminalRef(deviceId: 'peer', portId: 'port'),
    );
    expect(_attempt(engine, [add]), 'paste_wiring_conflict');
    expect(engine.project, same(original));
    engine.execute([add, connect]);
    final placed = engine.project;
    expect(AutoConnect.wires(placed.pages.single).single.id, connect.wire.id);
    engine.undo();
    expect(engine.project.sameContent(original), isTrue);
    expect(_attempt(engine, [add]), 'paste_wiring_conflict');
    expect(engine.canRedo, isTrue);
    engine.redo();
    expect(engine.project.sameContent(placed), isTrue);
  });

  test('rejected crossing previews never read devices on other sheets', () {
    final other = _UnrelatedSheet();
    final empty = Sheet(id: 'empty', name: 'Empty', number: '1');
    final project =
        ProjectEngine(
          EcadProject(id: 'drawing', name: 'Plan', pages: [other, empty]),
        ).project;
    other.reads = 0;
    for (var i = 0; i < 30; i++) {
      final corner = ConnectionCorner(
        id: 'cross',
        position: Vec2(200 + i * 10, 200),
        kind: JunctionKind.cross,
      );
      final choices = JunctionPlacement(project, empty.id, corner).choices();
      final preview = SchematicPreview(project, empty.id, [choices.single]);
      expect(preview.problem?.code, 'invalid_crossing');
      expect(preview.state, PreviewState.rejected);
    }
    expect(other.reads, 0);
  });

  test('a locked contact image takes priority over the projection size', () {
    final base = contacts.contactProject();
    final coil = base.pages.first, source = base.pages.last;
    final other = Sheet(
      id: 'other_sheet',
      name: 'Other',
      number: '7',
      frame: const FrameChoice.inherit(titleBlock: false),
      locked: true,
    );
    final commands = SingleLineIndex(base).preview(source.id).commands;
    final full = _atFileLimit(
      base.copyWith(pages: [other, coil.copyWith(locked: true), source]),
    );
    for (final (project, code) in [
      (full, 'locked_sheet'),
      (full.copyWith(pages: [other, coil, source]), 'limit_exceeded'),
      (full.copyWith(pages: base.pages), 'limit_exceeded'),
    ]) {
      requireProjectFileSize(project);
      final engine = ProjectEngine(project);
      expect(_attempt(engine, commands), code);
      final preview = SingleLineIndex(project);
      expect(
        () => preview.preview(source.id),
        throwsA(isA<EcadException>().having((e) => e.code, 'code', code)),
      );
      expect(engine.project, same(project));
      expect(engine.canUndo, isFalse);
    }
  });

  test('a longer revision cannot overflow the file on edit, undo or redo', () {
    final full = _atFileLimit(junction.scene(crossing: false));
    final sheet = full.pages.single;
    final wire = sheet.wires.single;
    final add = AddWire(sheet.id, wire);
    final limit = throwsA(
      isA<EcadException>().having((e) => e.code, 'code', 'limit_exceeded'),
    );
    final undo = ProjectEngine(full);
    undo.execute([DeleteWire(sheet.id, wire.id)]);
    final smaller = undo.project;
    expect(undo.undo, limit);
    expect(undo.project, same(smaller));
    expect((undo.canUndo, undo.canRedo), (true, false));
    final redo = ProjectEngine(smaller.copyWith(revision: 7));
    redo.execute([add]);
    expect(redo.project.sameContent(full), isTrue);
    expect(redo.undo(), isTrue);
    final before = redo.project;
    expect(redo.redo, limit);
    expect(() => redo.execute([add]), limit);
    expect(redo.project, same(before));
    expect((redo.canUndo, redo.canRedo), (false, true));
  });

  test('sheet locks and graphics-only profiles reject schematic edits', () {
    final base = junction.scene(crossing: false);
    final sheet = base.pages.single;
    final locked = ProjectEngine(
      base.copyWith(pages: [sheet.copyWith(locked: true)]),
    );
    expect(
      _attempt(locked, [DeleteWire(sheet.id, sheet.wires.single.id)]),
      'locked_sheet',
    );
    expect(locked.canUndo, isFalse);
    final graphics = ProjectEngine(
      base.copyWith(
        sheetProfiles: const [
          SheetProfile(
            id: 'drawing',
            base: SheetType.multiLine,
            name: 'Drawing',
            analysed: false,
            graphicsOnly: true,
          ),
        ],
        pages: [
          Sheet(id: 'plan', name: 'Plan', number: '1', profileId: 'drawing'),
        ],
      ),
    );
    expect(
      _attempt(graphics, [AddDevice('plan', sheet.devices.first)]),
      'invalid_sheet_profile',
    );
    expect(graphics.canUndo, isFalse);
  });

  test('an intermediate symbol can be replaced before commit', () {
    final project = DemoProject.create();
    final sheet = project.pages[1];
    final reference = sheet.devices.last;
    final missing = BuiltinSymbolSpec.fromJson({
      ...reference.symbol.toJson(),
      'kind': 'unknown_source',
    });
    final changes = [
      UpdateDevice(sheet.id, reference.copyWith(symbol: missing)),
      UpdateDevice(
        sheet.id,
        reference.copyWith(position: const Vec2(800, 250)),
      ),
    ];
    final full = ProjectEngine(project), local = ProjectEngine(project);
    full.execute([SetProjectDescription(project.description), ...changes]);
    local.execute(changes);
    expect(local.project.toJson(), full.project.toJson());
  });

  test('local edits preserve document defaults and complete diagnostics', () {
    final demo = DemoProject.create();
    final project = demo.copyWith(
      continuationFormat: '>{ref}',
      sections: const [SheetSection(id: 'group', name: 'Group', number: '3')],
      pageSeparator: '-',
      sheetProfiles: const [_draft],
      sheetTemplates: [
        SheetTemplates.capture(demo, demo.pages.first, 'Sample'),
      ],
      pages: [
        demo.pages.first.copyWith(
          sectionId: 'group',
          number: '3-1',
          profileId: _draft.id,
          jumpStyle: JumpStyle.bridge,
          jumpWire: JumpWire.horizontal,
          teeDot: TeeDot.large,
          drawingLayers: const [DrawingLayer(id: 'line', name: 'Line')],
          activeLayerId: 'line',
        ),
        ...demo.pages.skip(1),
      ],
    );
    final engine = ProjectEngine(project);
    final sheet = project.pages.first;
    final marker = sheet.continuations.first;
    engine.execute([
      UpdateContinuationMarker(
        sheet.id,
        marker.copyWith(referenceFormat: project.continuationFormat),
      ),
    ]);
    expect(engine.project, same(project));
    expect(engine.canUndo, isFalse);
    engine.execute([DeleteWire(sheet.id, sheet.wires.single.id)]);
    for (final id in ['group', 'draft', project.sheetTemplates.single.id]) {
      expect(
        _attempt(engine, [
          AddWire(sheet.id, sheet.wires.single.copyWith(id: id)),
        ]),
        'duplicate_id',
      );
    }
    final expected = project.copyWith(
      revision: 1,
      pages: [sheet.copyWith(wires: []), ...project.pages.skip(1)],
    );
    expect(engine.project.toJson(), expected.toJson());
    final diagnostics = validateProject(expected);
    expect(diagnostics.any((d) => d.componentId == 'material_unknown'), isTrue);
    expect(
      validateProject(engine.project).map((d) => d.toJson()),
      diagnostics.map((d) => d.toJson()),
    );
    engine.undo();
    expect(engine.project.sameContent(project), isTrue);
    engine.redo();
    expect(engine.project.sameContent(expected), isTrue);
  });

  test(
    'a tee checks a shared branch terminal without reading unrelated sheets',
    () {
      for (final linked in [false, true]) {
        final base = junction.scene(crossing: false);
        final other = _UnrelatedSheet();
        final peer = block(
          linked ? 'west' : 'peer',
          const Vec2(100, 100),
          PortSide.right,
        );
        final remote = Sheet(
          id: 'remote',
          number: '2',
          name: 'Remote',
          devices: [
            peer.copyWith(id: 'alias'),
            block(
              'north',
              const Vec2(400, 100),
              PortSide.left,
            ).copyWith(id: 'branch'),
          ],
        );
        final project = base.copyWith(
          components: [
            ...base.components,
            if (!linked) syntheticComponent(peer),
          ],
          pages: [...base.pages, remote, other],
        );
        final engine = ProjectEngine(project);
        final tee = junction.tee.copyWith(
          orientation: CornerOrientation.bottomRight,
        );
        final insert =
            JunctionPlacement(
              project,
              'diagram',
              tee,
            ).choices(align: false).single;
        other.reads = 0;
        final result = _attempt(engine, [insert]);
        expect(other.reads, 0);
        expect(result, linked ? null : 'invalid_junction');
        expect(
          result,
          _attempt(ProjectEngine(project), [
            insert,
            SetProjectDescription(project.description),
          ]),
        );
      }
    },
  );

  test('an isolated edit and local history skip unrelated devices', () {
    final project = _network();
    final other = _UnrelatedSheet();
    final engine = ProjectEngine(
      project.copyWith(pages: [...project.pages, other]),
    );
    other.reads = 0;
    for (final id in ['0', '1']) {
      engine.execute([DeleteWire('s$id', 'w$id')]);
    }
    engine.undoSteps(2);
    engine.redoSteps(2);
    engine.execute([AddWire('s0', project.pages.first.wires.single)]);
    expect(other.reads, 0);
  });

  test('a sheet transform and restored snapshots stay local', () {
    final other = _UnrelatedSheet();
    final base = terminalProject(const {'a': Vec2(200, 300)});
    final engine = ProjectEngine(base.copyWith(pages: [...base.pages, other]));
    final sheet = engine.project.pages.first;
    final moved = moveSchematicSelection(sheet, const {
      'a': Vec2(240, 300),
    }, quarterTurns: 1);
    other.reads = 0;
    engine.execute([UpdateSheet(moved)]);
    expect(
      engine.project.pages.first.devices.single.position,
      const Vec2(240, 300),
    );
    engine.undo();
    requireValidProject(engine.project);
    engine.redo();
    requireValidProject(engine.project);
    expect(other.reads, 0);
    expect(
      _attempt(engine, [UpdateSheet(moved.copyWith(number: other.number))]),
      'duplicate_sheet_number',
    );
    expect(
      _attempt(engine, [UpdateSheet(moved.copyWith(activeLayerId: 'missing'))]),
      'invalid_layer',
    );
    expect(
      _attempt(engine, [
        UpdateSheet(
          moved.copyWith(
            devices: [moved.devices.single.copyWith(id: other.id)],
          ),
        ),
      ]),
      'duplicate_id',
    );
  });

  test(
    'a remote path via a corner and a link can preserve an automatic net',
    () {
      final base = terminalProject(const {
        'a': Vec2(100, 100),
        'b': Vec2(100, 300),
      });
      final sheet = base.pages.single;
      final via = Sheet(
        id: 'via',
        number: '2',
        name: 'Via',
        devices: [
          sheet.devices.first.copyWith(id: 'first', isMainFunction: false),
        ],
        corners: const [
          ConnectionCorner(
            id: 'elbow',
            position: Vec2(100, 300),
            orientation: CornerOrientation.bottomLeft,
          ),
        ],
        continuations: const [
          ContinuationMarker(
            id: 'exit',
            linkId: 'line',
            position: Vec2(400, 300),
            direction: PortSide.left,
          ),
        ],
        wires: [
          Wire(
            id: 'arm1',
            from: const TerminalRef(deviceId: 'first', portId: 'bottom'),
            to: const CornerRef(cornerId: 'elbow', portId: 'a'),
          ),
          Wire(
            id: 'arm2',
            from: const CornerRef(cornerId: 'elbow', portId: 'b'),
            to: const ContinuationRef(markerId: 'exit'),
          ),
        ],
      );
      for (final connected in [true, false]) {
        final end = Sheet(
          id: 'end',
          number: '3',
          name: 'End',
          devices: [
            sheet.devices.last.copyWith(id: 'last', isMainFunction: false),
          ],
          continuations: const [
            ContinuationMarker(
              id: 'entry',
              linkId: 'line',
              position: Vec2(400, 100),
              direction: PortSide.bottom,
            ),
          ],
          wires: [
            if (connected)
              Wire(
                id: 'arm3',
                from: const ContinuationRef(markerId: 'entry'),
                to: const TerminalRef(deviceId: 'last', portId: 'top'),
              ),
          ],
        );
        final project = base.copyWith(
          pages: [sheet, via, end],
          continuationLinks: const [
            ContinuationLink(id: 'line', label: 'Line'),
          ],
        );
        const positions = {'b': Vec2(300, 300)};
        final drag = MovePreview(sheet, positions);
        for (final remote in [via, via.copyWith(profileId: _draft.id)]) {
          final source = project.copyWith(
            sheetProfiles: const [_draft],
            pages: [sheet, remote, end],
          );
          final local = PreviewNets.forSheet(ProjectResolver(source), sheet);
          expect(local.accepts(drag), connected);
          expect(local.accepts(drag), PreviewNets(source).accepts(drag));
        }
        final move = MoveDevices(sheet.id, positions);
        for (final full in [true, false]) {
          expect(
            _attempt(ProjectEngine(project), [
              move,
              if (full) SetProjectDescription(project.description),
            ]),
            connected ? null : 'net_split',
          );
        }
      }
    },
  );

  test(
    'random edits agree with full validation across shared nets and history',
    () {
      final random = Random(741);
      final project = _network();
      final incremental = ProjectEngine(project);
      final full = ProjectEngine(project);
      final results = <String?, int>{};
      T pick<T>(List<T> items) => items[random.nextInt(items.length)];
      EcadCommand edit(int step) {
        final s = pick(incremental.project.pages);
        final d = pick(s.devices);
        final marker = s.continuations.single;
        final wire = s.wires.isEmpty ? null : pick(s.wires);
        final from = TerminalRef(deviceId: d.id, portId: 'bottom');
        final to = TerminalRef(deviceId: pick(s.devices).id, portId: 'top');
        return switch (random.nextInt(8)) {
          0 when wire != null => DeleteWire(s.id, wire.id),
          1 when wire != null => UpdateWire(s.id, wire.copyWith(to: to)),
          2 => AddWire(s.id, Wire(id: 'added$step', from: from, to: to)),
          3 => UpdateContinuationMarker(
            s.id,
            marker.copyWith(linkId: 'l${random.nextInt(5)}'),
          ),
          4 => UpdateContinuationMarker(
            s.id,
            marker.copyWith(direction: pick(PortSide.values)),
          ),
          5 => AddWire(
            s.id,
            Wire(
              id: 'added$step',
              from: ContinuationRef(markerId: marker.id),
              to: to,
            ),
          ),
          _ => MoveDevices(s.id, {
            d.id: Vec2(
              200.0 + random.nextInt(7) * 100,
              120.0 + random.nextInt(4) * 140,
            ),
          }),
        };
      }

      for (var i = 0; i < 240; i++) {
        if (i % 17 == 0) {
          expect(incremental.undo(), full.undo());
          if (i.isEven) expect(incremental.redo(), full.redo());
        }
        final commands = [edit(2 * i), if (i % 4 == 0) edit(2 * i + 1)];
        // A project-level command selects the complete checks without changing the drawing.
        final expected = _attempt(full, [
          ...commands,
          SetProjectDescription(project.description),
        ]);
        final actual = _attempt(incremental, commands);
        expect(
          actual,
          expected,
          reason: 'step $i: ${commands.map((c) => c.toJson())}',
        );
        expect(incremental.project.revision, full.project.revision);
        results.update(actual, (n) => n + 1, ifAbsent: () => 1);
      }
      expect(results[null], greaterThan(30));
      expect(results.keys, containsAll(['net_split', 'net_merge']));
      expect(incremental.project.toJson(), full.project.toJson());
    },
  );

  test('rejected IDs cannot poison subsequent edits or the redo stack', () {
    final project = _network();
    final engine = ProjectEngine(project);
    final wire = project.pages.first.wires.single;
    engine.execute([DeleteWire('s0', wire.id)]);
    for (final id in ['project', 'strip', 'w1', 'l1', 'component_d1-0', 'm3']) {
      final before = engine.project;
      expect(
        _attempt(engine, [AddWire('s0', wire.copyWith(id: id))]),
        'duplicate_id',
      );
      expect(engine.project, same(before));
    }
    engine.execute([AddWire('s0', wire)]);
    expect(engine.undo(), isTrue);
    expect(engine.redo(), isTrue);
    expect(_attempt(engine, [AddWire('s1', wire)]), isNotNull);
  });

  test('random tee and crossing transactions agree with full network checks', () {
    final random = Random(2604);
    T pick<T>(List<T> items) => items[random.nextInt(items.length)];
    for (var trial = 0; trial < 60; trial++) {
      final cross = trial % 3 == 0;
      final separate = trial % 3 == 1;
      final scene = junction.scene(
        crossing: cross || separate,
        manualRail: separate || random.nextBool(),
        manualDrop: separate || random.nextBool(),
      );
      final project = scene.copyWith(
        sheetProfiles: trial.isOdd ? const [_draft] : const [],
        pages: [
          scene.pages.single.copyWith(
            profileId: trial % 4 == 1 ? _draft.id : '',
          ),
          Sheet(
            id: 'remote',
            number: '2',
            name: 'Remote',
            profileId: trial % 4 == 3 ? _draft.id : '',
          ),
        ],
      );
      final local = ProjectEngine(project), full = ProjectEngine(project);
      String? compare(List<EcadCommand> commands) {
        final expected = _attempt(full, [
          ...commands,
          SetProjectDescription(project.description),
        ]);
        final actual = _attempt(local, commands);
        final why = 'trial $trial: ${commands.map((c) => c.toJson())}';
        expect(actual, expected, reason: why);
        expect(local.project.toJson(), full.project.toJson(), reason: why);
        expect((local.canUndo, local.canRedo), (full.canUndo, full.canRedo));
        return actual;
      }

      final node = cross ? junction.cross : junction.tee;
      final insert = pick(
        JunctionPlacement(project, 'diagram', node).choices(),
      );
      expect(
        compare([
          insert,
          const DeleteConnectionCorner('diagram', 'junction'),
          MoveDevices('diagram', const {'east': Vec2(540, 240)}),
        ]),
        'stale_wire_cut',
      );
      expect(compare([insert]), isNull);
      final index = ConnectivityIndex.forEditing(local.project);
      expect(
        index.portNodes.keys.whereType<CornerRef>().map((p) => p.portId),
        unorderedEquals(node.arms),
      );
      final aliases = [
        AddDevice(
          'remote',
          block('west', const Vec2(100, 100), PortSide.right).copyWith(id: 'w'),
        ),
        AddDevice(
          'remote',
          block('north', const Vec2(400, 100), PortSide.left).copyWith(id: 'n'),
        ),
      ];
      expect(compare(aliases), separate ? 'net_merge' : null);
      if (separate) {
        expect(
          compare([
            ...aliases,
            AddWire(
              'remote',
              Wire(
                id: 'bridge',
                from: const TerminalRef(deviceId: 'w', portId: 'port'),
                to: const TerminalRef(deviceId: 'n', portId: 'port'),
              ),
            ),
          ]),
          isNull,
        );
        expect(compare([const DeleteWire('remote', 'bridge')]), isNull);
      }
      // The remote automatic wire can disappear only if the junction joins both axes.
      expect(
        compare([
          MoveDevices('remote', const {'n': Vec2(400, 160)}),
        ]),
        separate ? 'net_split' : null,
      );
      expect(local.undo(), full.undo());
      expect(local.redo(), full.redo());
      for (var step = 0; step < 4; step++) {
        final sheet = local.project.pages.first;
        final corner = sheet.corners.single;
        final shift = pick([-80.0, -40.0, 40.0, 80.0]);
        final move = MoveDevices(sheet.id, {'north': Vec2(300 + shift, 100)});
        compare([
          if (step == 0 || random.nextBool())
            move
          else
            UpdateConnectionCorner(
              sheet.id,
              corner.copyWith(position: Vec2(300 + shift, 240)),
            ),
          if (random.nextBool())
            MoveDevices('remote', {'w': Vec2(100, 100 + shift)}),
        ]);
      }
      compare([const DeleteConnectionCorner('diagram', 'junction')]);
    }
  });
}

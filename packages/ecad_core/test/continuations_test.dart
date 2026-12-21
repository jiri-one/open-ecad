// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

EcadProject _project() {
  final devices = [
    for (final id in ['left', 'right'])
      syntheticDevice(
        id: id,
        kind: DeviceKind.coil,
        position: const Vec2(300, 250),
      ),
  ];
  return EcadProject(
    id: 'project',
    name: 'Synthetic continuations',
    articles: const [
      Article(id: 'article', name: 'Synthetic coil', unit: QuantityUnit.piece),
    ],
    components: [
      for (final device in devices)
        syntheticComponent(device).copyWith(articleId: 'article'),
    ],
    continuationLinks: const [
      ContinuationLink(id: 'signal', label: ' Signal-A '),
      ContinuationLink(id: 'earth', label: 'PE'),
      ContinuationLink(id: 'unused', label: 'Spare'),
    ],
    pages: [
      for (final (i, side) in ['left', 'right'].indexed)
        Sheet(
          id: i == 0 ? 'z_sheet' : 'a_sheet',
          name: side,
          number: '01',
          documentCode: 'DOC',
          structure: StructureContext(
            functionPath: ['TEST'],
            locationPath: [side.toUpperCase()],
          ),
          devices: [devices[i]],
          continuations: [
            ContinuationMarker(
              id: 'marker_$side',
              linkId: 'signal',
              position: const Vec2(300, 130),
              direction: PortSide.bottom,
            ),
            if (i == 0) ...[
              const ContinuationMarker(
                id: 'local_peer',
                linkId: 'signal',
                position: Vec2(700, 470),
                direction: PortSide.right,
              ),
              const ContinuationMarker(
                id: 'earth_peer',
                linkId: 'earth',
                position: Vec2(900, 600),
                glyph: ContinuationGlyph.earth,
                direction: PortSide.top,
              ),
            ],
          ],
          wires: [
            Wire(
              id: 'wire_$side',
              from: ContinuationRef(markerId: 'marker_$side'),
              to: TerminalRef(deviceId: side, portId: 'a1'),
              waypoints: const [
                Vec2(300, 170),
                Vec2(330, 170),
                Vec2(330, 220),
                Vec2(300, 220),
              ],
            ),
          ],
        ),
    ],
  );
}

Matcher _error(String code) => isA<EcadException>()
    .having((error) => error.code, 'code', code)
    .having((error) => error.message, 'message', isNotEmpty);

Map<String, Object?> _content(EcadProject project) =>
    project.toJson()..remove('revision');

List<(String, String)> _addresses(List<ContinuationTarget> targets) => [
  for (final target in targets) (target.sheet.id, target.marker.id),
];

Object _unrelated(EcadProject project) {
  final resolver = ProjectResolver(project);
  final bom = buildBom(project);
  return [
    project.components.map((item) => item.toJson()).toList(),
    project.articles.map((item) => item.toJson()).toList(),
    project.mountingLayouts.map((item) => item.toJson()).toList(),
    project.terminalStrips.map((item) => item.toJson()).toList(),
    for (final sheet in project.pages)
      [
        sheet.devices.map((item) => item.toJson()).toList(),
        sheet.wires.map((item) => item.toJson()).toList(),
        for (final device in sheet.devices)
          for (final port in resolver.ports(device))
            (
              port.ref,
              port.node,
              port.label,
              port.signal,
              port.geometry.point,
              port.geometry.direction,
            ),
      ],
    for (final row in bom.articles)
      [
        row.rowKey,
        row.componentIds,
        row.designations,
        for (final total in [
          row.installed,
          row.spare,
          row.available,
          row.included,
          row.toPurchase,
          row.requiredTotal,
        ])
          [total.knownBaseUnits, total.unknownComponentIds],
      ],
    for (final row in bom.components)
      [
        row.component.id,
        row.occurrences,
        row.mountingSheetIds,
        row.layoutId,
        row.placementId,
      ],
  ];
}

void main() {
  _referenceTests();
  test('navigation includes local and remote peers in document order', () {
    final project = _project();
    requireValidProject(project);
    final index = ContinuationIndex(project);
    final peers = index.targets(sheetId: 'z_sheet', markerId: 'marker_left');
    expect(_addresses(peers), [
      ('z_sheet', 'local_peer'),
      ('a_sheet', 'marker_right'),
    ]);
    expect(peers.last.sheet.number, peers.first.sheet.number);
    expect(fullPageDesignation(peers.first.sheet), '=TEST+LEFT&DOC/01');
    expect(fullPageDesignation(peers.last.sheet), '=TEST+RIGHT&DOC/01');
    expect(
      peers.map((target) => target.marker),
      ProjectResolver(project)
          .continuationTargets(project.pages.first.continuations.first)
          .map((target) => target.marker),
    );
    expect(
      _addresses(index.targets(sheetId: 'a_sheet', markerId: 'marker_right')),
      [('z_sheet', 'marker_left'), ('z_sheet', 'local_peer')],
    );
    expect(index.occurrences('signal').clear, throwsUnsupportedError);
    expect(peers.clear, throwsUnsupportedError);
    expect(index.occurrences('signal'), hasLength(3));
  });

  test('same labels and IDs never join separate project snapshots', () {
    final first = _project();
    final second = first.copyWith(
      pages: [
        first.pages.first.copyWith(
          continuations: [first.pages.first.continuations.first],
        ),
      ],
    );
    final a = ContinuationIndex(first), b = ContinuationIndex(second);
    expect(a.occurrences('signal'), hasLength(3));
    expect(b.targets(sheetId: 'z_sheet', markerId: 'marker_left'), isEmpty);
    expect(b.occurrences('signal'), hasLength(1));
    expect(
      a.occurrence(sheetId: 'z_sheet', markerId: 'marker_left')!.sheet,
      same(first.pages.first),
    );
    expect(
      b.occurrence(sheetId: 'z_sheet', markerId: 'marker_left')!.sheet,
      same(second.pages.first),
    );
    final repeatedLabel = first.copyWith(
      continuationLinks: [
        ...first.continuationLinks,
        ContinuationLink(
          id: 'independent',
          label: first.continuationLinks.first.label,
        ),
      ],
      pages: [
        first.pages.first,
        first.pages.last.copyWith(
          continuations: [
            first.pages.last.continuations.single.copyWith(
              linkId: 'independent',
            ),
          ],
        ),
      ],
    );
    expect(
      _addresses(
        ContinuationIndex(
          repeatedLabel,
        ).targets(sheetId: 'z_sheet', markerId: 'marker_left'),
      ),
      [('z_sheet', 'local_peer')],
    );
    expect(a.occurrences('signal'), hasLength(3));
  });

  test(
    'missing, removed and orphan occurrences never yield guessed targets',
    () {
      final project = _project();
      final old = ContinuationIndex(project);
      for (final address in [
        ('missing', 'marker_left'),
        ('z_sheet', 'missing'),
        ('z_sheet', 'marker_right'),
      ]) {
        expect(
          old.occurrence(sheetId: address.$1, markerId: address.$2),
          isNull,
        );
        expect(old.targets(sheetId: address.$1, markerId: address.$2), isEmpty);
      }
      expect(old.occurrences('missing'), isEmpty);
      expect(old.occurrences('unused'), isEmpty);
      expect(old.targets(sheetId: 'z_sheet', markerId: 'earth_peer'), isEmpty);

      final engine = ProjectEngine(project)
        ..execute([const DeleteContinuationMarker('a_sheet', 'marker_right')]);
      final next = ContinuationIndex(engine.project);
      expect(
        next.targets(sheetId: 'a_sheet', markerId: 'marker_right'),
        isEmpty,
      );
      expect(
        next.occurrence(sheetId: 'a_sheet', markerId: 'marker_right'),
        isNull,
      );
      expect(
        _addresses(next.targets(sheetId: 'z_sheet', markerId: 'marker_left')),
        [('z_sheet', 'local_peer')],
      );
      expect(
        old.targets(sheetId: 'z_sheet', markerId: 'marker_left'),
        hasLength(2),
      );
      engine.undo();
      expect(
        ContinuationIndex(engine.project).occurrences('signal'),
        hasLength(3),
      );

      final orphaned = ContinuationIndex(
        project.copyWith(continuationLinks: []),
      );
      expect(orphaned.occurrences('signal'), isEmpty);
      expect(
        orphaned.occurrence(sheetId: 'z_sheet', markerId: 'marker_left'),
        isNull,
      );
      expect(
        orphaned.targets(sheetId: 'z_sheet', markerId: 'marker_left'),
        isEmpty,
      );
      final removedSheet = ContinuationIndex(
        project.copyWith(pages: [project.pages.first]),
      );
      expect(
        removedSheet.targets(sheetId: 'a_sheet', markerId: 'marker_right'),
        isEmpty,
      );
      expect(removedSheet.occurrences('signal'), hasLength(2));
    },
  );

  test('group creation and insertion are one undoable transaction', () {
    final project = _project();
    final engine = ProjectEngine(project);
    const marker = ContinuationMarker(
      id: 'new_marker',
      linkId: 'new_link',
      position: Vec2(800, 700),
    );
    final commands = continuationEditCommands(
      project,
      sheetId: 'a_sheet',
      marker: marker,
      isNewMarker: true,
      label: ' New signal ',
      createLink: true,
    );
    expect(engine.project, same(project));
    expect(project.continuationLinkById('new_link'), isNull);
    engine.execute(
      commands,
      label: 'Insert continuation',
      expectedRevision: project.revision,
    );
    final created = engine.project;
    expect(created.revision, project.revision + 1);
    expect(created.continuationLinkById('new_link')!.label, 'New signal');
    expect(
      ContinuationIndex(created).occurrences('new_link').single.marker,
      same(marker),
    );
    expect(_unrelated(created), _unrelated(project));
    engine.undo();
    expect(_content(engine.project), _content(project));
    expect(engine.canUndo, isFalse);
    expect(engine.canRedo, isTrue);
    engine.redo();
    expect(_content(engine.project), _content(created));
  });

  for (final type in [SheetType.multiLine, SheetType.singleLine]) {
    test(
      'all directions and glyphs can share a group on ${type.name} sheets',
      () {
        final initial = _project();
        final engine = ProjectEngine(
          initial.copyWith(
            pages: [
              initial.pages.first.copyWith(type: type),
              initial.pages.last,
            ],
          ),
        );
        for (final direction in PortSide.values) {
          for (final glyph in ContinuationGlyph.values) {
            final marker = ContinuationMarker(
              id: '${direction.name}_${glyph.name}',
              linkId: 'earth',
              position: const Vec2(150, 500),
              direction: direction,
              glyph: glyph,
            );
            engine.execute(
              continuationEditCommands(
                engine.project,
                sheetId: 'z_sheet',
                marker: marker,
                isNewMarker: true,
                label: 'PE',
              ),
            );
            final index = ContinuationIndex(engine.project);
            expect(
              index
                  .targets(sheetId: 'z_sheet', markerId: marker.id)
                  .map((target) => target.marker.id),
              contains('earth_peer'),
            );
          }
        }
        final index = ContinuationIndex(engine.project);
        final count = PortSide.values.length * ContinuationGlyph.values.length;
        expect(index.occurrences('earth'), hasLength(count + 1));
        expect(
          index.targets(sheetId: 'z_sheet', markerId: 'earth_peer'),
          hasLength(count),
        );
        expect(_unrelated(engine.project), _unrelated(initial));
      },
    );
  }

  test(
    'reassignment changes only one marker and its logical net, then undoes',
    () {
      final project = _project();
      final engine = ProjectEngine(project);
      final marker = project.pages.first.continuations.first;
      final left =
          ProjectResolver(
            project,
          ).port(project.pages.first.devices.single, 'a1')!.node;
      final right =
          ProjectResolver(
            project,
          ).port(project.pages.last.devices.single, 'a1')!.node;
      expect(ConnectivityIndex.build(project).connected(left, right), isTrue);
      engine.execute(
        continuationEditCommands(
          project,
          sheetId: 'z_sheet',
          marker: marker.copyWith(linkId: 'earth'),
          isNewMarker: false,
          label: ' pe ',
        ),
      );
      final changed = engine.project;
      final index = ContinuationIndex(changed);
      expect(
        _addresses(index.targets(sheetId: 'z_sheet', markerId: marker.id)),
        [('z_sheet', 'earth_peer')],
      );
      expect(index.occurrences('signal').map((target) => target.marker.id), [
        'local_peer',
        'marker_right',
      ]);
      expect(ConnectivityIndex.build(changed).connected(left, right), isFalse);
      expect(
        ConnectivityIndex.build(
          changed,
        ).connected(left, const ElectricalNode.link('earth')),
        isTrue,
      );
      expect(
        changed.pages.first.continuations.first.toJson(),
        marker.copyWith(linkId: 'earth').toJson(),
      );
      expect(
        changed.pages.first.continuations.skip(1),
        project.pages.first.continuations.skip(1),
      );
      expect(changed.continuationLinks, project.continuationLinks);
      expect(_unrelated(changed), _unrelated(project));
      engine.undo();
      expect(_content(engine.project), _content(project));
      expect(
        ConnectivityIndex.build(engine.project).connected(left, right),
        isTrue,
      );
    },
  );

  test(
    'splitting an occurrence to a new group preserves the wired identity',
    () {
      final project = _project();
      final engine = ProjectEngine(project);
      final marker = project.pages.first.continuations.first.copyWith(
        linkId: 'separate',
      );
      engine.execute(
        continuationEditCommands(
          project,
          sheetId: 'z_sheet',
          marker: marker,
          isNewMarker: false,
          label: 'Separate',
          createLink: true,
        ),
      );
      expect(_unrelated(engine.project), _unrelated(project));
      expect(
        ContinuationIndex(engine.project).occurrences('signal'),
        hasLength(2),
      );
      expect(
        ContinuationIndex(
          engine.project,
        ).occurrences('separate').single.marker.id,
        'marker_left',
      );
      engine.undo();
      expect(_content(engine.project), _content(project));
    },
  );

  test(
    'reassignment leaves an empty group available for future occurrences',
    () {
      final project = _project();
      final engine = ProjectEngine(project);
      engine.execute(
        continuationEditCommands(
          project,
          sheetId: 'z_sheet',
          marker: project.pages.first.continuations.last.copyWith(
            linkId: 'signal',
          ),
          isNewMarker: false,
          label: 'Signal-A',
        ),
      );
      expect(
        engine.project.continuationLinkById('earth'),
        same(project.continuationLinkById('earth')),
      );
      expect(ContinuationIndex(engine.project).occurrences('earth'), isEmpty);
      expect(_unrelated(engine.project), _unrelated(project));
    },
  );

  test(
    'explicit group rename affects peers together and restores in one undo',
    () {
      final project = _project();
      final engine = ProjectEngine(project);
      final marker = project.pages.first.continuations.first;
      expect(
        () => continuationEditCommands(
          project,
          sheetId: 'z_sheet',
          marker: marker,
          isNewMarker: false,
          label: 'Control bus',
        ),
        throwsA(_error('rename_required')),
      );
      expect(engine.project, same(project));
      expect(engine.canUndo, isFalse);
      engine.execute(
        continuationEditCommands(
          project,
          sheetId: 'z_sheet',
          marker: marker,
          isNewMarker: false,
          label: ' Control bus ',
          renameLink: true,
        ),
      );
      final index = ContinuationIndex(engine.project);
      expect(index.occurrences('signal'), hasLength(3));
      for (final target in index.occurrences('signal')) {
        expect(
          engine.project.continuationLinkById(target.marker.linkId)!.label,
          'Control bus',
        );
      }
      expect(
        engine.project.pages.map((sheet) => sheet.toJson()),
        project.pages.map((sheet) => sheet.toJson()),
      );
      expect(_unrelated(engine.project), _unrelated(project));
      engine.undo();
      expect(_content(engine.project), _content(project));
      expect(engine.canUndo, isFalse);
    },
  );

  test(
    'equivalent label keeps original spelling while wired marker edits undo',
    () {
      final project = _project();
      final engine = ProjectEngine(project);
      final marker = project.pages.first.continuations.first.copyWith(
        position: const Vec2(340, 150),
        direction: PortSide.right,
        glyph: ContinuationGlyph.earth,
      );
      engine.execute(
        continuationEditCommands(
          project,
          sheetId: 'z_sheet',
          marker: marker,
          isNewMarker: false,
          label: ' signal-a ',
        ),
      );
      expect(
        engine.project.continuationLinkById('signal'),
        same(project.continuationLinkById('signal')),
      );
      expect(
        engine.project.pages.first.continuations.first.toJson(),
        marker.toJson(),
      );
      final wire = engine.project.pages.first.wires.single;
      final original = project.pages.first.wires.single;
      expect(wire.id, original.id);
      expect(wire.from, original.from);
      expect(wire.to, original.to);
      expect(wire.waypoints, isNot(original.waypoints));
      engine.undo();
      expect(_content(engine.project), _content(project));
    },
  );

  test(
    'label collisions never implicitly merge or partially rename groups',
    () {
      final project = _project();
      final engine = ProjectEngine(project);
      for (final create in [false, true]) {
        final marker = project.pages.first.continuations.first.copyWith(
          linkId: create ? 'new_group' : 'signal',
        );
        expect(
          () => continuationEditCommands(
            project,
            sheetId: 'z_sheet',
            marker: marker,
            isNewMarker: false,
            label: ' pe ',
            createLink: create,
            renameLink: !create,
          ),
          throwsA(_error('duplicate_link_label')),
        );
        expect(engine.project, same(project));
        expect(engine.canUndo, isFalse);
      }
    },
  );

  test('new IDs cannot collide with model identities or each other', () {
    final project = _project();
    final marker = project.pages.first.continuations.first;
    final usedIds = [
      'project',
      'z_sheet',
      'a_sheet',
      'article',
      'component_left',
      'left',
      'function_left',
      'terminal_left_a1',
      'wire_left',
      'signal',
      'marker_left',
      'marker_right',
    ];
    for (final id in usedIds) {
      expect(
        () => continuationEditCommands(
          project,
          sheetId: 'z_sheet',
          marker: marker.copyWith(id: id),
          isNewMarker: true,
          label: 'Signal-A',
        ),
        throwsA(_error('duplicate_id')),
        reason: 'marker $id',
      );
      expect(
        () => continuationEditCommands(
          project,
          sheetId: 'z_sheet',
          marker: marker.copyWith(linkId: id),
          isNewMarker: false,
          label: 'New name',
          createLink: true,
        ),
        throwsA(_error('duplicate_id')),
        reason: 'group $id',
      );
    }
    expect(
      () => continuationEditCommands(
        project,
        sheetId: 'z_sheet',
        marker: marker.copyWith(id: 'same', linkId: 'same'),
        isNewMarker: true,
        label: 'New name',
        createLink: true,
      ),
      throwsA(_error('duplicate_id')),
    );
  });

  test(
    'missing groups and markers cannot silently create or move an occurrence',
    () {
      final project = _project();
      final marker = project.pages.first.continuations.first;
      for (final sheetId in ['missing', 'a_sheet']) {
        expect(
          () => continuationEditCommands(
            project,
            sheetId: sheetId,
            marker: marker,
            isNewMarker: false,
            label: 'Signal-A',
          ),
          throwsA(_error('missing_reference')),
        );
      }
      expect(
        () => continuationEditCommands(
          project,
          sheetId: 'z_sheet',
          marker: marker.copyWith(id: 'missing'),
          isNewMarker: false,
          label: 'Signal-A',
        ),
        throwsA(_error('missing_reference')),
      );
      expect(
        () => continuationEditCommands(
          project,
          sheetId: 'z_sheet',
          marker: marker.copyWith(linkId: 'missing'),
          isNewMarker: false,
          label: 'Missing',
          renameLink: true,
        ),
        throwsA(_error('missing_link')),
      );
    },
  );

  test('planner bounds its inputs and rejects incompatible sheet content', () {
    final project = _project();
    final marker = project.pages.first.continuations.first;
    for (final label in ['', '   ', 'NUL\u0000', 'a' * 201]) {
      expect(
        () => continuationEditCommands(
          project,
          sheetId: 'z_sheet',
          marker: marker,
          isNewMarker: false,
          label: label,
          renameLink: true,
        ),
        throwsA(_error('invalid_metadata')),
      );
    }
    for (final id in ['', 'bad id', '@reserved', 'a' * 129]) {
      for (final input in [
        marker.copyWith(id: id),
        marker.copyWith(linkId: id),
      ]) {
        expect(
          () => continuationEditCommands(
            project,
            sheetId: 'z_sheet',
            marker: input,
            isNewMarker: true,
            label: 'Signal-A',
          ),
          throwsA(_error('invalid_id')),
        );
      }
    }
    for (final point in [
      const Vec2(double.nan, 0),
      const Vec2(0, double.infinity),
      Vec2(ProjectLimits.maxCoordinate + 1, 0),
      Vec2(0, -ProjectLimits.maxCoordinate - 1),
    ]) {
      expect(
        () => continuationEditCommands(
          project,
          sheetId: 'z_sheet',
          marker: marker.copyWith(position: point),
          isNewMarker: false,
          label: 'Signal-A',
        ),
        throwsA(_error('invalid_geometry')),
      );
    }
    final nonElectrical = project.copyWith(
      pages: [
        Sheet(
          id: 'drawing',
          name: 'Drawing',
          number: '01',
          type: SheetType.form,
        ),
      ],
    );
    expect(
      () => continuationEditCommands(
        nonElectrical,
        sheetId: 'drawing',
        marker: marker.copyWith(id: 'new_marker'),
        isNewMarker: true,
        label: 'Signal-A',
      ),
      throwsA(_error('incompatible_sheet_content')),
    );
  });

  test(
    'an execution-time collision rolls back the complete plan and history',
    () {
      final project = _project();
      final engine = ProjectEngine(project);
      const marker = ContinuationMarker(
        id: 'pending_marker',
        linkId: 'pending_group',
        position: Vec2(800, 700),
      );
      final plan = continuationEditCommands(
        project,
        sheetId: 'z_sheet',
        marker: marker,
        isNewMarker: true,
        label: 'Pending',
        createLink: true,
      );
      engine.execute([
        const AddContinuationLink(
          ContinuationLink(id: 'label_owner', label: 'PENDING'),
        ),
      ]);
      final before = engine.project;
      expect(
        () => engine.execute(plan),
        throwsA(_error('duplicate_link_label')),
      );
      expect(engine.project, same(before));
      expect(engine.project.continuationLinkById('pending_group'), isNull);
      expect(
        engine.project.pages.first.continuationById('pending_marker'),
        isNull,
      );
      expect(engine.canRedo, isFalse);
      engine.undo();
      expect(_content(engine.project), _content(project));
      expect(engine.canUndo, isFalse);
      expect(engine.canRedo, isTrue);
    },
  );

  test(
    'final engine validation rejects a stale marker ID without leaving its group',
    () {
      final project = _project();
      final engine = ProjectEngine(project);
      const marker = ContinuationMarker(
        id: 'future_id',
        linkId: 'future_group',
        position: Vec2(800, 700),
      );
      final plan = continuationEditCommands(
        project,
        sheetId: 'z_sheet',
        marker: marker,
        isNewMarker: true,
        label: 'Future',
        createLink: true,
      );
      engine.execute([
        const AddComponent(Component(id: 'future_id', designation: '-K9')),
      ]);
      final before = engine.project;
      expect(() => engine.execute(plan), throwsA(_error('duplicate_id')));
      expect(engine.project, same(before));
      expect(engine.project.continuationLinkById('future_group'), isNull);
      expect(_unrelated(engine.project), _unrelated(before));
      engine.undo();
      expect(_content(engine.project), _content(project));
      expect(engine.canUndo, isFalse);
    },
  );
}

EcadProject _chain(
  List<List<ContinuationFlow>> flows, {
  ContinuationMode mode = ContinuationMode.chain,
}) => EcadProject(
  id: 'project',
  name: 'Synthetic chain',
  continuationLinks: [ContinuationLink(id: 'bus', label: 'L+', mode: mode)],
  pages: [
    for (final (i, items) in flows.indexed)
      Sheet(
        id: 's$i',
        number: '${i + 1}',
        name: 'Sheet $i',
        continuations:
            [
              for (final (j, flow) in items.indexed)
                ContinuationMarker(
                  id: 'm$i$j',
                  linkId: 'bus',
                  position: Vec2(200 + j * 100, 300),
                  flow: flow,
                  direction: j.isEven ? PortSide.left : PortSide.right,
                ),
            ].reversed.toList(),
      ),
  ],
);

List<String> _targets(EcadProject project, String id) =>
    ContinuationIndex(project)
        .targets(sheetId: 's${id[1]}', markerId: id)
        .map((t) => t.marker.id)
        .toList();

void _referenceTests() {
  const incoming = ContinuationFlow.incoming,
      outgoing = ContinuationFlow.outgoing,
      automatic = ContinuationFlow.automatic;
  test(
    'chain skips empty sheets, follows explicit flow and preserves every arrival',
    () {
      final project = _chain([
        [automatic],
        [],
        [incoming, outgoing],
        [incoming, incoming, outgoing],
        [automatic],
      ]);
      requireValidProject(project);
      expect(_targets(project, 'm00'), ['m20']);
      expect(_targets(project, 'm20'), ['m00']);
      expect(_targets(project, 'm21'), ['m30', 'm31']);
      expect(_targets(project, 'm30'), ['m21']);
      expect(_targets(project, 'm31'), ['m21']);
      expect(_targets(project, 'm32'), ['m40']);
      expect(_targets(project, 'm40'), ['m32']);
      final query = ProjectQueries(project).continuations(fromMarkerId: 'm21');
      expect(query.items.map((row) => row.markerId), ['m30', 'm31']);
      final changed = _chain([
        [automatic],
        [automatic, automatic],
        [automatic],
      ]);
      expect(_targets(changed, 'm00'), ['m11']);
      expect(_targets(changed, 'm10'), ['m20']);
      expect(_targets(changed, 'm20'), ['m10']);
    },
  );

  test(
    'compact drawing links are reciprocal across uneven sheets and leave the full list intact',
    () {
      final project = _chain([
        List.filled(5, automatic),
        [],
        [automatic],
        List.filled(8, automatic),
      ], mode: ContinuationMode.all);
      final index = ContinuationIndex(project);
      expect(ContinuationIndex(project), same(index));
      final group = index.occurrences('bus');
      expect(group, hasLength(14));
      final seen = <String>{};
      final stack = [group.first];
      while (stack.isNotEmpty) {
        final marker = stack.removeLast().marker;
        if (!seen.add(marker.id)) continue;
        expect(index.counterparts(marker), hasLength(13));
        final targets = index.drawingTargets(marker);
        expect(targets.length, inInclusiveRange(1, 4));
        for (final target in targets) {
          expect(
            index.drawingTargets(target.marker).map((t) => t.marker.id),
            contains(marker.id),
          );
        }
        stack.addAll(targets);
      }
      expect(seen, hasLength(14));
      final engine = ProjectEngine(project);
      engine.execute([const DeleteContinuationMarker('s3', 'm37')]);
      expect(
        ContinuationIndex(engine.project).drawingTargets(group.first.marker),
        hasLength(12),
      );
      engine.undo();
      expect(
        ContinuationIndex(engine.project).drawingTargets(group.first.marker),
        hasLength(2),
      );
    },
  );

  test(
    'a format-only revision is undoable and a repeated format is a no-op',
    () {
      final original = _chain([
        [outgoing],
        [incoming],
      ]);
      final engine = ProjectEngine(original);
      const change = SetContinuationFormat('{page}');
      engine.execute([change]);
      final changed = engine.project;
      expect(changed.continuationFormat, '{page}');
      expect(changed.revision, original.revision + 1);
      expect(changed.sameContent(original), isFalse);
      engine.execute([change]);
      expect(engine.project, same(changed));
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(original), isTrue);
      expect(engine.canUndo, isFalse);
    },
  );

  test('a repaired incoming peer leaves the separate end warning intact', () {
    final before = _chain([
      [incoming],
      [outgoing],
      [incoming],
    ]);
    final engine = ProjectEngine(before)..execute([
      const AddContinuationMarker(
        's1',
        ContinuationMarker(
          id: 'added',
          linkId: 'bus',
          position: Vec2(420, 310),
          flow: ContinuationFlow.incoming,
        ),
      ),
    ]);
    final old = ProjectFindings(before);
    final delta = ProjectFindings(engine.project).changesSince(old);
    Iterable<ProjectFinding> directions(Iterable<ProjectFinding> findings) =>
        findings.where(
          (f) =>
              f.key.markerId == 'm00' &&
              f.key.code.startsWith('continuation_direction_'),
        );
    expect(
      directions(delta.resolved).single.text,
      Msg.continuationMissingIncoming,
    );
    expect(
      directions(delta.persisting).single.text,
      Msg.continuationNoEarlierSheet,
    );
    expect(directions(delta.introduced), isEmpty);
    final rows =
        ProjectReadTools(before).call('list_findings', {'limit': 20})['items']
            as List;
    expect(
      [
        for (final row in rows)
          if (row['key']['markerId'] == 'm00' &&
              (row['code'] as String).startsWith('continuation_direction_'))
            row['key']['code'],
      ],
      unorderedEquals([
        'continuation_direction_no_earlier_sheet',
        'continuation_direction_missing_incoming',
      ]),
    );
  });

  test('direction warnings retain both the end and adjacent sheet problem', () {
    for (final (pages, id, expected) in [
      (
        [
          [incoming],
          [outgoing],
          [incoming],
        ],
        'm00',
        [Msg.continuationNoEarlierSheet, Msg.continuationMissingIncoming],
      ),
      (
        [
          [outgoing],
          [incoming],
          [outgoing],
        ],
        'm20',
        [Msg.continuationNoLaterSheet, Msg.continuationMissingOutgoing],
      ),
    ]) {
      final problems = validateProject(_chain(pages)).where(
        (d) => d.code.startsWith('continuation_direction_') && d.markerId == id,
      );
      expect(problems.map((d) => d.text), unorderedEquals(expected));
    }
  });

  test(
    'edge arrows are ignored and only contradictory cross-sheet directions warn',
    () {
      List<String?> issues(EcadProject p) =>
          validateProject(p)
              .where(
                (d) =>
                    d.code.startsWith('continuation_direction_') &&
                    d.severity == DiagnosticSeverity.warning,
              )
              .map((d) => d.markerId)
              .toList();
      expect(
        issues(
          _chain([
            [incoming],
            [incoming],
          ]),
        ),
        ['m00'],
      );
      expect(
        issues(
          _chain([
            [outgoing],
            [outgoing],
          ]),
        ),
        ['m10'],
      );
      expect(
        issues(
          _chain([
            [outgoing],
            [outgoing, outgoing],
            [incoming],
          ]),
        ),
        ['m00'],
      );
      expect(
        issues(
          _chain([
            [outgoing],
            [incoming, incoming],
            [incoming],
          ]),
        ),
        ['m20'],
      );
      expect(
        issues(
          _chain([
            [incoming, incoming],
          ]),
        ),
        isEmpty,
      );
      expect(
        issues(
          _chain([
            [incoming],
            [incoming],
          ], mode: ContinuationMode.all),
        ),
        isEmpty,
      );
      final project = _chain([
        [automatic, automatic],
        [automatic],
      ]);
      expect(_targets(project, 'm01'), ['m10']);
      expect(_targets(project, 'm10'), ['m00', 'm01']);
      expect(issues(project), isEmpty);
      expect(
        _targets(
          _chain([
            [incoming, incoming],
          ]),
          'm00',
        ),
        ['m01'],
      );
    },
  );

  test('explicit pairs have at most two members per net across sheets', () {
    final base = _chain([
      [automatic, automatic],
      [automatic, automatic],
    ], mode: ContinuationMode.pairs);
    final net = base.continuationLinks.single;
    final other = net.copyWith(id: 'anotherNet', label: 'Other');
    final valid = base.copyWith(
      continuationLinks: [net, other],
      pages: [
        for (final (i, sheet) in base.pages.indexed)
          sheet.copyWith(
            continuations: [
              for (final marker in sheet.continuations)
                marker.copyWith(
                  linkId: i == 0 ? net.id : other.id,
                  pairGroup: 'pair',
                ),
            ],
          ),
      ],
    );
    final engine = ProjectEngine(EcadProject.fromJson(valid.toJson()));
    final page = valid.pages.last;
    final third = page.continuations.first.copyWith(
      linkId: net.id,
      pairGroup: 'pair',
    );
    final broken = valid.copyWith(
      pages: [
        valid.pages.first,
        page.copyWith(continuations: [third, page.continuations.last]),
      ],
    );
    final invalid = throwsA(
      isA<EcadException>().having(
        (error) => error.code,
        'code',
        'invalid_continuation_pair',
      ),
    );
    expect(() => ProjectEngine(EcadProject.fromJson(broken.toJson())), invalid);
    expect(
      () => engine.execute([UpdateContinuationMarker(page.id, third)]),
      invalid,
    );
    expect(engine.canUndo, isFalse);
    final diagnostic = validateProject(
      broken,
    ).singleWhere((d) => d.code == 'invalid_continuation_pair');
    expect(diagnostic.sheetId, page.id);
    expect(diagnostic.markerId, third.id);
    expect(diagnostic.text.render('cs'), contains('nejvýše dvě'));
    expect(diagnostic.text.render('en'), contains('at most two'));
  });

  test(
    'all, star and pairs use sheet and drawing order and detect an unmatched pair',
    () {
      EcadProject group(ContinuationMode mode) => _chain([
        [automatic, automatic],
        [automatic, automatic],
      ], mode: mode);
      expect(_targets(group(ContinuationMode.all), 'm01'), [
        'm00',
        'm10',
        'm11',
      ]);
      expect(_targets(group(ContinuationMode.star), 'm00'), [
        'm01',
        'm10',
        'm11',
      ]);
      expect(_targets(group(ContinuationMode.star), 'm11'), ['m00']);
      final engine = ProjectEngine(group(ContinuationMode.pairs));
      expect(_targets(engine.project, 'm00'), ['m01']);
      expect(_targets(engine.project, 'm01'), ['m00']);
      expect(_targets(engine.project, 'm11'), ['m10']);
      engine.execute([const DeleteContinuationMarker('s1', 'm10')]);
      expect(_targets(engine.project, 'm11'), isEmpty);
      expect(
        validateProject(
          engine.project,
        ).singleWhere((d) => d.code == 'orphan_continuation').markerId,
        'm11',
      );
    },
  );

  test(
    'equal names in two scopes survive rename, reorder, deletion and undo',
    () {
      final base = _chain([
        [automatic],
        [automatic],
        [automatic],
      ]);
      final engine = ProjectEngine(base);
      for (final (i, page) in base.pages.indexed) {
        engine.execute(
          continuationEditCommands(
            engine.project,
            sheetId: page.id,
            marker: ContinuationMarker(
              id: 'b$i',
              linkId: 'other',
              position: const Vec2(400, 200),
            ),
            isNewMarker: true,
            label: 'L+',
            scope: 'B',
            createLink: i == 0,
            mode: ContinuationMode.chain,
          ),
        );
      }
      expect(
        () => ProjectResolver(
          engine.project,
        ).endpointByDesignation(null, 'L+', forNet: true),
        throwsA(_error('ambiguous_port')),
      );
      expect(
        ConnectivityIndex.build(engine.project).connected(
          const ElectricalNode.link('bus'),
          const ElectricalNode.link('other'),
        ),
        isFalse,
      );
      engine.execute([
        const UpdateContinuationLink(
          ContinuationLink(
            id: 'other',
            label: 'L-',
            scope: 'B',
            mode: ContinuationMode.chain,
          ),
        ),
        ReorderSheets(['s2', 's0', 's1']),
      ]);
      expect(_targets(engine.project, 'm20'), ['m00']);
      expect(_targets(engine.project, 'b2'), ['b0']);
      engine.execute([const DeleteContinuationMarker('s0', 'b0')]);
      expect(_targets(engine.project, 'b2'), ['b1']);
      expect(_targets(engine.project, 'm20'), ['m00']);
      engine.undo();
      expect(_targets(EcadProject.fromJson(engine.project.toJson()), 'b2'), [
        'b0',
      ]);
      expect(
        () => engine.execute([
          const UpdateContinuationLink(
            ContinuationLink(id: 'other', label: 'L+'),
          ),
        ]),
        throwsA(isA<EcadException>()),
      );
    },
  );

  test(
    'reference patterns resolve the local device and pin, omit missing fields and defaults',
    () {
      final engine = ProjectEngine(_project());
      final first = engine.project.pages.first;
      final marker = first.continuations.first;
      String show(ContinuationMarker source, {Vec2? at}) {
        final resolver = ProjectResolver(engine.project);
        final target = resolver.continuationTargets(marker).last;
        return ContinuationText(resolver).reference(
          first,
          source,
          ContinuationTarget(
            sheet: target.sheet,
            marker: target.marker.copyWith(position: at),
          ),
        );
      }

      expect(engine.project.toJson(), isNot(contains('continuationFormat')));
      final ref = show(marker);
      expect(ref, '=TEST+RIGHT&DOC/01 · B3');
      engine.execute([
        EcadCommand.fromJson(
          const SetContinuationFormat('{device}:{pin} {ref}').toJson(),
        ),
      ]);
      expect(show(marker), '-right:a1 $ref');
      expect(
        show(marker.copyWith(referenceFormat: '{device.short}:{pin}')),
        '-right:a1',
      );
      expect(show(marker.copyWith(referenceFormat: '{page}.{column}')), '01.3');
      for (final p in [const Vec2(-10, 300), const Vec2(300, 800)]) {
        expect(
          show(marker.copyWith(referenceFormat: '{page}.{column}'), at: p),
          '01',
        );
        expect(
          show(marker.copyWith(referenceFormat: '{ref}'), at: p),
          '=TEST+RIGHT&DOC/01',
        );
      }
      engine.execute([
        UpdateContinuationMarker(
          first.id,
          marker.copyWith(referenceFormat: engine.project.continuationFormat),
        ),
      ]);
      expect(
        engine.project.pages.first.continuations.first.toJson(),
        isNot(contains('referenceFormat')),
      );
      expect(
        EcadProject.fromJson(engine.project.toJson()).continuationFormat,
        '{device}:{pin} {ref}',
      );
      engine.execute([const DeleteWire('a_sheet', 'wire_right')]);
      expect(show(marker), '-right:a1 $ref');
      engine.execute([
        DeleteDevices('a_sheet', {'right'}),
      ]);
      expect(show(marker), ref);
    },
  );

  test(
    'a target uses its frame columns and loses the separator when zones are off',
    () {
      final base = _project();
      final template = FrameTemplates.builtin.copyWith(
        zones: const FrameZones(columns: 10),
      );
      final engine = ProjectEngine(base)
        ..execute([UpdateFrameTemplate(template)]);
      String text() {
        final resolver = ProjectResolver(engine.project);
        final sheet = engine.project.pages.first;
        final marker = sheet.continuations.first;
        return ContinuationText(
          resolver,
        ).reference(sheet, marker, resolver.continuationTargets(marker).last);
      }

      expect(text(), '=TEST+RIGHT&DOC/01 · A3');
      engine.execute([
        UpdateFrameTemplate(
          template.copyWith(
            zones: template.zones.copyWith(numbering: FrameNumbering.project),
          ),
        ),
      ]);
      expect(text(), '=TEST+RIGHT&DOC/01 · A13');
      engine.execute([const SetContinuationFormat('{page}.{column}')]);
      expect(text(), '01.13');
      engine.execute([const SetContinuationFormat('{ref}')]);
      engine.execute([
        const SetSheetFrame('a_sheet', FrameChoice.inherit(zones: false)),
      ]);
      expect(text(), '=TEST+RIGHT&DOC/01');
      engine.execute([const SetSheetFrame('a_sheet', FrameChoice.none())]);
      expect(text(), '=TEST+RIGHT&DOC/01');
    },
  );

  test(
    'a wire section follows a continuation without copying its manual value',
    () {
      final p = _project();
      final engine = ProjectEngine(p);
      engine.execute([
        UpdateWire(
          'z_sheet',
          p.pages.first.wires.single.copyWith(crossSectionMm2: 1.5),
        ),
      ]);
      final saved = EcadProject.fromJson(engine.project.toJson());
      final remote = saved.pages.last.wires.single;
      expect(remote.crossSectionMm2, isNull);
      expect(ConnectivityIndex.build(saved).crossSectionMm2(remote), 1.5);
      engine.execute([
        UpdateContinuationMarker(
          'a_sheet',
          saved.pages.last.continuations.single.copyWith(linkId: 'earth'),
        ),
      ]);
      expect(
        ConnectivityIndex.build(engine.project).crossSectionMm2(remote),
        isNull,
      );
    },
  );

  test(
    'a side or turn resets manual anchors and changing a selection takes one undo step',
    () {
      final p = _chain([
        [automatic, automatic],
      ]);
      final page = p.pages.first;
      final markers = [
        for (final m in page.continuations)
          m.copyWith(
            direction: PortSide.top,
            nameAnchor: const Vec2(4, 5),
            referenceAnchor: const Vec2(6, 7),
          ),
      ];
      final engine = ProjectEngine(
        p.copyWith(pages: [page.copyWith(continuations: markers)]),
      );
      final ids = markers.map((m) => m.id);
      Sheet current() => engine.project.pages.single;
      engine.execute(
        continuationStyleCommands(current(), ids, side: ContinuationSide.above),
      );
      for (final m in current().continuations) {
        expect(m.nameAnchor, isNull);
        expect(m.referenceAnchor, isNull);
        expect(m.textSide, ContinuationSide.above);
      }
      engine.execute(continuationStyleCommands(current(), ids, along: true));
      final turned = current().continuations.first;
      expect(turned.nameAngle, 90);
      expect(turned.referenceAngle, 90);
      expect(turned.textSide, ContinuationSide.automatic);
      expect(turned.placeTexts(side: ContinuationSide.automatic).nameAngle, 90);
      expect(turned.placeTexts(side: ContinuationSide.left).nameAngle, 0);
      expect(
        turned
            .copyWith(nameAnchor: const Vec2(1, 2))
            .placeTexts(along: false)
            .nameAnchor,
        const Vec2(1, 2),
      );
      final custom = turned.copyWith(
        nameAngle: 270,
        referenceAngle: 45,
        referenceAnchor: const Vec2(5, 5),
      );
      engine.execute([
        EcadCommand.fromJson(
          UpdateContinuationMarker(page.id, custom).toJson(),
        ),
      ]);
      expect(
        EcadProject.fromJson(
          engine.project.toJson(),
        ).pages.first.continuations.first.toJson(),
        custom.toJson(),
      );
      engine.undo();
      engine.undo();
      engine.undo();
      expect(
        current().toJson(),
        page.copyWith(continuations: markers).toJson(),
      );
      engine.execute(continuationStyleCommands(current(), ids, flow: incoming));
      expect(
        continuationStyleCommands(current(), ids, flow: incoming),
        isEmpty,
      );
      expect(current().continuations.every((m) => m.flow == incoming), isTrue);
      engine.undo();
      expect(current().continuations.every((m) => m.flow == automatic), isTrue);
    },
  );

  test(
    'a horizontal marker retains vertical preferences until the label is edited',
    () {
      final source = _chain([
        [automatic, automatic],
      ]);
      final page = source.pages.first;
      final a = page.continuations.first.copyWith(
        direction: PortSide.top,
        nameAngle: 90,
        referenceAngle: 270,
      );
      final flat = a.facing(PortSide.left);
      final next = page.copyWith(
        continuations: [flat, page.continuations.last],
      );
      final command = UpdateContinuationMarker(page.id, flat);
      final engine = ProjectEngine(source)
        ..execute([EcadCommand.fromJson(command.toJson())]);
      final saved =
          EcadProject.fromJson(
            engine.project.toJson(),
          ).pages.first.continuations.first;
      expect(saved.facing(PortSide.top).toJson(), a.toJson());
      final pinned = saved.copyWith(
        nameAnchor: const Vec2(10, 20),
        nameAngle: 45,
      );
      expect(pinned.validTextAngles, isTrue);
      final vertical = pinned.facing(PortSide.bottom);
      expect((vertical.nameAngle, vertical.referenceAngle), (45, 270));
      final reset =
          continuationStyleCommands(next, [
            flat.id,
          ], along: false).single.marker;
      expect(reset.facing(PortSide.top).referenceAngle, 0);
      expect(
        flat.copyWith(verticalReferenceAngle: 60).validTextAngles,
        isFalse,
      );
      expect(a.copyWith(verticalNameAngle: 90).validTextAngles, isFalse);
    },
  );

  test('mixed placements and unsupported turns fail atomically', () {
    final p = _chain([
      [automatic, automatic],
    ]);
    final page = p.pages.first;
    final horizontal = page.continuations.first;
    final vertical = page.continuations.last.copyWith(
      direction: PortSide.bottom,
    );
    final mixed = page.copyWith(continuations: [vertical, horizontal]);
    expect(
      () => continuationStyleCommands(mixed, [
        vertical.id,
        horizontal.id,
      ], along: true),
      throwsA(_error('invalid_label')),
    );
    expect(
      () => vertical.placeTexts(side: ContinuationSide.left, along: true),
      throwsA(_error('invalid_label')),
    );
    final engine = ProjectEngine(p);
    for (final m in [
      horizontal.copyWith(nameAngle: 90),
      vertical.copyWith(referenceAngle: 45),
      vertical.copyWith(nameAngle: 90, textSide: ContinuationSide.left),
    ]) {
      expect(
        () => engine.execute([UpdateContinuationMarker(page.id, m)]),
        throwsA(isA<EcadException>()),
      );
      expect(engine.canUndo, isFalse);
    }
    expect(
      () => ContinuationMarker.fromJson({
        ...vertical.toJson(),
        'flow': 'sideways',
      }),
      throwsA(_error('invalid_schema')),
    );
    expect(
      () => ContinuationMarker.fromJson({
        ...vertical.toJson(),
        'referenceAngle': 400,
      }),
      throwsA(_error('invalid_schema')),
    );
    expect(
      vertical.toJson().keys,
      unorderedEquals(['id', 'linkId', 'position', 'direction', 'glyph']),
    );
  });
}

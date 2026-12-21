// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

const _relay = 'component_relay';

EcadProject _twoRelays() {
  final demo = DemoProject.create();
  final second = createBuiltinComponent(
    componentId: 'other',
    deviceId: 'other_coil',
    kind: DeviceKind.coil,
    designation: '-K2',
    position: const Vec2(700, 250),
  );
  final first = demo.pages.first;
  return demo.copyWith(
    components: [...demo.components, second.component],
    pages: [
      first.copyWith(devices: [...first.devices, second.device]),
      ...demo.pages.skip(1),
    ],
  );
}

Matcher _fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void _sameWiring(EcadProject before, EcadProject after) {
  final a = ProjectQueries(before);
  final b = ProjectQueries(after);
  expect(b.ports(_relay).items, a.ports(_relay).items);
  expect(b.terminals(_relay).items, a.terminals(_relay).items);
  final nets = a.terminals(_relay).items.map((t) => t.netId).nonNulls.toSet();
  expect(nets, isNotEmpty);
  for (final net in nets) {
    expect(b.netWires(net).items, a.netWires(net).items);
    expect(b.netTerminals(net).items, a.netTerminals(net).items);
  }
  expect(
    ConnectivityIndex.build(after).portNodes,
    ConnectivityIndex.build(before).portNodes,
  );
}

void main() {
  test(
    'a change of main occurrence leaves routes, nets and other views intact',
    () {
      final demo = DemoProject.create();
      final coil = demo.pages.first;
      final initial = demo.copyWith(
        pages: [
          coil.copyWith(
            devices: [coil.devices.single.copyWith(isMainFunction: true)],
            wires: [
              coil.wires.single.copyWith(
                waypoints: const [Vec2(350, 160), Vec2(350, 190)],
              ),
            ],
          ),
          ...demo.pages.skip(1),
        ],
      );
      final other = initial.pages[1];
      final contact = other.devices.first;
      final conflicting = initial.copyWith(
        pages: [
          initial.pages.first,
          other.copyWith(
            devices: [
              contact.copyWith(isMainFunction: true),
              other.devices.last,
            ],
          ),
          ...initial.pages.skip(2),
        ],
      );
      final duplicate = validateProject(
        conflicting,
      ).singleWhere((d) => d.code == 'duplicate_main_function');
      expect(duplicate.deviceId, contact.id);
      expect(duplicate.functionId, contact.functionId);

      final engine = ProjectEngine(initial);
      const promote = SetMainFunction('sheet_contact', 'dev_contact');
      engine.execute([promote]);
      final changed = engine.project;
      expect(
        validateProject(changed).map((d) => d.code),
        isNot(contains('duplicate_main_function')),
      );
      expect(changed.pages.first.devices.single.isMainFunction, isFalse);
      expect(changed.pages[1].devices.first.isMainFunction, isTrue);
      expect(changed.pages[1].devices.last, same(other.devices.last));
      for (final (i, page) in initial.pages.indexed) {
        if (i >= 2) expect(changed.pages[i], same(page));
        expect(changed.pages[i].wires, page.wires);
      }
      _sameWiring(initial, changed);
      final queries = ProjectQueries(changed);
      expect(
        queries.crossReferences('dev_reference').items.first.deviceId,
        contact.id,
      );
      expect(
        queries.occurrences(_relay).items.singleWhere((o) => o.isMain).deviceId,
        contact.id,
      );
      engine.execute([promote]);
      expect(engine.project, same(changed));
      expect(engine.undo(), isTrue);
      expect(engine.canUndo, isFalse);
      expect(engine.project.sameContent(initial), isTrue);
      expect(engine.redo(), isTrue);
      expect(engine.project.sameContent(changed), isTrue);
    },
  );

  test('choosing a main occurrence does not hide repeated wiring', () {
    final demo = DemoProject.create();
    final page = demo.pages[1];
    final repeated = page.devices.last.copyWith(mode: OccurrenceMode.wiring);
    final engine = ProjectEngine(
      demo.copyWith(
        pages: [
          demo.pages.first,
          page.copyWith(devices: [page.devices.first, repeated]),
          ...demo.pages.skip(2),
        ],
      ),
    );
    final before = engine.project;
    engine.execute([SetMainFunction(page.id, repeated.id)]);
    _sameWiring(before, engine.project);
    for (final project in [before, engine.project]) {
      final warnings = validateProject(
        project,
      ).where((d) => d.code == 'repeated_wiring_terminal');
      expect(warnings.map((d) => d.portLabel), unorderedEquals(['A1', 'A2']));
    }
    expect(ProjectResolver(engine.project).isMainFunction(repeated), isTrue);
    _oneRelay(engine.project);
  });

  test('a role transfer uses the current occurrences of the batch', () {
    final initial = DemoProject.create();
    final engine = ProjectEngine(initial);
    final extra = initial.pages[1].devices.last.copyWith(id: 'extra');
    engine.execute([
      const SetMainFunction('sheet_contact', 'dev_contact'),
      AddDevice('sheet_control', extra),
      SetMainFunction('sheet_control', extra.id),
    ]);
    final occurrences =
        ProjectQueries(engine.project).occurrences(_relay).items;
    expect(occurrences.singleWhere((o) => o.isMain).deviceId, extra.id);
    expect(engine.project.pages[1].devices.first.isMainFunction, isFalse);
    _sameWiring(initial, engine.project);
    engine.undo();
    expect(engine.canUndo, isFalse);
    expect(
      () => engine.execute([
        DeleteDevices('sheet_contact', {'dev_reference'}),
        const SetMainFunction('sheet_contact', 'dev_reference'),
      ]),
      throwsA(isA<EcadException>()),
    );
    expect(engine.project.sameContent(initial), isTrue);
    expect(engine.redo(), isTrue);
    expect(
      ProjectResolver(engine.project).mainOccurrence(_relay)!.device.id,
      extra.id,
    );
  });

  test(
    'a function and its bound terminals must belong to the selected piece',
    () {
      final initial = _twoRelays();
      final first = initial.pages.first;
      final other = first.devices.last;
      final engine = ProjectEngine(initial);
      for (final mode in OccurrenceMode.values) {
        for (final (code, invalid) in [
          (
            'missing_function',
            other.copyWith(functionId: 'function_coil', mode: mode),
          ),
          (
            'invalid_port_binding',
            other.copyWith(symbol: first.devices.first.symbol, mode: mode),
          ),
        ]) {
          final broken = initial.copyWith(
            pages: [
              first.copyWith(devices: [first.devices.first, invalid]),
              ...initial.pages.skip(1),
            ],
          );
          final issues = validateProject(broken).where((d) => d.code == code);
          if (code == 'invalid_port_binding') {
            expect(
              issues.map((d) => d.parameters),
              unorderedEquals([
                {'portId': 'a1', 'terminalId': 'terminal_a1'},
                {'portId': 'a2', 'terminalId': 'terminal_a2'},
              ]),
            );
          } else {
            expect(issues, hasLength(1));
          }
          for (final issue in issues) {
            expect(issue.sheetId, first.id);
            expect(issue.componentId, other.componentId);
            expect(issue.deviceId, other.id);
            expect(issue.functionId, invalid.functionId);
          }
          expect(
            () => engine.execute([UpdateDevice(first.id, invalid)]),
            _fails(code),
          );
        }
      }
      final piece = initial.components.last;
      final model = piece.electrical!;
      final foreign = model.functions.single.copyWith(
        terminalIds: ['terminal_a1', 'terminal_a2', 'terminal_a1'],
      );
      final invalid = piece.copyWith(
        electrical: model.copyWith(functions: [foreign]),
      );
      final issues = validateProject(
        initial.copyWith(
          components: [
            ...initial.components.where((c) => c.id != piece.id),
            invalid,
          ],
        ),
      ).where((d) => d.code == 'invalid_function_terminals');
      expect(issues.map((d) => d.parameters), [
        {'terminalId': 'terminal_a1'},
        {'terminalId': 'terminal_a2'},
        {'terminalId': 'terminal_a1'},
      ]);
      expect(issues.last.text.key, 'duplicateFunctionTerminal');
      for (final issue in issues) {
        expect(issue.componentId, piece.id);
        expect(issue.functionId, foreign.id);
      }
      expect(
        () => engine.execute([UpdateComponent(invalid)]),
        _fails('invalid_function_terminals'),
      );
      expect(engine.project, same(initial));
      expect(engine.canUndo, isFalse);
    },
  );

  test(
    'catalogue diagnostics distinguish missing, unknown and split ports',
    () {
      final project = DemoProject.create();
      final sheet = project.pages.first;
      final device = sheet.devices.single;
      Iterable<Map<String, Object>> errors(
        DeviceKind kind,
        Map<String, String> bindings,
      ) {
        final invalid = device.copyWith(
          symbol: BuiltinSymbolSpec(kind: kind, bindings: bindings),
        );
        return validateProject(
              project.copyWith(
                pages: [
                  sheet.copyWith(devices: [invalid], wires: []),
                  ...project.pages.skip(1),
                ],
              ),
            )
            .where((d) => d.code == 'invalid_port_binding')
            .map((d) => d.parameters);
      }

      expect(errors(DeviceKind.coil, {'a1': 'terminal_a1', 'other': 'wrong'}), [
        {'portId': 'a2'},
        {'portId': 'other', 'terminalId': 'wrong'},
      ]);
      final pair = definitionFor(DeviceKind.plugPair).ports;
      expect(
        errors(DeviceKind.plugPair, {
          pair.first.id: 'terminal_a1',
          pair.last.id: 'terminal_a2',
        }),
        [
          {'portId': pair.first.id, 'terminalId': 'terminal_a1'},
          {'portId': pair.last.id, 'terminalId': 'terminal_a2'},
        ],
      );
    },
  );

  test(
    'a reference shares terminal data but adds no ports or edges to the net',
    () {
      final initial = DemoProject.create();
      final second = initial.pages[1];
      final reference = second.devices.last;
      final engine = ProjectEngine(initial);
      engine.execute([
        DeleteDevices(second.id, {reference.id}),
      ]);
      _sameWiring(initial, engine.project);
      final overview = Sheet(
        id: 'overview',
        number: '04',
        name: 'Overview',
        type: SheetType.singleLine,
        devices: [reference],
      );
      engine.execute([AddSheet(overview)]);
      final piece = engine.project.components.first;
      final model = piece.electrical!;
      engine.execute([
        UpdateComponent(
          piece.copyWith(
            electrical: model.copyWith(
              terminals: [
                model.terminals.first.copyWith(
                  designation: 'X1',
                  signal: 'CTRL',
                ),
                ...model.terminals.skip(1),
              ],
            ),
          ),
        ),
      ]);
      final project = engine.project;
      final resolver = ProjectResolver(project);
      final main = resolver.port(project.pages.first.devices.single, 'a1')!;
      final copy = resolver.port(project.pages.last.devices.single, 'a1')!;
      expect(main.node, copy.node);
      expect(main.label, 'X1');
      expect(copy.label, main.label);
      expect(copy.signal, 'CTRL');
      expect(copy.connectable, isFalse);
      expect(
        ConnectivityIndex.build(project).portNodes,
        isNot(contains(copy.ref)),
      );
      final row = ProjectQueries(project)
          .occurrences(_relay)
          .items
          .singleWhere((o) => o.deviceId == reference.id);
      expect(row.functionId, 'function_coil');
      expect(row.mode, OccurrenceMode.reference);
      expect(row.sheetId, overview.id);
      final reads = ProjectReadTools(project);
      final occurrences =
          reads.call('list_occurrences', {'componentId': _relay})['items']
              as List;
      final listed = occurrences.singleWhere(
        (o) => o['deviceId'] == reference.id,
      );
      expect(listed['functionId'], row.functionId);
      expect(listed['sheetId'], row.sheetId);
      expect(listed['mode'], row.mode.name);
      final ports =
          reads.call('list_wiring_ports', {
                'componentId': _relay,
                'terminalId': 'terminal_a1',
              })['items']
              as List;
      expect(ports.single['endpoint'], main.ref.toJson());
      final bad = second.copyWith(
        wires: [second.wires.single.copyWith(to: copy.ref)],
      );
      final issue = validateProject(
        initial.copyWith(
          pages: [initial.pages.first, bad, ...initial.pages.skip(2)],
        ),
      ).singleWhere((d) => d.code == 'reference_endpoint');
      expect(issue.sheetId, second.id);
      expect(issue.wireId, second.wires.single.id);
      expect(issue.deviceId, reference.id);
      expect(issue.functionId, reference.functionId);
      expect(issue.componentId, _relay);
      expect(
        () => ProjectEngine(initial).execute([UpdateSheet(bad)]),
        _fails('reference_endpoint'),
      );
    },
  );

  test(
    'two separately drawn poles share one piece and one mounting placement',
    () {
      final demo = DemoProject.create();
      final contact = demo.pages[1].devices.first;
      final piece = demo.components.first;
      final model = piece.electrical!;
      final second = contact.copyWith(
        id: 'pole_2',
        functionId: 'function_2',
        position: const Vec2(800, 250),
        symbol: BuiltinSymbolSpec(
          kind: DeviceKind.contactNo,
          bindings: {'in': 'terminal_23', 'out': 'terminal_24'},
        ),
      );
      final engine = ProjectEngine(demo);
      engine.execute([
        UpdateComponent(
          piece.copyWith(
            electrical: model.copyWith(
              terminals: [
                ...model.terminals,
                const ComponentTerminal(id: 'terminal_23', designation: '23'),
                const ComponentTerminal(id: 'terminal_24', designation: '24'),
              ],
              functions: [
                ...model.functions,
                model.functions.last.copyWith(
                  id: second.functionId,
                  terminalIds: ['terminal_23', 'terminal_24'],
                ),
              ],
            ),
          ),
        ),
        AddDevice('sheet_contact', second),
        AddSheet(demo.pages[2].copyWith(id: 'detail', number: '04')),
      ]);
      final project = engine.project;
      final queries = ProjectQueries(project);
      final use = queries.components(componentId: _relay).items.single;
      expect(use.occurrences, 4);
      expect(use.mountingViews, 2);
      final mounting = queries.mounting(_relay).items;
      expect(mounting.map((o) => o.placementId).toSet(), {'placement_relay'});
      expect(mounting.map((o) => o.sheetId), ['detail', 'sheet_mounting']);
      final occurrences = queries.occurrences(_relay).items;
      expect(occurrences.map((o) => o.functionId).toSet(), {
        'function_coil',
        'function_contact',
        'function_2',
      });
      expect(occurrences.singleWhere((o) => o.isMain).deviceId, 'dev_coil');
      expect(
        validateProject(project).map((d) => d.code),
        isNot(contains('repeated_wiring_terminal')),
      );
      final layout = project.mountingLayouts.single;
      final duplicate = layout.copyWith(
        id: 'second_layout',
        placements: [layout.placements.single.copyWith(id: 'other_place')],
      );
      final issue = validateProject(
        project.copyWith(mountingLayouts: [layout, duplicate]),
      ).singleWhere((d) => d.code == 'duplicate_placement');
      expect(issue.layoutId, duplicate.id);
      expect(issue.componentId, _relay);
      expect(
        () => engine.execute([AddMountingLayout(duplicate)]),
        _fails('duplicate_placement'),
      );
      expect(engine.project, same(project));
      _oneRelay(project);
    },
  );

  test(
    'procurement can depend on a piece without a drawing or a placement',
    () {
      final seed = DemoProject.create();
      final child = seed.components[1].copyWith(
        procurement: const Procurement(
          source: ProcurementSource.included,
          includedInComponentId: _relay,
        ),
      );
      final engine = ProjectEngine(
        seed.copyWith(
          components: [seed.components.first, child],
          pages: [seed.pages.last],
          mountingLayouts: [],
        ),
      );
      expect(ProjectResolver(engine.project).componentInUse(_relay), isTrue);
      engine.execute([UpdateComponent(seed.components[1])]);
      expect(ProjectResolver(engine.project).componentInUse(_relay), isFalse);
      engine.execute([const DeleteComponent(_relay)]);
      expect(
        ProjectQueries(engine.project).components(componentId: _relay).items,
        isEmpty,
      );
    },
  );

  for (final removeSheets in [false, true]) {
    test(
      'removing the last ${removeSheets ? 'sheet' : 'occurrence'} keeps the physical piece',
      () {
        final initial = DemoProject.create();
        final engine = ProjectEngine(initial);
        engine.execute([
          for (final page in initial.pages.take(2))
            if (removeSheets)
              DeleteSheet(page.id)
            else
              DeleteDevices(page.id, page.devices.map((d) => d.id).toSet()),
          const DeleteSheet('sheet_mounting'),
        ]);
        final empty = engine.project;
        final queries = ProjectQueries(empty);
        expect(queries.occurrences(_relay).items, isEmpty);
        expect(queries.ports(_relay).items, isEmpty);
        expect(
          queries
              .components(componentId: _relay, represented: false)
              .items
              .single
              .articleId,
          'article_relay',
        );
        expect(queries.mounting(_relay).items.single.sheetId, isNull);
        final resolver = ProjectResolver(empty);
        expect(resolver.mainOccurrence(_relay), isNull);
        expect(resolver.componentInUse(_relay), isTrue);
        expect(
          resolver.components[_relay]!.electrical,
          same(initial.components.first.electrical),
        );
        _oneRelay(empty);
        expect(
          () => engine.execute([const DeleteComponent(_relay)]),
          _fails('invalid_placement'),
        );
        expect(engine.project, same(empty));
        engine.undo();
        expect(engine.project.sameContent(initial), isTrue);
        expect(engine.canUndo, isFalse);
        engine.redo();
        expect(engine.project.sameContent(empty), isTrue);
      },
    );
  }

  test(
    'swapping designations preserves the owners of functions, parts and mounting through history',
    () {
      final initial = _twoRelays();
      final engine = ProjectEngine(initial);
      final relay = initial.components.first;
      final other = initial.components.last;
      final renamed = relay.copyWith(designation: other.designation);
      expect(
        () => engine.execute([UpdateComponent(renamed)]),
        _fails('duplicate_designation'),
      );
      expect(engine.project, same(initial));
      engine.execute([
        UpdateComponent(renamed),
        UpdateComponent(other.copyWith(designation: relay.designation)),
      ]);
      void check(String designation) {
        final project = engine.project;
        final queries = ProjectQueries(project);
        expect(
          queries.components(designation: designation).items.single.componentId,
          _relay,
        );
        expect(
          queries.occurrences(_relay).items,
          ProjectQueries(initial).occurrences(_relay).items,
        );
        expect(
          queries.occurrences(other.id).items.single.deviceId,
          'other_coil',
        );
        expect(ProjectResolver(project).componentInUse(other.id), isTrue);
        _oneRelay(project, designation: designation);
        _sameWiring(initial, project);
      }

      check('-K2');
      engine.undo();
      expect(engine.canUndo, isFalse);
      check('-K1');
      engine.redo();
      check('-K2');
    },
  );
}

void _oneRelay(EcadProject project, {String designation = '-K1'}) {
  final bom = buildBom(project);
  final row = bom.components.singleWhere((r) => r.component.id == _relay);
  expect(row.placementId, 'placement_relay');
  final article = bom.articles.singleWhere(
    (a) => a.articleId == 'article_relay',
  );
  expect(article.componentIds, [_relay]);
  expect(article.designations, [designation]);
  expect(article.installed.knownBaseUnits, 1);
  expect(article.toPurchase.knownBaseUnits, 1);
}

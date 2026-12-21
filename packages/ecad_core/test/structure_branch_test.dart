// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Adapted scenarios from OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

const _relay = 'component_relay';

StructureContext _context() => StructureContext(
  functionPath: ['F', 'F1', 'Feed'],
  locationPath: ['L', 'L1', 'Bay/3'],
  productPath: ['P', 'P1', 'Box'],
);

ComponentReference _ref(StructureContext context, String local) =>
    ComponentReference(context: context, localDesignation: local);

EcadProject _book() {
  final demo = DemoProject.create();
  final here = _context();
  final elsewhere = StructureContext(
    functionPath: ['F10'],
    locationPath: ['L10'],
    productPath: ['P10'],
  );
  final terminal = createTerminalComponent(
    componentId: 'terminal',
    deviceId: 'symbol',
    stripId: 'strip',
    number: '7',
    position: const Vec2(700, 300),
  );
  return demo.copyWith(
    pages: [
      demo.pages.first.copyWith(structure: here, documentCode: 'DOC'),
      demo.pages[1].copyWith(structure: elsewhere, number: '01'),
      ...demo.pages.skip(2),
    ],
    components: [
      demo.components.first.copyWith(
        designation: null,
        reference: _ref(here, 'K1'),
      ),
      ...demo.components.skip(1),
      Component(id: 'other', reference: _ref(elsewhere, 'K1')),
      terminal.component,
      const Component(id: 'literal', designation: ' =F=F1+L-P1-K 2 '),
    ],
    terminalStrips: [TerminalStrip(id: 'strip', reference: _ref(here, 'X1'))],
  );
}

EcadProject _reopen(EcadProject project) =>
    EcadProject.fromJson(jsonDecode(jsonEncode(project.toJson())));

void _checkViews(EcadProject project, StructureContext expected) {
  final resolver = ProjectResolver(project);
  final page = project.pages.first;
  final relay = resolver.components[_relay]!;
  final prefix = expected.prefix;
  expect(page.structure, expected);
  expect(fullPageDesignation(page), '${prefix}&DOC/01');
  expect(resolver.fullDesignation(relay), '$prefix-K1');
  expect(resolver.relativeDesignation(relay, page.structure), '-K1');
  expect(
    resolver.relativeDesignation(relay, project.pages[1].structure),
    '$prefix-K1',
  );
  expect(
    resolver.fullDesignation(resolver.components['terminal']!),
    '$prefix-X1:7',
  );
  expect(resolver.components['literal']!.designation, ' =F=F1+L-P1-K 2 ');
  final query = ProjectQueries(project);
  expect(
    query.components(designation: ' $prefix-k1 ').items.single.componentId,
    _relay,
  );
  expect(
    query.components(designation: '$prefix-X1:7').items.single.stripId,
    'strip',
  );
  expect(query.components(designation: '-K1').items, isEmpty);
  expect(
    query.occurrences(_relay).items.map((o) => o.deviceId),
    unorderedEquals(['dev_coil', 'dev_contact', 'dev_reference']),
  );
  final bom = buildBom(project);
  expect(
    bom.articles
        .singleWhere((a) => a.articleId == 'article_relay')
        .designations,
    ['$prefix-K1'],
  );
  expect(
    bom.components.singleWhere((c) => c.component.id == _relay).placementId,
    'placement_relay',
  );
}

Matcher _fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void _rejectBatch(EcadProject project, EcadCommand command, String code) {
  final engine =
      ProjectEngine(project)
        ..execute([const RenameProject('Saved edit')])
        ..execute([const RenameProject('Redo target')])
        ..undo();
  final before = engine.project;
  expect(
    () => engine.execute([const RenameProject('Partial edit'), command]),
    _fails(code),
  );
  expect(engine.project, same(before));
  expect(engine.undoHistory, hasLength(1));
  expect(engine.redoHistory, hasLength(1));
  expect(engine.redo(), isTrue);
  expect(engine.project.name, 'Redo target');
}

void main() {
  for (final aspect in StructureAspect.values) {
    final path = _context().paths[aspect.index];
    for (final (level, code) in path.indexed) {
      test(
        'renaming ${aspect.name} level $code preserves owners through history and reload',
        () {
          final initial = _book();
          final prefix = path.take(level + 1).toList();
          final replacement = [...path.take(level), 'Next'];
          final paths = _context().paths;
          paths[aspect.index] = [...replacement, ...path.skip(level + 1)];
          final expected = StructureContext(
            functionPath: paths[0],
            locationPath: paths[1],
            productPath: paths[2],
          );
          final change = RenameStructureBranch(aspect, prefix, replacement);
          final engine = ProjectEngine(initial)..execute([
            EcadCommand.fromJson(jsonDecode(jsonEncode(change.toJson()))),
          ]);
          final renamed = engine.project;
          expect(renamed.pages[1], same(initial.pages[1]));
          expect(
            renamed.componentById('other'),
            same(initial.componentById('other')),
          );
          expect(
            renamed.componentById('terminal'),
            same(initial.componentById('terminal')),
          );
          expect(
            renamed.pages.first.wires.single,
            same(initial.pages.first.wires.single),
          );
          expect(
            ConnectivityIndex.build(renamed).portNodes,
            ConnectivityIndex.build(initial).portNodes,
          );
          expect(
            ProjectQueries(renamed).terminals(_relay).items,
            ProjectQueries(initial).terminals(_relay).items,
          );
          _checkViews(renamed, expected);
          expect(engine.undo(), isTrue);
          expect(engine.canUndo, isFalse);
          expect(engine.project.sameContent(initial), isTrue);
          _checkViews(_reopen(engine.project), _context());
          expect(engine.redo(), isTrue);
          expect(engine.project.sameContent(renamed), isTrue);
          _checkViews(_reopen(engine.project), expected);
        },
      );
    }
  }

  test(
    'full lookup preserves literal names and refuses blanks even with unnamed materials',
    () {
      final project = _reopen(_book());
      final tools = ProjectReadTools(project);
      final queries = ProjectQueries(project);
      expect(
        queries
            .components(designation: '=F=F1+L-P1-K 2')
            .items
            .single
            .componentId,
        'literal',
      );
      expect(queries.components(designation: '=F=F1+L-P1-K2').items, isEmpty);
      for (final value in ['', '   ', '\t', '\u0085', '\u00a0\u0085\t']) {
        for (final tool in ['list_components', 'get_net']) {
          expect(
            () => tools.call(tool, {'designation': value}),
            _fails('invalid_schema'),
          );
        }
        expect(
          () => queries.components(designation: value),
          _fails('invalid_schema'),
        );
      }
    },
  );

  for (final root in ['placed', 'unplaced', 'reference', 'draft', 'absent']) {
    test('net lookup respects the owner of the root terminal ($root)', () {
      final branch = StructureContext(locationPath: ['A', 'R1']);
      final local = createTerminalComponent(
        componentId: 'local',
        deviceId: 'localSymbol',
        stripId: 'localStrip',
        position: const Vec2(200, 200),
      );
      final global = createTerminalComponent(
        componentId: 'global',
        deviceId: 'globalSymbol',
        stripId: 'globalStrip',
        position: const Vec2(200, 200),
        mode:
            root == 'reference'
                ? OccurrenceMode.reference
                : OccurrenceMode.wiring,
      );
      final original = EcadProject(
        id: 'net',
        name: 'Terminals',
        sheetProfiles: const [
          SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
        components: [local.component, if (root != 'absent') global.component],
        terminalStrips: [
          TerminalStrip(id: 'localStrip', reference: _ref(branch, 'X1')),
          if (root != 'absent')
            TerminalStrip(
              id: 'globalStrip',
              reference: _ref(const StructureContext.empty(), 'X1'),
            ),
        ],
        pages: [
          Sheet(
            id: 'localSheet',
            name: 'Local',
            number: '1',
            structure: branch,
            devices: [local.device],
          ),
          Sheet(
            id: 'rootSheet',
            name: 'Root',
            number: '1',
            profileId: root == 'draft' ? 'draft' : '',
            devices: [
              if (root == 'placed' || root == 'reference' || root == 'draft')
                global.device,
            ],
          ),
        ],
      );
      final engine = ProjectEngine(original)..execute([
        RenameStructureBranch(
          StructureAspect.location,
          ['A', 'R1'],
          ['A', 'R2'],
        ),
      ]);
      for (final project in [original, _reopen(engine.project)]) {
        final tools = ProjectReadTools(project);
        List<Object?> items(String name, String designation, {String? sheet}) =>
            (tools.call(name, {
                      'designation': designation,
                      if (sheet != null) 'sheetId': sheet,
                    })['items']
                    as List)
                .map((item) => item['componentId'])
                .toList();
        final context = project.pages.first.structure;
        expect(items('get_net', '${context.prefix}-X1:1:1'), [
          'local',
          'local',
        ]);
        if (root == 'absent') {
          expect(items('get_net', '-X1:1:1'), ['local', 'local']);
          expect(items('get_net', 'x001:1:top'), ['local', 'local']);
          continue;
        }
        expect(items('list_components', '-X1:1'), ['global']);
        expect(items('list_components', '-x001:1'), ['global']);
        expect(items('list_components', '-X01:01'), isEmpty);
        expect(items('get_net', '${context.prefix}-x01:1:1'), [
          'local',
          'local',
        ]);
        if (root == 'draft') {
          expect(
            ProjectResolver(
              project,
            ).endpointByDesignation('rootSheet', 'x01:1:1'),
            const TerminalRef(deviceId: 'globalSymbol', portId: 'top'),
          );
        }
        if (root == 'placed') {
          expect(items('get_net', '-X1:1:1'), ['global', 'global']);
          expect(items('get_net', ' -x1:1:1 '), ['global', 'global']);
          expect(items('get_net', 'X1:1:1'), ['global', 'global']);
          expect(items('get_net', 'x01:1:1'), ['global', 'global']);
        } else {
          expect(() => items('get_net', '-X1:1:1'), _fails('invalid_port'));
          expect(() => items('get_net', 'X1:1:1'), _fails('invalid_port'));
          expect(() => items('get_net', 'x001:1:1'), _fails('invalid_port'));
        }
        expect(
          () => items('get_net', '-X1:1:1', sheet: 'localSheet'),
          _fails('invalid_port'),
        );
      }
    });
  }

  for (final (name, from, to, code)
      in <(String, List<String>, List<String>, String)>[
        ('empty source', [], ['NEW'], 'invalid_structure'),
        ('empty target', ['F'], [], 'invalid_structure'),
        ('missing source', ['Z'], ['NEW'], 'missing_structure_branch'),
        ('own descendant', ['F'], ['F', 'NEW'], 'invalid_structure'),
        ('existing ancestor', ['F', 'F1'], ['F'], 'duplicate_structure_branch'),
        ('reserved separator', ['F'], ['K:1'], 'invalid_structure'),
        (
          'excess depth after adding descendants',
          ['F'],
          List.filled(15, 'U'),
          'invalid_structure',
        ),
      ]) {
    test('$name rejects the whole transaction and preserves redo', () {
      _rejectBatch(
        _book(),
        RenameStructureBranch(StructureAspect.function, from, to),
        code,
      );
    });
  }

  for (final owner in ['page', 'component', 'strip']) {
    test(
      'a target occupied only by a descendant on a $owner cannot absorb a branch',
      () {
        final original = _book();
        final other = StructureContext(functionPath: ['B', 'child']);
        final project = original.copyWith(
          pages: [
            ...original.pages,
            if (owner == 'page')
              Sheet(id: 'extra', name: 'Other', number: '42', structure: other),
          ],
          components: [
            ...original.components,
            if (owner == 'component')
              Component(id: 'extra', reference: _ref(other, 'S9')),
          ],
          terminalStrips: [
            ...original.terminalStrips,
            if (owner == 'strip')
              TerminalStrip(id: 'extra', reference: _ref(other, 'X9')),
          ],
        );
        _rejectBatch(
          project,
          RenameStructureBranch(StructureAspect.function, ['F'], ['B']),
          'duplicate_structure_branch',
        );
      },
    );
  }

  test(
    'a branch created earlier in a batch can be renamed, including a change of case',
    () {
      final initial = _book();
      final engine = ProjectEngine(initial);
      RenameStructureBranch rename(String from, String to) =>
          RenameStructureBranch(StructureAspect.location, [from], [to]);
      engine.execute([rename('L', 'L')]);
      expect(engine.project, same(initial));
      engine.execute([rename('L', 'New'), rename('New', 'NEW')]);
      expect(engine.project.pages.first.structure.locationPath, [
        'NEW',
        'L1',
        'Bay/3',
      ]);
      expect(engine.undo(), isTrue);
      expect(engine.canUndo, isFalse);
      expect(engine.project.sameContent(initial), isTrue);
    },
  );

  test('a locked sheet prevents the whole change to its branch', () {
    final project = _book();
    _rejectBatch(
      project.copyWith(
        pages: [
          project.pages.first.copyWith(
            locked: true,
            frame: const FrameChoice.inherit(titleBlock: false),
          ),
          ...project.pages.skip(1),
        ],
      ),
      RenameStructureBranch(StructureAspect.product, ['P'], ['Next']),
      'locked_sheet',
    );
  });

  test('a new parent keeps descendants and pin lookups across a batch', () {
    final initial = _book();
    final engine = ProjectEngine(initial);
    final sheet = initial.pages.first;
    const endpoint = TerminalRef(deviceId: 'dev_coil', portId: 'a1');
    final before = '${sheet.structure.prefix}-K1:A1';
    engine.execute([
      RenameSheet(sheet.id, 'Control'),
      RenameStructureBranch(
        StructureAspect.function,
        ['F', 'F1'],
        ['F10', 'Work', 'F2'],
      ),
    ]);
    final resolver = ProjectResolver(engine.project);
    final renamed = engine.project.pages.first;
    expect(renamed.name, 'Control');
    expect(renamed.structure.functionPath, ['F10', 'Work', 'F2', 'Feed']);
    expect(
      resolver.endpointByDesignation(
        sheet.id,
        '${renamed.structure.prefix}-K1:A1',
      ),
      endpoint,
    );
    expect(
      () => resolver.endpointByDesignation(sheet.id, before),
      _fails('invalid_port'),
    );
    expect(engine.undo(), isTrue);
    expect(engine.project.sameContent(initial), isTrue);
    expect(
      ProjectResolver(engine.project).endpointByDesignation(sheet.id, before),
      endpoint,
    );
  });

  test(
    'a collision between strip names identifies the printed text and keeps history',
    () {
      final project = _book();
      final strip = project.terminalStrips.single;
      final alias = TerminalStrip(
        id: 'another',
        reference: _ref(strip.reference.context, 'x1'),
      );
      final issue = validateProject(
        project.copyWith(terminalStrips: [strip, alias]),
      ).singleWhere((d) => d.code == 'duplicate_designation');
      for (final language in ['cs', 'en']) {
        expect(issue.text.render(language), contains(alias.reference.full));
      }
      _rejectBatch(project, AddTerminalStrip(alias), 'duplicate_designation');
    },
  );

  for (final suffix in ['K1', 'X1', 'X1:7']) {
    test(
      'a printed $suffix alias against literal text blocks the whole batch',
      () {
        final project = _book();
        _rejectBatch(
          project.copyWith(
            components: [
              ...project.components,
              Component(
                id: 'alias',
                designation: ' =f=f1=feed+l+l1+bay/3-p-p1-new-$suffix ',
              ),
            ],
          ),
          RenameStructureBranch(
            StructureAspect.product,
            ['P', 'P1', 'Box'],
            ['P', 'P1', 'New'],
          ),
          'duplicate_designation',
        );
      },
    );
  }

  test(
    'different levels and sheet numbers with the same printed address collide',
    () {
      final project = EcadProject(
        id: 'p',
        name: 'Address',
        pages: [
          Sheet(
            id: 'first',
            name: 'A',
            number: '1',
            structure: StructureContext(locationPath: ['A']),
          ),
          Sheet(
            id: 'second',
            name: 'B',
            number: 'C/1',
            structure: StructureContext(locationPath: ['B']),
          ),
        ],
      );
      _rejectBatch(
        project,
        RenameStructureBranch(StructureAspect.location, ['A'], ['B/C']),
        'duplicate_sheet_number',
      );
    },
  );
}

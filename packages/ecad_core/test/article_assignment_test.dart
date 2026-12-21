// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Adapted scenarios from OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

const accessory = ArticlePartRole.requiredAccessory;
const member = ArticlePartRole.assemblyMember;

ArticlePart _part(String id, int count, [ArticlePartRole role = member]) =>
    ArticlePart(articleId: id, role: role, count: count);

Article _item(
  String id, [
  List<ArticlePart> parts = const [],
  List<ArticleFunctionTemplate> templates = const [],
]) => Article(
  id: id,
  name: 'Test $id',
  manufacturer: 'Lab',
  partNumber: 'Part-$id',
  unit: QuantityUnit.piece,
  dimensionsMm: const DimensionsMm(width: 48, height: 60, depth: 30),
  composition: ArticleComposition(parts: parts, functions: templates),
);

ArticleFunctionTemplate _contact([String a = '13', String b = '14']) =>
    ArticleFunctionTemplate(DeviceKind.contactNo, [a, b]);
ArticleFunctionTemplate _coil() =>
    ArticleFunctionTemplate(DeviceKind.coil, ['A1', 'A2']);

EcadProject _project([Article? target]) {
  final demo = DemoProject.create();
  return demo.copyWith(
    articles: [
      ...demo.articles,
      target ??
          _item(
            'next',
            [_part('kit', 2), _part('clip', 3, accessory)],
            [_contact(), _coil(), _contact('23', '24')],
          ),
      _item('kit', [_part('clip', 2, accessory)]),
      _item('clip'),
    ],
  );
}

ArticleAssignment _preview(EcadProject project, [String article = 'next']) =>
    ArticleAssignment(
      project,
      componentId: 'component_relay',
      articleId: article,
    );

Matcher _error(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  test('locked mounting views protect effective width and height', () {
    final demo = DemoProject.create();
    final original = demo.articles.first;
    final replacement = original.copyWith(
      id: 'next',
      dimensionsMm: const DimensionsMm(width: 64, height: 60, depth: 30),
    );
    final source = _project(replacement);
    final locked = source.copyWith(
      pages: [
        for (final page in source.pages)
          if (page.mountingView != null) page.copyWith(locked: true) else page,
      ],
    );
    final relay = locked.components.first;
    final engine = ProjectEngine(locked);
    final placement = locked.mountingLayouts.single.placements.single;
    expect(ProjectResolver(locked).mountingBounds(placement)!.width, 48);
    expect(() => _preview(locked), _error('locked_sheet'));
    for (final edit in [
      UpdateComponent(relay.copyWith(articleId: 'next')),
      UpdateArticle(replacement.copyWith(id: original.id)),
    ]) {
      expect(() => engine.execute([edit]), _error('locked_sheet'));
      expect(engine.project, same(locked));
      expect(engine.canUndo, isFalse);
    }
    engine.execute([
      UpdateComponent(
        relay.copyWith(mountingSizeOverrideMm: const DimensionsMm(width: 48)),
      ),
    ]);
    engine.execute([_preview(engine.project).command(engine.project)]);
    expect(engine.project.components.first.articleId, 'next');
    expect(
      ProjectResolver(engine.project).mountingBounds(placement)!.width,
      48,
    );
  });

  test('an altered caption on a locked sheet is rejected in preview', () {
    final p = _project(
      DemoProject.create().articles.first.copyWith(
        id: 'next',
        specification: 'Different specification',
      ),
    );
    final locked = p.copyWith(
      pages: [
        for (final page in p.pages)
          if (page.id == 'sheet_control') page.copyWith(locked: true) else page,
      ],
    );
    expect(() => _preview(locked), _error('locked_sheet'));
    final engine = ProjectEngine(locked);
    expect(
      () => engine.execute([
        UpdateComponent(locked.components.first.copyWith(articleId: 'next')),
      ]),
      _error('locked_sheet'),
    );
    expect(engine.project, same(locked));
  });

  test('a reserve past the terminal limit leaves the plain option valid', () {
    final p = _project();
    final relay = p.components.first;
    final model = relay.electrical!;
    for (final count in [254, 255, 256]) {
      final source = p.copyWith(
        components: [
          relay.copyWith(
            electrical: model.copyWith(
              terminals: [
                ...model.terminals,
                for (var n = model.terminals.length; n < count; n++)
                  ComponentTerminal(id: 'spare_$n', designation: 'X$n'),
              ],
            ),
          ),
          ...p.components.skip(1),
        ],
      );
      final plan = _preview(source);
      expect(plan.canAddFunctions, count == 254);
      final engine = ProjectEngine(source);
      if (count > 254) {
        expect(plan.reserveError?.code, 'limit_exceeded');
        expect(
          () => plan.command(source, addUnused: true),
          _error('limit_exceeded'),
        );
        engine.execute([plan.command(source)]);
      } else {
        final command = plan.command(source, addUnused: true);
        expect(command, same(plan.command(source, addUnused: true)));
        engine.execute([command]);
      }
      expect(
        engine.project.components.first.electrical!.terminals,
        hasLength(count == 254 ? 256 : count),
      );
    }
  });

  test(
    'component edits share the article index until the catalogue changes',
    () {
      final p = _project();
      final engine = ProjectEngine(p);
      final index = ArticleRelations(p);
      engine.execute([
        UpdateComponent(p.components.first.copyWith(note: 'Changed')),
      ]);
      expect(engine.project.articles, same(p.articles));
      expect(ArticleRelations(engine.project), same(index));
      expect(() => engine.project.articles.clear(), throwsUnsupportedError);
      engine.execute([
        UpdateArticle(_item('kit', [_part('clip', 4, accessory)])),
      ]);
      final edited = ArticleRelations(engine.project);
      expect(edited, isNot(same(index)));
      expect(edited.partsFor('kit').single.count, 4);
      expect(index.partsFor('kit').single.count, 2);
      engine.undo();
      expect(ArticleRelations(engine.project), same(index));
      engine.redo();
      expect(ArticleRelations(engine.project), same(edited));
    },
  );

  test(
    'replace once for wiring and references without rewriting the component',
    () {
      final p = _project();
      final engine = ProjectEngine(p);
      final preview = _preview(p);
      expect(preview.fit.unused.single.terminals, ['23', '24']);
      expect(
        preview.parts,
        unorderedEquals([
          (articleId: 'kit', role: member, count: 2),
          (articleId: 'clip', role: accessory, count: 7),
        ]),
      );
      final command = preview.command(p);
      engine.execute([EcadCommand.fromJson(command.toJson())], label: 'Swap');
      final after = engine.project;
      expect(
        after.components.first.toJson(),
        p.components.first.copyWith(articleId: 'next').toJson(),
      );
      expect(after.pages, p.pages);
      expect(after.mountingLayouts, p.mountingLayouts);
      final bom = buildBom(after);
      expect(
        bom.articles
            .where((r) => r.articleId == 'next')
            .single
            .requiredTotal
            .knownBaseUnits,
        1,
      );
      expect(bom.articles.any((r) => r.articleId == 'clip'), isFalse);
      expect(engine.undoLabel, 'Swap');
      expect(() => preview.command(after), _error('stale_revision'));
      engine.execute([_preview(after).command(after)]);
      expect(engine.project, same(after));
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(p), isTrue);
      expect(engine.canUndo, isFalse);
      expect(engine.redo(), isTrue);
      expect(engine.project.sameContent(after), isTrue);
    },
  );

  test(
    'adding unused templates creates stable free functions only on request',
    () {
      final p = _project();
      final engine = ProjectEngine(p);
      final before = p.components.first.electrical!;
      engine.execute([_preview(p).command(p, addUnused: true)]);
      final q = engine.project;
      final model = q.components.first.electrical!;
      expect(model.terminals.take(4), before.terminals);
      expect(model.functions.take(2), before.functions);
      expect(model.terminals.skip(4).map((t) => t.designation), ['23', '24']);
      expect(
        model.functions.last.terminalIds,
        model.terminals.skip(4).map((t) => t.id),
      );
      expect(model.functions.last.functionKind, SymbolFunction.normallyOpen);
      expect(
        ProjectResolver(
          q,
        ).functionsOf('component_relay').last.wiringOccurrences,
        0,
      );
      expect(_preview(q).fit.unused, isEmpty);
      engine.execute([_preview(q).command(q, addUnused: true)]);
      expect(engine.project, same(q));
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(p), isTrue);
      engine.redo();
      expect(engine.project.sameContent(q), isTrue);
    },
  );

  test('free functions share a physical terminal and keep their labels', () {
    final app = _project(
      _item('next', [], [_contact('C', 'A'), _contact('C', 'B')]),
    );
    final p = app.copyWith(
      components: [
        ...app.components,
        const Component(id: 'new', designation: '-J9', auxiliaryOnly: true),
      ],
    );
    final engine = ProjectEngine(p);
    final preview = ArticleAssignment(p, componentId: 'new', articleId: 'next');
    engine.execute([preview.command(p, addUnused: true)]);
    final c = engine.project.components.last;
    expect(c.auxiliaryOnly, isFalse);
    expect(c.electrical!.terminals.map((t) => t.designation), ['C', 'A', 'B']);
    final functions = c.electrical!.functions;
    expect(functions.first.terminalIds.first, functions.last.terminalIds.first);
    expect(engine.project.pages, p.pages);
  });

  test(
    'quantities, spares, supplier and unknown amounts survive a replacement',
    () {
      for (final n in [null, 4]) {
        final p = _project();
        final old = Component(
          id: 'supply',
          kind: ComponentKind.material,
          articleId: 'article_relay',
          quantity: Quantity.pieces(n),
          usage: ComponentUsage.spare,
          procurement: const Procurement(
            source: ProcurementSource.included,
            includedInComponentId: 'component_relay',
          ),
        );
        final initial = p.copyWith(components: [...p.components, old]);
        final plan = ArticleAssignment(
          initial,
          componentId: 'supply',
          articleId: 'next',
        );
        expect(
          plan.parts.firstWhere((r) => r.role == accessory).count,
          n == null ? null : 28,
        );
        expect(
          () => plan.command(initial, addUnused: true),
          _error('article_reserve_unavailable'),
        );
        final engine = ProjectEngine(initial)..execute([plan.command(initial)]);
        expect(
          engine.project.components.last.toJson(),
          old.copyWith(articleId: 'next').toJson(),
        );
        expect(engine.project.components.first, same(initial.components.first));
      }
    },
  );

  test(
    'incompatible kinds, missing functions and reversed terminals roll back',
    () {
      for (final templates in [
        [_contact()],
        [_coil(), _contact('14', '13')],
        [
          _coil(),
          ArticleFunctionTemplate(DeviceKind.contactNc, ['13', '14']),
        ],
        [
          _contact(),
          ArticleFunctionTemplate(DeviceKind.fuse, ['A1', 'A2']),
        ],
      ]) {
        final p = _project(_item('next', [], templates));
        final engine = ProjectEngine(p);
        expect(() => _preview(p), _error('incompatible_article_function'));
        expect(
          () => engine.execute([
            UpdateComponent(p.components.first.copyWith(articleId: 'next')),
          ]),
          _error('incompatible_article_function'),
        );
        expect(engine.project, same(p));
        expect(engine.canUndo, isFalse);
      }
    },
  );

  test(
    'an incompatible catalogue edit and a local symbol change are refused',
    () {
      final p = _project();
      final engine = ProjectEngine(p)..execute([_preview(p).command(p)]);
      final before = engine.project;
      expect(
        () => engine.execute([
          UpdateArticle(_item('next', [], [_coil()])),
        ]),
        _error('incompatible_article_function'),
      );
      final page = before.pages[1];
      final d = page.devices.first;
      expect(
        () => engine.execute([
          UpdateDevice(
            page.id,
            d.copyWith(
              symbol: BuiltinSymbolSpec(
                kind: DeviceKind.contactNo,
                bindings: {'in': 'terminal_14', 'out': 'terminal_13'},
              ),
            ),
          ),
        ]),
        _error('incompatible_article_function'),
      );
      expect(
        () => engine.execute([
          UpdateDevice(
            page.id,
            d.copyWith(
              symbol: BuiltinSymbolSpec(
                kind: DeviceKind.contactNc,
                bindings: (d.symbol as BuiltinSymbolSpec).bindings,
              ),
            ),
          ),
        ]),
        _error('incompatible_article_function'),
      );
      expect(engine.project, same(before));
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(p), isTrue);
    },
  );

  test(
    'unit and stale identifiers are checked before changing the assignment',
    () {
      final p = _project();
      expect(() => _preview(p, 'article_material'), _error('unit_mismatch'));
      expect(() => _preview(p, 'gone'), _error('missing_article'));
      expect(
        () => ArticleAssignment(p, componentId: 'gone', articleId: 'next'),
        _error('missing_component'),
      );
      expect(
        () => _preview(p).command(p.copyWith(name: 'Changed')),
        _error('stale_revision'),
      );
    },
  );

  test(
    'a change only to composition survives serialization, undo and redo',
    () {
      final p = _project();
      final engine = ProjectEngine(p);
      for (final next in [
        _item(
          'next',
          [_part('kit', 3), _part('clip', 3, accessory)],
          [_contact(), _coil(), _contact('23', '24')],
        ),
        _item(
          'next',
          [_part('kit', 2), _part('clip', 3, accessory)],
          [_contact(), _coil(), _contact('33', '34')],
        ),
      ]) {
        engine.execute([UpdateArticle(next)]);
        final q = engine.project;
        expect(q.sameContent(p), isFalse);
        final read = EcadProject.fromJson(jsonDecode(jsonEncode(q)));
        requireValidProject(read);
        expect(read.sameContent(q), isTrue);
        engine.undo();
        expect(engine.project.sameContent(p), isTrue);
        engine.redo();
        expect(engine.project.sameContent(q), isTrue);
        engine.undo();
      }
    },
  );

  test('nested requirements group repeated targets, preserving both roles', () {
    final p = _project(_item('next', [_part('kit', 3), _part('clip', 4)]));
    expect(
      ArticleRelations(p).partsFor('next', count: 2),
      unorderedEquals([
        (articleId: 'kit', role: member, count: 6),
        (articleId: 'clip', role: member, count: 8),
        (articleId: 'clip', role: accessory, count: 12),
      ]),
    );
    final read = ProjectReadTools(p);
    final page = read.call('list_article_parts', {
      'articleId': 'next',
      'limit': 1,
    });
    expect(page['nextOffset'], 1);
    final tail = read.call('list_article_parts', {
      'articleId': 'next',
      'offset': 1,
    });
    expect(
      [...(page['items'] as List), ...(tail['items'] as List)],
      unorderedEquals([
        {'articleId': 'kit', 'role': 'assemblyMember', 'count': 3},
        {'articleId': 'clip', 'role': 'assemblyMember', 'count': 4},
        {'articleId': 'clip', 'role': 'requiredAccessory', 'count': 6},
      ]),
    );
    expect(
      () => read.call('list_article_parts', {'articleId': 'gone'}),
      _error('missing_article'),
    );
  });

  test('cycles only name the loop and reject mixed and direct recursion', () {
    final p = _project();
    final engine = ProjectEngine(p);
    for (final link in [_part('kit', 1), _part('clip', 2, accessory)]) {
      final next = _item('clip', [link]);
      expect(
        () => engine.execute([UpdateArticle(next)]),
        _error('article_cycle'),
      );
      final invalid = p.copyWith(
        articles: [...p.articles.take(p.articles.length - 1), next],
      );
      final issue = validateProject(
        invalid,
      ).singleWhere((d) => d.code == 'article_cycle');
      expect(issue.message, isNot(contains('next')));
      expect(issue.message, contains('clip'));
      expect(issue.text.render('cs'), contains('Cyklus'));
      expect(issue.text.render('en'), contains('Cycle'));
      expect(engine.project, same(p));
    }
  });

  test('missing accessories and metre targets cannot enter the catalogue', () {
    final p = _project();
    final engine = ProjectEngine(p);
    expect(
      () => engine.execute([const DeleteArticle('clip')]),
      _error('missing_article_part'),
    );
    expect(
      () => engine.execute([
        UpdateArticle(_item('kit', [_part('article_material', 1)])),
      ]),
      _error('article_part_unit'),
    );
    expect(
      () => engine.execute([
        UpdateArticle(_item('kit', [_part('gone', 1, accessory)])),
      ]),
      _error('missing_article_part'),
    );
    expect(engine.project, same(p));
  });

  test(
    'invalid quantities, ambiguous slots and malformed persisted fields fail',
    () {
      for (final n in [-1, 0, Quantity.maxBaseUnits + 1]) {
        expect(
          () => _item('next', [_part('clip', n)]),
          _error('invalid_article_part'),
        );
      }
      expect(
        () => _item('next', [_part('clip', 2), _part('clip', 1, accessory)]),
        _error('invalid_article_part'),
      );
      expect(() => _contact('a', 'A'), _error('invalid_article_template'));
      expect(
        () => _item('next', [], [_contact(), _contact()]),
        _error('invalid_article_template'),
      );
      expect(
        () => ArticleFunctionTemplate(DeviceKind.coil, ['A1']),
        _error('invalid_article_template'),
      );
      expect(
        () => Article.fromJson({
          ..._item('x').toJson(),
          'composition': {'unexpected': true},
        }),
        throwsA(isA<EcadException>()),
      );
    },
  );

  test('deep and shared assemblies do not recurse or enumerate paths', () {
    final p = _project().copyWith(
      articles: [
        for (var i = 0; i < 3000; i++) _item('n$i', [_part('n${i + 1}', 1)]),
        _item('n3000'),
      ],
    );
    final rows = ArticleRelations(p).partsFor('n0');
    expect(rows, hasLength(3000));
    expect(rows.last.articleId, 'n3000');
    final shared = p.copyWith(
      articles: [
        for (var i = 0; i < 40; i++)
          _item('n$i', [_part('n${i + 1}', 1), _part('n${i + 2}', 1)]),
        _item('n40'),
        _item('n41'),
      ],
    );
    expect(ArticleRelations(shared).partsFor('n0').length, 41);
    final huge = p.copyWith(
      articles: [
        _item('a', [_part('b', Quantity.maxBaseUnits)]),
        _item('b', [_part('c', Quantity.maxBaseUnits)]),
        _item('c'),
      ],
    );
    expect(() => ArticleRelations(huge), _error('article_part_overflow'));
  });

  test('the last exact component quantity is accepted without rounding', () {
    final catalog = _project(
      _item('next', [_part('clip', Quantity.maxBaseUnits)]),
    );
    final max = ProjectLimits.maxRevision ~/ Quantity.maxBaseUnits;
    final relations = ArticleRelations(catalog);
    expect(
      relations.partsFor('next', count: max).single.count,
      max * Quantity.maxBaseUnits,
    );
    expect(
      () => relations.partsFor('next', count: max + 1),
      _error('article_part_overflow'),
    );
    final engine = ProjectEngine(catalog);
    expect(
      () => engine.execute([
        AddComponent(
          Component(
            id: 'lot',
            kind: ComponentKind.material,
            articleId: 'next',
            quantity: Quantity.pieces(max + 1),
          ),
        ),
      ]),
      _error('article_part_overflow'),
    );
    expect(engine.project, same(catalog));
  });

  test(
    'sheet template and cross-project paste remap the entire dependency tree',
    () {
      final p = _project();
      final active = ProjectEngine(p)..execute([_preview(p).command(p)]);
      final q = active.project;
      final source = q.pages.first;
      final template = SheetTemplates.capture(q, source, 'Test');
      expect(
        template.content.articles.map((a) => a.id),
        unorderedEquals(['next', 'kit', 'clip']),
      );
      final selection = SchematicSelection.capture(q, source, {'dev_coil'});
      final empty = EcadProject(
        id: 'other',
        name: 'Other',
        articles: [_item('clip').copyWith(name: 'Different')],
        pages: [Sheet(id: 's', name: 'Sheet', number: '1')],
      );
      final copied = selection.prepareCopy(
        empty,
        empty.pages.first,
        sameDocument: false,
      );
      expect(copied.preview.articles, hasLength(3));
      final root = copied.preview.components.single.articleId!;
      final rows = ArticleRelations(copied.preview).partsFor(root);
      expect(rows.singleWhere((r) => r.role == accessory).count, 7);
      expect(rows.map((r) => r.articleId), isNot(contains('clip')));
      final dest = empty.copyWith(
        articles: [...empty.articles, ...copied.preview.articles],
      );
      final again = selection.prepareCopy(
        dest,
        dest.pages.first,
        sameDocument: false,
      );
      expect(again.dependencies.whereType<AddArticles>(), isEmpty);
      expect(again.preview.components.single.articleId, root);
    },
  );
}

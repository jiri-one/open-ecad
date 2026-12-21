// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Adapted scenarios from OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

const _part = Article(
  id: 'item',
  name: 'Snímač',
  manufacturer: 'Lab 2',
  partNumber: 'ZX.02',
  specification: 'šedý kryt',
  unit: QuantityUnit.piece,
);

EcadProject _project(
  List<Article> articles, [
  List<Component> components = const [],
]) => EcadProject(
  id: 'project',
  name: 'Synthetic',
  articles: articles,
  components: components,
  pages: [Sheet(id: 'page', name: 'Test', number: '1')],
);

Component _material(String id, Quantity amount, {bool available = false}) =>
    Component(
      id: id,
      kind: ComponentKind.material,
      quantity: amount,
      articleId: _part.id,
      procurement: Procurement(
        source:
            available
                ? ProcurementSource.available
                : ProcurementSource.purchase,
      ),
    );

SheetDocument _file(int byte, [String name = 'guide.txt']) =>
    SheetDocument(name, Uint8List.fromList([byte]));

EcadProject _reload(EcadProject project) =>
    EcadProject.fromJson(jsonDecode(jsonEncode(project.toJson())));

void main() {
  test('natural part numbers, ties by name and stable ID', () {
    final parts = [
      for (final (id, number) in [
        ('d', 'X10'),
        ('b', 'X2'),
        ('e', 'B7'),
        ('a', 'X2'),
        ('c', 'X1'),
      ])
        _part.copyWith(id: id, partNumber: number),
    ];
    for (final input in [parts, parts.reversed.toList()]) {
      final catalog = ArticleCatalog(_project(input));
      expect(catalog.search().map((a) => a.id), ['e', 'c', 'a', 'b', 'd']);
    }
  });

  test('whole-field masks are literal apart from stars and single runes', () {
    for (final (pattern, text) in [
      ('', ''),
      ('*', ''),
      ('*', 'xyz'),
      ('x*', 'xyz'),
      ('*z', 'xyz'),
      ('x?z', 'x🞐z'),
      ('*y*', 'xyz'),
      ('x*y*z', 'x12y34z'),
      ('**', 'x'),
      ('x*x', 'xx'),
      ('*xy', 'xxy'),
      ('[.]?', '[.]4'),
      ('a?*?b*x*y?', 'a🞐2bxxxy\n'),
      ('a**b*?*c', 'abb🞐c'),
      ('*?z', 'zz🞐z'),
      (r'*[?].+$*', r'v[x].+$w'),
    ]) {
      expect(
        ArticlePattern(pattern).matches(text),
        isTrue,
        reason: '$pattern / $text',
      );
    }
    for (final (pattern, text) in [
      ('', 'x'),
      ('?', ''),
      ('x', 'X'),
      ('x*', 'yx'),
      ('*y', 'yz'),
      ('x*x', 'x'),
      ('x?', 'x'),
      ('*v*', 'xyz'),
      ('x.z', 'xyz'),
      ('ab*bc', 'abc'),
      ('a*b?*c', 'abc'),
      ('?*?', '🞐'),
      ('?h*', 'aah'),
      ('*?h', 'hha'),
    ]) {
      expect(
        ArticlePattern(pattern).matches(text),
        isFalse,
        reason: '$pattern / $text',
      );
    }
  });

  test('long failed masks do not exhaust the stack', () {
    final text = 'p' * 1000000;
    expect(ArticlePattern('*').matches(text), isTrue);
    expect(ArticlePattern('*q').matches(text), isFalse);
    expect(ArticlePattern('*p*p*p*p*p*p*p*p*p*q').matches('p' * 5000), isFalse);
    final suffix = '${'p' * 127}q';
    expect(ArticlePattern('*$suffix').matches(text), isFalse);
    expect(ArticlePattern('*$suffix').matches('${text}q'), isTrue);
  });

  test('Czech accents in names and masks match in both Unicode forms', () {
    const decomposed = 'Sni\u0301mac\u030c';
    final catalog = ArticleCatalog(
      _project([
        _part,
        _part.copyWith(id: 'nfd', name: decomposed, partNumber: 'ZX.03'),
      ]),
    );
    for (final query in [
      'SNIMAC',
      'Snímač',
      decomposed,
      '*mac\u030c',
      'sníma?',
    ]) {
      expect(
        catalog.search(ArticleFilter(text: query)),
        hasLength(2),
        reason: query,
      );
    }
    expect(foldForSearch('KU\u030AŇ'), foldForSearch('kůn\u030c'));
    expect(catalog.search().last.name, decomposed);
  });

  test(
    'each incomplete article identifies the missing fields in both languages',
    () {
      final project = _project([
        _part.copyWith(id: 'maker', manufacturer: '  '),
        _part.copyWith(id: 'code', partNumber: null),
        _part.copyWith(id: 'both', manufacturer: null, partNumber: ' '),
      ]);
      final issues = validateProject(project);
      expect(issues, hasLength(3));
      for (final (language, manufacturer, number) in [
        ('cs', 'výrobce', 'objednací kód'),
        ('en', 'manufacturer', 'part number'),
      ]) {
        for (final issue in issues) {
          expect(issue.code, 'incomplete_article');
          final message = issue.text.render(language);
          expect(message, contains(_part.name));
          expect(message.contains(manufacturer), issue.articleId != 'code');
          expect(message.contains(number), issue.articleId != 'maker');
        }
      }
    },
  );

  test(
    'combined filters, distinct manufacturers and exact code preserve leading zeroes',
    () {
      final source = _project([
        _part,
        _part.copyWith(
          id: 'other',
          manufacturer: 'Lab 10',
          specification: 'Pružina',
        ),
        _part.copyWith(
          id: 'metres',
          unit: QuantityUnit.metre,
          partNumber: 'ZX.2',
        ),
        _part.copyWith(id: 'empty', manufacturer: null, partNumber: null),
      ]);
      final catalog = ArticleCatalog(source);
      expect(catalog.manufacturers, ['Lab 2', 'Lab 10']);
      expect(
        catalog
            .search(
              const ArticleFilter(
                text: 'SNiMaC  SEdy ZX.??',
                manufacturer: ' lab 2 ',
                unit: QuantityUnit.piece,
              ),
            )
            .single,
        _part,
      );
      expect(
        catalog.search(const ArticleFilter(text: 'lab pruz*')).single.id,
        'other',
      );
      expect(
        catalog.search(const ArticleFilter(text: 'zx.*', incomplete: true)),
        isEmpty,
      );
      expect(catalog.search(const ArticleFilter(text: 'null')), isEmpty);
      expect(
        catalog.search(const ArticleFilter(partNumber: ' zx.2 ')).single.id,
        'metres',
      );
      expect(
        catalog.search(const ArticleFilter(partNumber: 'zx.02')),
        hasLength(2),
      );
      expect(
        catalog.search(const ArticleFilter(incomplete: true)).single.id,
        'empty',
      );
      expect(catalog.search(), hasLength(4));
      expect(_reload(source).articles.first.partNumber, 'ZX.02');
    },
  );

  test(
    'one localized warning per maker and code, all matching rows identified',
    () {
      final source = _project([
        _part.copyWith(id: 'z', partNumber: ' zx.02 ', manufacturer: ' LAB 2 '),
        _part,
        _part.copyWith(id: 'y', partNumber: 'zx.02'),
        _part.copyWith(id: 'different', manufacturer: 'Lab 3'),
        _part.copyWith(id: 'short', partNumber: 'ZX.2'),
        _part.copyWith(id: 'punctuation', partNumber: 'ZX-02'),
        _part.copyWith(id: 'x', partNumber: 'Č-4'),
        _part.copyWith(id: 'w', partNumber: 'č-4'),
        _part.copyWith(id: 'no_code', partNumber: null),
        _part.copyWith(id: 'blank', partNumber: ' '),
      ]);
      for (final input in [
        source,
        source.copyWith(articles: source.articles.reversed.toList()),
      ]) {
        final issues = validateProject(
          input,
        ).where((d) => d.code == 'duplicate_article_code');
        expect(issues.map((d) => d.articleId), unorderedEquals(['item', 'w']));
        final warning = issues.singleWhere((d) => d.articleId == 'item');
        expect(warning.severity, DiagnosticSeverity.warning);
        expect(warning.text.render('cs'), contains('ZX.02'));
        expect(warning.text.render('en'), isNot(warning.text.render('cs')));
        expect(
          ArticleCatalog(
            input,
          ).search(const ArticleFilter(duplicate: true)).map((a) => a.id),
          unorderedEquals(['item', 'y', 'z', 'x', 'w']),
        );
        expect(
          validateProject(input).where((d) => d.code == 'incomplete_article'),
          hasLength(2),
        );
      }
    },
  );

  test(
    'changes to a code refresh filters and preserve the component association',
    () {
      final b = _part.copyWith(
        id: 'another',
        partNumber: 'SZ.09',
        name: 'Contact',
      );
      final engine = ProjectEngine(
        _project([_part, b], [_material('used', const Quantity.pieces(1))]),
      );
      final original = ArticleCatalog(engine.project);
      const filter = ArticleFilter(text: 'sz.*');
      expect(original.search(filter).single, b);
      engine.execute([UpdateArticle(_part.copyWith(note: 'SZ.09'))]);
      expect(ArticleCatalog(engine.project).search(filter).single, b);
      expect(ArticleCatalog(engine.project).duplicateLeaders, isEmpty);
      engine.execute([
        UpdateArticle(
          _part.copyWith(partNumber: 'sz.09', specification: 'plast'),
        ),
      ]);
      final changed = ArticleCatalog(engine.project);
      expect(changed.search(filter), hasLength(2));
      expect(
        changed
            .search(const ArticleFilter(text: 'sz.* plast', duplicate: true))
            .single
            .id,
        _part.id,
      );
      expect(
        buildBom(engine.project).articles.single.article?.partNumber,
        'sz.09',
      );
      expect(original.search(filter).single, b);
      engine.undo();
      expect(ArticleCatalog(engine.project).search(filter).single, b);
      engine.redo();
      expect(
        ArticleCatalog(_reload(engine.project)).search(filter),
        hasLength(2),
      );
    },
  );

  test('missing fields are optional, malformed data is rejected', () {
    expect(validateProject(_project([_part])), isEmpty);
    for (final a in [
      _part.copyWith(manufacturer: ' '),
      _part.copyWith(partNumber: null),
    ]) {
      final p = _project([a], [_material('used', const Quantity.pieces(2))]);
      expect(validateProject(p).single.code, 'incomplete_article');
      expect(buildBom(p).articles.single.articleComplete, isFalse);
      expect(ProjectEngine(p).project, same(p));
    }
    for (final a in [
      _part.copyWith(name: '  '),
      _part.copyWith(dimensionsMm: const DimensionsMm(width: -1)),
      _part.copyWith(sourceUrl: 'file:///guide.txt'),
      _part.copyWith(packSize: const Quantity.pieces(null)),
      _part.copyWith(packSize: const Quantity.pieces(0)),
      _part.copyWith(
        packSize: const Quantity.pieces(Quantity.maxBaseUnits + 1),
      ),
      _part.copyWith(packSize: const Quantity.millimetres(1000)),
    ]) {
      final engine = ProjectEngine(_project([_part]));
      expect(
        () => engine.execute([UpdateArticle(a)]),
        throwsA(isA<EcadException>()),
      );
      expect(engine.project.articles.single, same(_part));
      expect(engine.canUndo, isFalse);
    }
    expect(
      () => Article.fromJson({
        ..._part.toJson(),
        'packSize': {'unit': 'piece', 'amount': '1.5'},
      }),
      throwsA(isA<EcadException>()),
    );
  });

  test(
    'pack count rounds the combined purchase only and preserves exact totals',
    () {
      final a = _part.copyWith(packSize: const Quantity.pieces(6));
      BomArticleRow row(int? extra) =>
          buildBom(
            _project(
              [a],
              [
                _material('ready', const Quantity.pieces(14), available: true),
                _material('first', const Quantity.pieces(5)),
                _material('second', Quantity.pieces(extra)),
              ],
            ),
          ).articles.single;
      expect(row(1).packsToPurchase, 1);
      expect(row(2).packsToPurchase, 2);
      expect(row(2).toPurchase.knownBaseUnits, 7);
      expect(row(2).requiredTotal.knownBaseUnits, 21);
      expect(row(null).packsToPurchase, isNull);
      expect(
        buildBom(
          _project(
            [a],
            [_material('ready', const Quantity.pieces(8), available: true)],
          ),
        ).articles.single.packsToPurchase,
        0,
      );
      expect(
        buildBom(
          _project([_part], [_material('first', const Quantity.pieces(7))]),
        ).articles.single.packsToPurchase,
        isNull,
      );
    },
  );

  test('a millimetre either side of two exact packs', () {
    final a = _part.copyWith(
      unit: QuantityUnit.metre,
      packSize: Quantity.parse(QuantityUnit.metre, '2.125'),
    );
    for (final (length, count) in [(4249, 2), (4250, 2), (4251, 3)]) {
      final p = _reload(
        _project([a], [_material('wire', Quantity.millimetres(length))]),
      );
      expect(buildBom(p).articles.single.packsToPurchase, count);
      expect(p.articles.single.packSize!.amount, '2.125');
    }
  });

  test(
    'pack-only edits and replacing document bytes have independent undo steps',
    () {
      final engine = ProjectEngine(_project([_part]));
      final packed = _part.copyWith(packSize: const Quantity.pieces(3));
      engine.execute([UpdateArticle(packed)]);
      final files = [_file(25)];
      final attached = packed.copyWith(attachments: ArticleAttachments(files));
      files.clear();
      expect(attached.attachments.files.clear, throwsUnsupportedError);
      engine.execute([UpdateArticle(attached)]);
      final replacement = attached.copyWith(
        attachments: ArticleAttachments([_file(26)]),
      );
      engine.execute([UpdateArticle(replacement)]);
      final saved = _reload(engine.project);
      expect(saved.sameContent(engine.project), isTrue);
      engine.execute([UpdateArticle(saved.articles.single)]);
      expect(engine.undoHistory, hasLength(3));
      expect(saved.articles.single.attachments.files.single.bytes, [26]);
      engine.undo();
      expect(engine.project.articles.single.attachments.files.single.bytes, [
        25,
      ]);
      engine.undo();
      expect(engine.project.articles.single.attachments.files, isEmpty);
      expect(engine.project.articles.single.packSize!.baseUnits, 3);
      engine.undo();
      expect(engine.project.articles.single.packSize, isNull);
      engine.redoSteps(3);
      expect(engine.project.sameContent(saved), isTrue);
    },
  );

  test(
    'an attachment shared across owners counts against the project limit each time',
    () {
      final files = ArticleAttachments([
        SheetDocument('pack.txt', Uint8List(262143)),
      ]);
      Article entry(int i) =>
          _part.copyWith(id: 'a$i', partNumber: 'ZX$i', attachments: files);
      final p = _project([for (var i = 0; i < 256; i++) entry(i)]);
      final engine = ProjectEngine(p);
      final extra = entry(256);
      final tooLarge = p.copyWith(articles: [...p.articles, extra]);
      final limit = throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'limit_exceeded'),
      );
      expect(() => EcadProject.fromJson(tooLarge.toJson()), limit);
      expect(() => engine.execute([AddArticle(extra)]), limit);
      expect(engine.project, same(p));
      expect(engine.canUndo, isFalse);
    },
  );

  test('file names are local to the owner, safe, distinct and bounded', () {
    final a = _part.copyWith(
      attachments: ArticleAttachments([_file(1), _file(2, 'other.pdf')]),
    );
    final b = _part.copyWith(
      id: 'b',
      attachments: ArticleAttachments([_file(3)]),
    );
    final saved = _reload(_project([a, b]));
    expect(saved.articles.first.attachments.files.map((f) => f.name), [
      'guide.txt',
      'other.pdf',
    ]);
    expect(saved.articles.last.attachments.files.single.bytes, [3]);
    expect(
      () => ArticleAttachments([_file(1), _file(2, 'GUIDE.TXT')]),
      throwsA(isA<EcadException>()),
    );
    expect(
      () => ArticleAttachments([
        for (var i = 0; i <= ArticleAttachments.maxFiles; i++)
          _file(i, 'f$i.txt'),
      ]),
      throwsA(isA<EcadException>()),
    );
    for (final raw in [
      [
        {'name': '../bad.txt', 'data': 'AQ=='},
      ],
      [
        {'name': 'file.txt', 'data': 'unencoded'},
      ],
      [_file(1).toJson(), _file(2).toJson()],
    ]) {
      expect(
        () => Article.fromJson({...a.toJson(), 'attachments': raw}),
        throwsA(isA<EcadException>()),
      );
    }
  });

  test(
    'read tool shares filters, paginates after matching and omits private data',
    () {
      final a = _part.copyWith(
        note: 'private memo',
        sourceUrl: 'https://example.invalid/',
        packSize: const Quantity.pieces(2),
        attachments: ArticleAttachments([_file(11, 'private.txt')]),
      );
      final p = _project(
        [
          a,
          _part.copyWith(id: 'z'),
          _part.copyWith(id: 'different', partNumber: 'C2'),
        ],
        [_material('used', const Quantity.pieces(3))],
      );
      final read = ProjectReadTools(p);
      const args = {
        'query': 'sni*',
        'unit': 'piece',
        'partNumber': 'zx.02',
        'manufacturer': 'Lab 2',
        'duplicate': true,
        'incomplete': false,
        'limit': 1,
      };
      final result = read.call('list_articles', args);
      expect(result['nextOffset'], 1);
      expect((result['items'] as List).single, {
        'articleId': 'item',
        'components': 1,
        'rowKey': buildBom(p).articles.single.rowKey,
        'unit': 'piece',
        'attachments': 1,
        'duplicate': true,
        'incomplete': false,
        'packBaseUnits': 2,
        'packsToPurchase': 2,
      });
      expect(jsonEncode(result), isNot(contains('private')));
      expect(jsonEncode(result), isNot(contains('example.invalid')));
      expect(
        (read.call('list_articles', {...args, 'assigned': false})['items']
                as List)
            .single['articleId'],
        'z',
      );
      expect(
        () => read.call('list_articles', {'unit': 'bag'}),
        throwsA(isA<EcadException>()),
      );
      expect(
        () => read.call('list_articles', {'query': 'z' * 257}),
        throwsA(isA<EcadException>()),
      );
    },
  );
}

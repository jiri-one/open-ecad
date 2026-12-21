// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

void main() {
  for (final (locale, original, plain) in [
    (
      'cs',
      'Příliš žluťoučký kůň úpěl ďábelské ódy',
      'prilis zlutoucky kun upel dabelske ody',
    ),
    ('sk', 'Päť kĺbov Ľavý kôň kŕdeľ', 'pat klbov lavy kon krdel'),
    ('pl', 'Zażółć gęślą jaźń', 'zazolc gesla jazn'),
    (
      'de-DE',
      'Große Straße über Röhren und Geräte',
      'grosse strasse uber rohren und gerate',
    ),
    (
      'de-AT',
      'Österreich Kärnten Fußgängerübergang',
      'osterreich karnten fussgangerubergang',
    ),
  ]) {
    test(
      'searches $locale text in either case without changing the source',
      () {
        expect(foldForSearch(original), plain);
        expect(foldForSearch(original.toUpperCase()), plain);
        expect(foldForSearch(plain), plain);
        final project = EcadProject(
          id: 'project',
          name: 'Test',
          articles: [
            Article(id: 'a', name: original, unit: QuantityUnit.piece),
          ],
          pages: [Sheet(id: 's', name: 'Sheet', number: '1')],
        );
        expect(
          ArticleCatalog(
            project,
          ).search(ArticleFilter(text: plain)).single.name,
          original,
        );
      },
    );
  }

  test('combining marks, sharp S and code separators', () {
    final marks = String.fromCharCodes([
      for (var c = 0x300; c <= 0x36f; c++) c,
    ]);
    expect(foldForSearch('A${marks}B'), 'ab');
    expect(foldForSearch('A\u0308 Ö Ü Ź Z\u0307 ß ẞ'), 'a o u z z ss ss');
    expect(foldForSearch('=ČÁST+ŁÓDŹ-Ä/001.7?*'), '=cast+lodz-a/001.7?*');
  });

  test('search equivalents remain distinct exact catalogue keys', () {
    final project = EcadProject(
      id: 'project',
      name: 'Test',
      articles: [
        for (final (id, number) in [('one', 'A-ß'), ('two', 'A-SS')])
          Article(
            id: id,
            name: 'Test',
            unit: QuantityUnit.piece,
            manufacturer: 'Lab',
            partNumber: number,
          ),
      ],
      pages: [Sheet(id: 's', name: 'Sheet', number: '1')],
    );
    final catalog = ArticleCatalog(project);
    expect(catalog.search(const ArticleFilter(text: 'a-ss')), hasLength(2));
    expect(
      catalog.search(const ArticleFilter(partNumber: 'a-ss')).single.id,
      'two',
    );
    expect(catalog.duplicateLeaders, isEmpty);
  });
}

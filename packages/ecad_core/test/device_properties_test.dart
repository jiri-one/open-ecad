// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

EcadProject _project(String description) {
  final demo = DemoProject.create(language: 'en');
  return demo.copyWith(
    components: [
      demo.components.first.copyWith(
        description: description,
        location: 'N1',
        note: 'Hidden note',
        mountingSizeOverrideMm: const DimensionsMm(width: 48, height: 72.5),
      ),
      ...demo.components.skip(1),
    ],
  );
}

Matcher _fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  test('an equal override stays local until reset, independently per axis', () {
    final project = _project('Coil');
    final engine = ProjectEngine(
      EcadProject.fromJson(jsonDecode(jsonEncode(project.toJson()))),
    );
    DevicePropertyValue value(DeviceProperty key) =>
        ProjectResolver(engine.project).properties(key: key).single;
    expect(value(DeviceProperty.width).source, PropertySource.component);
    expect(value(DeviceProperty.height).unit, PropertyUnit.millimetre);
    expect(value(DeviceProperty.height).type, PropertyType.decimal);
    expect(value(DeviceProperty.height).display('cs'), '72,5 mm');
    expect(value(DeviceProperty.depth).source, PropertySource.article);
    final article = project.articles.first.copyWith(
      dimensionsMm: const DimensionsMm(width: 52, height: 61, depth: 34),
    );
    engine.execute([UpdateArticle(article)]);
    expect(value(DeviceProperty.width).value, 48);
    expect(value(DeviceProperty.depth).value, 34);
    final c = engine.project.components.first;
    engine.execute([
      UpdateComponent(
        c.copyWith(
          mountingSizeOverrideMm: c.mountingSizeOverrideMm!.copyWith(
            width: null,
          ),
        ),
      ),
    ]);
    expect(value(DeviceProperty.width).value, 52);
    expect(value(DeviceProperty.width).article?.id, article.id);
    expect(value(DeviceProperty.height).value, 72.5);
    expect(engine.undo(), isTrue);
    expect(value(DeviceProperty.width).source, PropertySource.component);
    expect(engine.undo(), isTrue);
    expect(engine.project.sameContent(project), isTrue);
  });

  test('typed quantities, article and occurrence values keep their owners', () {
    final resolver = ProjectResolver(_project('Motor'));
    final values = resolver.properties().toList();
    expect(
      values.where((v) => v.key == DeviceProperty.designation).single.value,
      '-K1',
    );
    final turns = values.where((v) => v.key == DeviceProperty.rotation);
    expect(turns.map((v) => v.occurrence!.device.id), [
      'dev_coil',
      'dev_contact',
      'dev_reference',
    ]);
    expect(
      turns.every(
        (v) =>
            v.source == PropertySource.occurrence &&
            v.unit == PropertyUnit.degree,
      ),
      isTrue,
    );
    final lengths = values.where((v) => v.unit == PropertyUnit.metre);
    expect(lengths.map((v) => v.value), [2.75, 0.5]);
    expect(lengths.first.type, PropertyType.decimal);
    final pieces = values.where((v) => v.unit == PropertyUnit.piece).single;
    expect(pieces.value, 1);
    expect(pieces.display('en'), '1 pc');
    expect(pieces.display('cs'), '1 ks');
    expect(pieces.type, PropertyType.integer);
    expect(
      PropertySearch(
        '2,75 m',
      ).preview(resolver, 'cs').matches.single.property.component?.id,
      'material_run',
    );
    final part = PropertySearch(
      'DEMO-1',
      key: DeviceProperty.partNumber,
      replacement: 'x',
    ).preview(resolver, 'en');
    expect(part.matches.single.property.source, PropertySource.article);
    expect(part.matches.single.property.type, PropertyType.text);
    expect(part.commandsFor(resolver.project), isEmpty);
    expect(
      PropertySearch('Hidden note').preview(resolver, 'en').matches,
      isEmpty,
    );
    expect(PropertySearch('').preview(resolver, 'en').matches, isEmpty);
  });

  test('literal, whole-word and Unicode matches use the original offsets', () {
    String? replace(
      String source,
      String text, {
      bool word = false,
      bool exact = false,
    }) {
      final search = PropertySearch(
        text,
        key: DeviceProperty.description,
        caseSensitive: exact,
        wholeWord: word,
        replacement: r'$1',
      );
      final resolver = ProjectResolver(_project(source));
      return search
          .preview(resolver, 'en')
          .matches
          .where((m) => m.property.component?.id == 'component_relay')
          .firstOrNull
          ?.replacement;
    }

    expect(
      replace('Pump pump pump_2 Waterpump', 'pump', word: true),
      r'$1 $1 pump_2 Waterpump',
    );
    expect(replace('Pump pump', 'pump', exact: true), r'Pump $1');
    expect(replace('Čerpadlo ČERPADLO', 'čerpadlo'), r'$1 $1');
    expect(replace('ẞabİ', 'ab'), r'ẞ$1İ');
    expect(replace('STRAẞE 1', 'straße'), r'$1 1');
    expect(replace('İ', 'i'), r'$1');
    expect(replace('Čerpadlo C\u030cerpadlo', 'cerpadlo'), r'$1 $1');
    expect(replace('Čerpadlo', 'Cerpadlo', exact: true), isNull);
    expect(replace('Aß motór C\u030c', 'motor'), 'Aß \$1 C\u030c');
    expect(replace('ß Straße', 'ss'), r'$1 Stra$1e');
    expect(replace('ß', 's'), isNull);
    expect(replace('sß', 'ss'), r's$1');
    expect(replace('Čerpadlo', '\u030C'), isNull);
    expect(replace('aaaaa', 'aa'), r'$1$1a');
    expect(
      replace('ẞAB ΔAB AB_ AB\u0301 AB', 'ab', word: true),
      r'ẞAB ΔAB AB_ $1 $1',
    );
    expect(replace('a.b a+b axb', 'a.b'), r'$1 a+b axb');
  });

  test('each shared component changes once, all updates undo together', () {
    final project = _project('Pump');
    final original = project.copyWith(
      components: [
        ...project.components,
        const Component(id: 'spare', designation: 'P2', description: 'Pump 2'),
      ],
    );
    final engine = ProjectEngine(original);
    final search = PropertySearch(
      'Pump',
      key: DeviceProperty.description,
      replacement: 'Fan',
    );
    final preview = search.preview(ProjectResolver(original), 'en');
    expect(preview.matches, hasLength(2));
    expect(preview.commandsFor(original, skip: {'spare'}), hasLength(1));
    expect(
      () => preview.commandsFor(original.copyWith(name: 'Elsewhere')),
      _fails('stale_preview'),
    );
    engine.execute(preview.commandsFor(original));
    expect(engine.project.components.first.description, 'Fan');
    expect(engine.project.components.last.description, 'Fan 2');
    expect(engine.project.components.first.note, 'Hidden note');
    expect(engine.undo(), isTrue);
    expect(engine.canUndo, isFalse);
    expect(engine.project.sameContent(original), isTrue);
    expect(() => preview.commandsFor(engine.project), _fails('stale_preview'));
    expect(
      PropertySearch(
        'Pump',
        replacement: 'Fan',
      ).preview(ProjectResolver(original), 'en').commandsFor(original),
      isEmpty,
    );
  });

  for (final sheetId in ['sheet_contact', 'sheet_mounting']) {
    test('a shared component on locked $sheetId cannot change', () {
      final project = _project('Pump');
      final locked = project.copyWith(
        pages: [
          for (final sheet in project.pages)
            sheet.id == sheetId ? sheet.copyWith(locked: true) : sheet,
        ],
      );
      final result = PropertySearch(
        'Pump',
        key: DeviceProperty.description,
        replacement: '',
      ).preview(ProjectResolver(locked), 'en');
      expect(result.matches.single.locked, isTrue);
      expect(result.commandsFor(locked), isEmpty);
    });
  }

  test('refuse expansion and command overflow before returning a preview', () {
    final project = _project('A' * 8192);
    PropertyPreview replace(String text, String value, DeviceProperty key) =>
        PropertySearch(
          text,
          key: key,
          replacement: value,
        ).preview(ProjectResolver(project), 'en');
    expect(
      () => replace('A', 'YY', DeviceProperty.description),
      _fails('invalid_metadata'),
    );
    expect(
      () => replace('N', 'Y' * 200, DeviceProperty.location),
      _fails('invalid_metadata'),
    );
    expect(
      () => replace('N', '\u0000', DeviceProperty.location),
      _fails('invalid_metadata'),
    );
    expect(
      replace('N', 'N', DeviceProperty.location).commandsFor(project),
      isEmpty,
    );
    expect(
      replace(
        'N1',
        '',
        DeviceProperty.location,
      ).commandsFor(project).single.component.location,
      '',
    );
    final large = project.copyWith(
      components: [
        for (var i = 0; i <= ProjectLimits.maxCommands; i++)
          Component(id: 'p$i', designation: 'K$i', description: 'Pump'),
      ],
    );
    expect(
      () => PropertySearch(
        'Pump',
        key: DeviceProperty.description,
        replacement: 'Fan',
      ).preview(ProjectResolver(large), 'en'),
      _fails('limit_exceeded'),
    );
  });
}

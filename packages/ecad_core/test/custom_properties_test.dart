// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:math';
import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/mcp.dart';
import 'package:test/test.dart';
import 'package:ecad_core/src/mcp/schemas.dart' as schemas;
import 'support.dart' show syntheticProject, block;

const part = PropertyTarget(PropertyScope.article, 'article_relay');
const piece = PropertyTarget(PropertyScope.component, 'component_relay');
const symbol = PropertyTarget(
  PropertyScope.occurrence,
  'dev_coil',
  sheetId: 'sheet_control',
);
final label = PropertySpec(
  id: 'label',
  key: 'user.label',
  name: 'Label',
  scope: PropertyScope.component,
  type: CustomType.text,
  local: true,
  defaultValue: 'base',
);
final watts = PropertySpec(
  id: 'watts',
  key: 'user.power',
  name: 'Power',
  scope: PropertyScope.component,
  type: CustomType.quantity,
  unit: DisplayUnit.kW,
  precision: 3,
  access: PropertyAccess.propose,
);
final count = PropertySpec(
  id: 'index',
  key: 'user.index',
  name: 'Index',
  scope: PropertyScope.occurrence,
  type: CustomType.integer,
);
final checked = PropertySpec(
  id: 'checked',
  key: 'user.checked',
  name: 'Checked',
  scope: PropertyScope.article,
  type: CustomType.boolean,
  access: PropertyAccess.read,
);
final book = PropertyBook(specs: [label, watts, count, checked]);
EcadProject project() => DemoProject.create().copyWith(propertyBook: book);
EcadProject reload(EcadProject p) =>
    EcadProject.fromJson(jsonDecode(jsonEncode(p)));
PropertyTable table(EcadProject p) => PropertyTable(ProjectResolver(p));
EcadCommand wire(EcadCommand c) =>
    EcadCommand.fromJson(jsonDecode(jsonEncode(c.toJson())));
Matcher fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

class _OtherSheet extends Sheet {
  _OtherSheet(int n, Device d)
    : super(
        id: 'extra_$n',
        number: 'S$n',
        name: 'Other',
        locked: n.isEven,
        devices: [
          d,
          for (var j = 1; j < 32; j++)
            d.copyWith(
              id: 'reference_${n}_$j',
              mode: OccurrenceMode.reference,
              position: Vec2(100 + 110.0 * (j % 8), 100 + 100.0 * (j ~/ 8)),
            ),
        ],
      );
  int deviceReads = 0;
  @override
  List<Device> get devices {
    deviceReads++;
    return super.devices;
  }
}

void main() {
  test('raw integer tokens are checked before JSON can round them', () {
    final t = table(project());
    List<WriteProperty> read(String token) => t.importJson(
      '[{"objectId":"dev_coil","scope":"occurrence","sheetId":"sheet_control","propertyId":"index","value":$token}]',
    );
    for (final n in [
      '9007199254740990.9',
      '-9007199254740991.1',
      '1e-500',
      '1.0',
      '1e2',
      '9007199254740992',
    ]) {
      expect(() => read(n), fails('invalid_property'), reason: n);
      expect(
        () => decodeEcadJson(
          '{"actions":[{"op":"set_property","propertyId":"index","v\\u0061lue":$n}]}',
        ),
        fails('invalid_property'),
      );
      expect(
        () => decodeEcadJson('{"properties":{"\\u0069ndex":$n}}'),
        fails('invalid_property'),
      );
      expect(() => decodeEcadJson('{"default":$n}'), fails('invalid_property'));
    }
    expect(read('0').single.value, 0);
    expect(read('-9007199254740991').single.value, -9007199254740991);
    expect(read('9007199254740991').single.value, 9007199254740991);
    expect(
      decodeEcadJson(
        r'{"x":0.1,"value":"\"value\": 4.1","properties":{"a":1},"width":12.5}',
      ),
      isA<Map<String, Object?>>(),
    );
  });

  test('property text must survive XML and UTF encoding throughout', () {
    final t = table(project());
    for (final bad in [
      '\u0000',
      '\u000b',
      '\u001f',
      '\ufffe',
      '\uffff',
      '\ud800',
      '\udfff',
    ]) {
      final text = 'left${bad}right';
      expect(() => t.write('label', piece, text), fails('invalid_property'));
      expect(
        () => t.importJson(
          jsonEncode([
            {...piece.toJson(), 'propertyId': 'label', 'value': text},
          ]),
        ),
        fails('invalid_property'),
      );
      expect(
        () => PropertyBag.fromJson({'label': text}),
        throwsA(isA<EcadException>()),
      );
      expect(
        () => PropertySpec.fromJson({...label.toJson(), 'default': text}),
        throwsA(isA<EcadException>()),
      );
      expect(
        () => CaptionEntry('label', prefix: text),
        fails('invalid_caption'),
      );
    }
    expect(label.parse('🙂\t\nŽluťoučký'), '🙂\t\nŽluťoučký');
  });
  test('project templates never grant property sharing', () {
    final source = project();
    for (final template in [
      source,
      ProjectTemplates.capture(source, 'Notes'),
    ]) {
      final result = ProjectTemplates.instantiate(template, 'Fresh');
      expect(
        result.propertyBook.specs.values.map((s) => s.access),
        everyElement(PropertyAccess.private),
      );
    }
    expect(source.propertyBook.specs['checked']!.access, PropertyAccess.read);
  });

  test(
    'definition requirements track overrides and quantity steps across history',
    () {
      final spec = PropertySpec(
        id: 'length',
        key: 'length',
        name: 'Length',
        scope: PropertyScope.component,
        type: CustomType.quantity,
        unit: DisplayUnit.mm,
        precision: 3,
        local: true,
      );
      final current = book.withSpec(spec);
      final reduced = SetPropertyBook(
        current.withSpec(
          PropertySpec.fromJson({...spec.toJson(), 'precision': 2}),
        ),
      );
      final engine = ProjectEngine(project().copyWith(propertyBook: current));
      void rejected() =>
          expect(() => engine.execute([reduced]), fails('property_in_use'));
      engine.execute([
        WriteProperty('length', symbol, spec.parse('-0.001 mm')),
      ]);
      rejected();
      engine.execute([WriteProperty('length', symbol, spec.parse('0 mm'))]);
      engine.execute([reduced]);
      engine.undoSteps(2);
      rejected();
      engine.redo();
      engine.execute([reduced]);
      engine.undoSteps(2);
      engine.execute([const WriteProperty('length', symbol, null), reduced]);
      engine.undo();
      rejected();
      expect(
        () => engine.execute([
          SetPropertyBook(
            current.withSpec(
              PropertySpec.fromJson({...spec.toJson(), 'local': false}),
            ),
          ),
        ]),
        fails('property_in_use'),
      );
    },
  );

  test('tool help follows the active language on each request', () {
    final original = Languages.current;
    addTearDown(() => Languages.current = original);
    final tool = schemas.tools['list_properties']!;
    Languages.current = 'cs';
    expect(tool.toJson()['description'], contains('vlastnosti kusu'));
    Languages.current = 'en';
    expect(tool.toJson()['description'], contains('shared custom properties'));
  });
  test('port blocks share a scheme key for preview, reload and locks', () {
    final p = syntheticProject(
      id: 'block',
      name: 'Block',
      pages: [
        for (final i in [1, 2])
          Sheet(
            id: 'p$i',
            name: 'Field',
            number: '$i',
            locked: i == 2,
            devices: [block('A$i', const Vec2(200, 300), PortSide.right)],
          ),
      ],
    );
    final changed = PropertyBook(
      schemes: [
        CaptionScheme(
          id: 'block',
          name: 'Fields',
          kind: CaptionKind.portBlock,
          layout: CaptionLayout([CaptionEntry('@designation')]),
        ),
      ],
    );
    expect(affectedCaptions(p, changed).map((e) => e.device.id), ['A1', 'A2']);
    expect(
      () => ProjectEngine(p).execute([SetPropertyBook(changed)]),
      fails('locked_sheet'),
    );
    final saved = reload(p.copyWith(propertyBook: changed));
    for (final s in saved.pages) {
      expect(
        saved.propertyBook.layoutFor(s.devices.single)!.entries.single.field,
        '@designation',
      );
    }
  });

  test(
    'a property edit, a scheme and undo skip 500 unrelated sheets',
    () async {
      final records = [
        for (var i = 0; i < 500; i++)
          createBuiltinComponent(
            componentId: 'extra_object_$i',
            deviceId: 'extra_occurrence_$i',
            kind: DeviceKind.contactNo,
            designation: '-Z$i',
            position: const Vec2(200, 300),
          ),
      ];
      final other = [
        for (final (i, r) in records.indexed) _OtherSheet(i, r.device),
      ];
      final base = project();
      final engine = ProjectEngine(
        base.copyWith(
          pages: [...base.pages, ...other],
          components: [...base.components, ...records.map((r) => r.component)],
        ),
      );
      final findings = ProjectFindings(engine.project).items;
      for (final page in other) {
        page.deviceReads = 0;
      }
      void edit(PropertyEdit change) {
        final current = engine.project;
        engine.execute([change], expectedRevision: current.revision);
        expect(ProjectFindings(engine.project).items, same(findings));
        expect(
          other.where((s) => s.deviceReads != 0),
          isEmpty,
          reason: change.runtimeType.toString(),
        );
      }

      final length = PropertySpec(
        id: 'length',
        key: 'length',
        name: 'Length',
        scope: PropertyScope.component,
        type: CustomType.quantity,
        unit: DisplayUnit.mm,
        precision: 3,
      );
      edit(SetPropertyBook(book.withSpec(length)));
      edit(WriteProperty('length', piece, length.parse('1 mm')));
      final reduced = book.withSpec(
        PropertySpec.fromJson({...length.toJson(), 'precision': 2}),
      );
      final delay = Stopwatch()..start();
      final event = Future<int>.delayed(
        Duration.zero,
        () => delay.elapsedMicroseconds,
      );
      final timer = Stopwatch()..start();
      edit(SetPropertyBook(reduced));
      final synchronous = timer.elapsedMicroseconds;
      final next = await event;
      final proposed = reduced.withScheme(
        'coil',
        CaptionScheme(
          id: 'coil',
          name: 'Coil',
          kind: DeviceKind.coil,
          layout: CaptionLayout([CaptionEntry('label')]),
        ),
      );
      timer.reset();
      final ids =
          affectedCaptions(
            engine.project,
            proposed,
          ).map((o) => o.device.id).toList();
      final elapsed = timer.elapsedMicroseconds;
      if (const bool.fromEnvironment('dart.library.js_interop')) {
        expect([synchronous, elapsed], everyElement(lessThan(16000)));
        expect(next, lessThan(100000));
      }
      expect(ids, ['dev_coil', 'dev_reference']);
      expect(other.where((s) => s.deviceReads != 0), isEmpty);
      final many = reduced.withScheme(
        'contact',
        CaptionScheme(
          id: 'contact',
          name: 'Contacts',
          kind: DeviceKind.contactNo,
          layout: CaptionLayout([CaptionEntry('label')]),
        ),
      );
      final captured = engine.project;
      var processed = 0;
      final cancel = Future<void>.delayed(
        Duration.zero,
        () => edit(const WriteProperty('label', piece, 'Pinned')),
      );
      final result = await collectPropertyPreview(
        affectedCaptions(captured, many).map((o) {
          processed++;
          return o.device.id;
        }),
        current:
            () =>
                identical(captured, engine.project) &&
                captured.revision == engine.project.revision,
      );
      await cancel;
      expect(result, isNull);
      expect(processed, inInclusiveRange(1, 512));
      expect(await collectPropertyPreview(ids, current: () => false), isNull);
      expect(await collectPropertyPreview(ids, current: () => true), ids);
      edit(const WriteProperty('label', part, 'Default'));
      edit(const WriteProperty('label', symbol, 'Local'));
      edit(SetPropertyBook(proposed));
      engine.undo();
      expect(ProjectFindings(engine.project).items, same(findings));
      engine.redo();
      expect(ProjectFindings(engine.project).items, same(findings));
      expect(other.where((s) => s.deviceReads != 0), isEmpty);
      expect(table(engine.project).read('label', symbol).value, 'Local');
    },
  );

  test(
    'an explicit equal value stays pinned through edits, rename and reload',
    () {
      final p = project(), engine = ProjectEngine(p);
      PropertyReading value() => table(engine.project).read('label', symbol);
      expect(value().source, isNull);
      engine.execute([wire(table(p).write('label', part, 'base'))]);
      expect(value().source!.key, part.key);
      engine.execute([table(p).write('label', piece, 'base')]);
      final rename = PropertySpec.fromJson({
        ...label.toJson(),
        'name': 'Changed',
        'key': 'user.new',
        'default': 'different',
      });
      engine.execute([
        wire(SetPropertyBook(book.withSpec(rename))),
        table(p).write('label', part, 'other'),
      ], expectedRevision: 2);
      expect(value().value, 'base');
      expect(value().source!.key, piece.key);
      engine.execute([table(p).write('label', symbol, '')]);
      final copy = reload(engine.project);
      expect(copy.sameContent(engine.project), isTrue);
      expect(table(copy).read('label', symbol).value, '');
      expect(table(copy).read('label', symbol).spec.key, 'user.new');
      engine.execute([wire(table(copy).write('label', symbol, null))]);
      expect(value().value, 'base');
      engine.execute([table(copy).write('label', piece, null)]);
      expect(value().value, 'other');
      expect(
        () => engine.execute([SetPropertyBook(book.withoutSpec('label'))]),
        fails('property_in_use'),
      );
      engine.execute([
        table(copy).write('label', part, null),
        SetPropertyBook(book.withoutSpec('label')),
      ]);
      expect(engine.project.propertyBook.specs.containsKey('label'), isFalse);
      engine.undo();
      expect(value().value, 'other');
      engine.redo();
      expect(engine.project.propertyBook.specs.containsKey('label'), isFalse);
    },
  );
  test(
    'typed import distinguishes missing, zero, false and empty; precise conversions without guessing',
    () {
      final p = project(), t = table(p), engine = ProjectEngine(p);
      expect(t.read('watts', piece).value, isNull);
      expect(watts.parse('5,5 kW'), watts.parse('5500 W'));
      expect(watts.display(watts.parse('-1 W'), 'cs'), '-0,001 kW');
      for (final bad in [
        '0.0001',
        '5 V',
        'NaN',
        'Infinity',
        '5e3',
        '1.1 W',
        '1,2.3',
        '5 KW',
      ]) {
        expect(() => watts.parse(bad), fails('invalid_property'), reason: bad);
      }
      final commands = t.importRows([
        {...piece.toJson(), 'propertyId': 'watts', 'value': '0 W'},
        {...part.toJson(), 'propertyId': 'checked', 'value': false},
        {...symbol.toJson(), 'propertyId': 'index', 'value': 0},
        {...symbol.toJson(), 'propertyId': 'label', 'value': ''},
      ]);
      engine.execute(commands.map(wire).toList(), expectedRevision: p.revision);
      final stored = reload(engine.project);
      expect(stored.sameContent(engine.project), isTrue);
      expect(table(stored).read('watts', symbol).display('en'), '0.000 kW');
      expect(table(stored).read('checked', piece).value, false);
      expect(table(stored).read('index', symbol).value, 0);
      expect(table(stored).read('label', symbol).value, '');
      expect(
        () => engine.execute(commands, expectedRevision: p.revision),
        fails('stale_revision'),
      );
      for (final invalid in [
        const WriteProperty('watts', symbol, '10'),
        const WriteProperty('checked', piece, true),
        const WriteProperty('index', symbol, 1.2),
        const WriteProperty('index', symbol, '1'),
      ]) {
        expect(
          () => engine.execute([
            const WriteProperty('label', piece, 'x'),
            invalid,
          ]),
          fails('invalid_property'),
        );
        expect(engine.project.sameContent(stored), isTrue);
      }
      final amps = PropertySpec.fromJson({...watts.toJson(), 'unit': 'A'});
      expect(
        () => engine.execute([SetPropertyBook(book.withSpec(amps))]),
        fails('property_in_use'),
      );
      expect(
        () => PropertyBook(
          specs: [
            label,
            PropertySpec.fromJson({...checked.toJson(), 'key': 'USER.LABEL'}),
          ],
        ),
        fails('property_conflict'),
      );
      engine.undo();
      expect(engine.project.sameContent(p), isTrue);
    },
  );
  test(
    'sheet-only values, local overrides and unused schemas participate in equality and locks',
    () {
      final p = project(), engine = ProjectEngine(p);
      final override = CaptionLayout([
        CaptionEntry('label', anchor: const Vec2(0, 40)),
      ]);
      final local = SetCaptionOverride('sheet_control', 'dev_coil', override);
      engine.execute([wire(local)]);
      expect(engine.project.sameContent(p), isFalse);
      expect(
        () => engine.execute([SetPropertyBook(book.withoutSpec('label'))]),
        fails('property_in_use'),
      );
      engine.execute([const SetSheetLocked('sheet_control', true)]);
      expect(
        () => engine.execute([const WriteProperty('label', part, 'new')]),
        fails('locked_sheet'),
      );
      engine.undo();
      engine.execute([
        wire(const SetCaptionOverride('sheet_control', 'dev_coil', null)),
      ]);
      expect(engine.project.sameContent(p), isTrue);
      final scheme = CaptionScheme(
        id: 'scheme',
        name: 'Coil',
        kind: DeviceKind.coil,
        layout: override,
      );
      final updated = book.withScheme('scheme', scheme);
      expect(affectedCaptions(p, updated).map((e) => e.device.id), [
        'dev_coil',
        'dev_reference',
      ]);
      engine.execute([wire(SetPropertyBook(updated))]);
      expect(reload(engine.project).sameContent(engine.project), isTrue);
      expect(engine.project.sameContent(p), isFalse);
      expect(() => updated.withoutSpec('label'), fails('property_in_use'));
      engine.execute([const SetSheetLocked('sheet_contact', true)]);
      expect(
        () => engine.execute([SetPropertyBook(book)]),
        fails('locked_sheet'),
      );
    },
  );
  test(
    'copy only unifies identical definitions, remaps conflicting rows and caption references',
    () {
      final source = ProjectEngine(project())..execute([
        const WriteProperty('label', piece, 'pinned'),
        const WriteProperty('label', part, 'catalog'),
        const WriteProperty('label', symbol, 'local'),
        SetCaptionOverride(
          symbol.sheetId!,
          symbol.objectId,
          CaptionLayout([CaptionEntry('label')]),
        ),
      ]);
      final fragment = SchematicSelection.capture(
        source.project,
        source.project.pages.first,
        {'dev_coil'},
      );
      final destination = project().copyWith(
        propertyBook: PropertyBook(
          specs: [
            PropertySpec.fromJson({
              ...label.toJson(),
              'id': 'other',
              'name': 'Destination',
            }),
          ],
        ),
      );
      expect(
        () => fragment.prepareCopy(
          destination,
          destination.pages.first,
          sameDocument: false,
        ),
        fails('property_mapping'),
      );
      final copy = fragment.prepareCopy(
        destination,
        destination.pages.first,
        sameDocument: false,
        propertyMapping: {'label': 'other'},
      );
      final result = copy.preview;
      expect(result.components.single.properties.values, {'other': 'pinned'});
      expect(result.articles.single.properties.values, {'other': 'catalog'});
      final device = result.pages.single.devices.single;
      expect(device.properties.values, {'other': 'local'});
      expect(device.captionOverride!.entries.single.field, 'other');
      final same = fragment.prepareCopy(
        project(),
        project().pages.first,
        sameDocument: false,
      );
      expect(same.dependencies.whereType<SetPropertyBook>(), isEmpty);
      final separate = fragment.prepareCopy(
        destination,
        destination.pages.first,
        sameDocument: false,
        propertyMapping: {'label': ''},
      );
      expect(separate.preview.propertyBook.specs.length, 2);
      final engine = ProjectEngine(destination);
      engine.execute([
        ...separate.dependencies,
        ...insertSchematicObjects(
          separate.preview.pages.single,
          const Vec2(180, 0),
          copy: true,
        ),
      ]);
      expect(engine.project.propertyBook.specs.length, 2);
      engine.undo();
      expect(engine.project.sameContent(destination), isTrue);
    },
  );
  test('mapping cannot silently change inherited or printed values', () {
    final changed = PropertyBook(
      specs: [
        PropertySpec.fromJson({...label.toJson(), 'default': 'elsewhere'}),
        PropertySpec.fromJson({...watts.toJson(), 'unit': 'W'}),
      ],
    );
    for (final local in [false, true]) {
      final transfer = PropertyTransfer(book, changed, sameDocument: local);
      expect(transfer.conflicts.map((s) => s.id), ['label', 'watts']);
      expect(transfer.alternatives(label), isEmpty);
      expect(transfer.alternatives(watts), isEmpty);
      final selected = transfer.resolve({'label': '', 'watts': ''});
      expect(selected.book.specs[selected.ids['label']]!.defaultValue, 'base');
      expect(selected.book.specs[selected.ids['watts']]!.unit, DisplayUnit.kW);
    }
  });

  test(
    'selected captions, sources, layers and live permissions survive transfers',
    () {
      final random = Random(72);
      for (var i = 0; i < 32; i++) {
        final base = project();
        final main = i % 4 == 0;
        final original = base.pages[main ? 0 : 1];
        final printable = random.nextBool();
        final visible = random.nextInt(4) != 0;
        final selected = {
          for (final d in original.devices)
            if (random.nextBool()) d.id,
        };
        if (selected.isEmpty) selected.add(original.devices.last.id);
        final layout = CaptionLayout([
          CaptionEntry('label'),
          CaptionEntry('checked', layerId: 'layer'),
        ]);
        final page = original.copyWith(
          drawingLayers: [
            DrawingLayer(
              id: 'layer',
              name: 'Custom',
              printable: printable,
              visible: visible,
            ),
          ],
          devices: [
            for (final d in original.devices)
              d.copyWith(
                captionOverride:
                    d.kind == DeviceKind.coil && random.nextBool()
                        ? null
                        : layout,
                properties:
                    random.nextBool()
                        ? PropertyBag({'label': 'local-$i'})
                        : const PropertyBag.empty(),
              ),
          ],
        );
        final source = base.copyWith(
          pages: [
            for (final s in base.pages)
              if (s.id == page.id) page else s,
          ],
          propertyBook: book.withScheme(
            'coil',
            CaptionScheme(
              id: 'coil',
              name: 'Coil',
              kind: DeviceKind.coil,
              layout: layout,
            ),
          ),
          articles: [
            for (final a in base.articles)
              if (a.id == part.objectId)
                a.copyWith(
                  properties: PropertyBag({
                    'label': 'catalog-$i',
                    'checked': i.isOdd,
                  }),
                )
              else
                a,
          ],
        );
        final fragment = SchematicSelection.capture(source, page, selected);
        final template = SheetTemplates.capture(source, page, 'Saved');
        for (final conflict in [true, false]) {
          final access =
              i % 2 == 0 ? PropertyAccess.private : PropertyAccess.read;
          final target = EcadProject(
            id: 'destination',
            name: 'Destination',
            pages: [
              Sheet(
                id: 'destinationPage',
                name: 'Destination',
                number: '1',
                drawingLayers: [
                  if (conflict)
                    DrawingLayer(
                      id: 'layer',
                      name: 'Other',
                      visible: visible,
                      printable: !printable,
                    ),
                  if (conflict && i.isEven)
                    DrawingLayer(
                      id: 'match',
                      name: 'Match',
                      visible: visible,
                      printable: printable,
                    ),
                ],
              ),
            ],
            propertyBook: PropertyBook(
              specs: [
                if (conflict) ...[
                  PropertySpec.fromJson({
                    ...checked.toJson(),
                    'access': access.name,
                  }),
                  PropertySpec.fromJson({...label.toJson(), 'id': 'other'}),
                ],
              ],
            ),
          );
          final destination = target.pages.single;
          final transfer = fragment.transferTo(
            target,
            destination,
            sameDocument: false,
          );
          expect(transfer.requiresMapping, conflict);
          if (conflict) {
            expect(
              () => fragment.prepareCopy(
                target,
                destination,
                sameDocument: false,
                propertyMapping: {'label': 'other'},
              ),
              fails('property_mapping'),
            );
          }
          final copy = fragment.prepareCopy(
            target,
            destination,
            sameDocument: false,
            propertyMapping: {
              'label': 'other',
              '@layer:layer': i.isEven ? 'match' : '',
            },
          );
          final engine = ProjectEngine(target);
          engine.execute([
            ...copy.dependencies,
            ...insertSchematicObjects(
              copy.preview.pages.single,
              Vec2.zero,
              copy: true,
            ),
          ], expectedRevision: target.revision);
          final actual = reload(engine.project);
          expect(actual.components.single.articleId, main ? isNotNull : isNull);
          expect(
            actual.components.single.valueArticleId,
            actual.articles.single.id,
          );
          expect(buildBom(actual).articles, main ? hasLength(1) : isEmpty);
          final pasted = actual.pages.single;
          final fields = table(actual);
          expect(
            fields.book.specs['checked']!.access,
            conflict ? access : PropertyAccess.private,
          );
          for (final (n, d)
              in page.devices.where((d) => selected.contains(d.id)).indexed) {
            final inserted = pasted.devices[n];
            final owner = PropertyTarget(
              PropertyScope.occurrence,
              inserted.id,
              sheetId: pasted.id,
            );
            for (final id in ['checked', 'label']) {
              final reading = fields.read(
                conflict && id == 'label' ? 'other' : id,
                owner,
              );
              final expected = table(source).read(
                id,
                PropertyTarget(
                  PropertyScope.occurrence,
                  d.id,
                  sheetId: page.id,
                ),
              );
              expect(reading.value, expected.value);
              expect(reading.source?.scope, expected.source?.scope);
            }
            for (final printing in [true, false]) {
              expect(
                fields
                    .captions(pasted, inserted, printing: printing)
                    .map((r) => r.text),
                table(
                  source,
                ).captions(page, d, printing: printing).map((r) => r.text),
              );
            }
          }
          engine.undo();
          expect(engine.project.sameContent(target), isTrue);
          if (conflict) continue;
          final snapshot = reload(template.content);
          final saved = snapshot.pages.single;
          engine.execute(
            SheetTemplates.copyContents(
              engine.project,
              saved,
              saved.copyWith(id: 'inserted', number: '2'),
              origin: snapshot,
              sameDocument: true,
            ),
          );
          final result = engine.project;
          expect(
            result.propertyBook.specs['checked']!.access,
            PropertyAccess.private,
          );
          expect(table(result).shared(result.components.single.id), isEmpty);
          expect(result.pages.last.drawingLayers.single.printable, printable);
          expect(
            result.components.single.valueArticleId,
            result.articles.single.id,
          );
          expect(buildBom(result).articles, main ? hasLength(1) : isEmpty);
        }
      }
    },
  );
  Map<String, Object?> proposal(String id, Object value) => {
    'componentId': piece.objectId,
    'op': 'set_property',
    'propertyId': id,
    'value': value,
  };
  test('MCP filters private rows and plans only opted-in edits', () async {
    final p = project();
    final session = McpSession(
      current: () => p,
      busy: () => false,
      changed: () {},
    );
    addTearDown(session.close);
    final args = {'componentId': piece.objectId};
    final read = await session.call('list_properties', args);
    expect((read['items'] as List).map((r) => r['propertyId']), [
      'watts',
      'checked',
    ]);
    for (final id in ['checked', 'label']) {
      expect(
        () => ActionPlan.build(
          AssistantActions.decodeBatch([proposal(id, 'x')]),
          project: p,
          sheetId: p.pages.first.id,
        ),
        fails('property_restricted'),
      );
    }
    final edits = ActionPlan.build(
      AssistantActions.decodeBatch([proposal('watts', '23 W')]),
      project: p,
      sheetId: p.pages.first.id,
    );
    expect((edits.commands.single as WriteProperty).value, watts.parse('23 W'));
    expect(table(p).read('watts', piece).value, isNull);
  });
  test('the native MCP worker waits for editor approval', () async {
    final p = project(), engine = ProjectEngine(p);
    final session = McpSession(
      current: () => engine.project,
      busy: () => false,
      changed: () {},
    );
    addTearDown(session.close);
    final status = await session.call('editor_status', {});
    final response = await session.call('propose_actions', {
      'documentId': p.id,
      'sessionId': status['sessionId'],
      'requestId': 'custom-1',
      'issuedAt': status['now'],
      'baseRevision': 0,
      'sheetId': p.pages.first.id,
      'selectedDeviceIds': <String>[],
      'actions': [proposal('watts', '23 W')],
    });
    expect(session.pending, isNotNull, reason: '$response');
    expect(engine.project, same(p));
    final pending = session.pending!;
    expect(table(pending.after).read('watts', piece).display('en'), '0.023 kW');
    expect(
      session.approve(pending, () {
        engine.execute(pending.plan.commands, expectedRevision: p.revision);
        return true;
      }),
      isTrue,
    );
    expect(
      table(engine.project).read('watts', piece).display('en'),
      '0.023 kW',
    );
    engine.undo();
    expect(engine.project.sameContent(p), isTrue);
  }, testOn: 'vm');
}

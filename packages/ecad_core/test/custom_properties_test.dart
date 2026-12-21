// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/mcp.dart';
import 'package:test/test.dart';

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
        devices: [d],
      );
  int deviceReads = 0;
  @override
  List<Device> get devices {
    deviceReads++;
    return super.devices;
  }
}

void main() {
  test('a property edit, a scheme and undo skip 500 unrelated sheets', () {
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

    edit(const WriteProperty('label', piece, 'Pinned'));
    edit(const WriteProperty('label', part, 'Default'));
    edit(const WriteProperty('label', symbol, 'Local'));
    edit(
      SetPropertyBook(
        book.withScheme(
          'coil',
          CaptionScheme(
            id: 'coil',
            name: 'Coil',
            kind: DeviceKind.coil,
            layout: CaptionLayout([CaptionEntry('label')]),
          ),
        ),
      ),
    );
    engine.undo();
    expect(ProjectFindings(engine.project).items, same(findings));
    engine.redo();
    expect(ProjectFindings(engine.project).items, same(findings));
    expect(other.where((s) => s.deviceReads != 0), isEmpty);
    expect(table(engine.project).read('label', symbol).value, 'Local');
  });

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

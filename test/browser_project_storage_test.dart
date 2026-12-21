// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/services/document_session.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/project_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _record(String id, String token) => jsonEncode({
  'version': 2,
  'sessionId': id,
  'storageToken': token,
  'name': 'Browser project',
  'revision': 0,
  'savedRevision': 0,
  'project':
      EcadProject(
        id: 'project',
        name: 'Browser project',
        pages: [Sheet(id: 'sheet', name: 'Sheet', number: '1')],
      ).toJson(),
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  _workingCopies();

  test('simultaneous stale writers preserve typed conflicts', () async {
    final first = createProjectStorage(), second = createProjectStorage();
    final original = 'a' * 64, left = 'b' * 64, right = 'c' * 64;
    await first.write(
      'shared',
      _record('shared', original),
      expectedToken: null,
    );
    final saving = first.write(
      'shared',
      _record('shared', left),
      expectedToken: original,
    );
    final stale = second
        .write('shared', _record('shared', right), expectedToken: original)
        .then<Object?>((_) => null, onError: (Object error) => error);
    await saving;
    expect(await stale, isA<ProjectStorageConflict>());
    expect(jsonDecode((await second.read('shared'))!)['storageToken'], left);
    await second.remove('shared', expectedToken: left);
  }, skip: !kIsWeb);

  test(
    'the most recent browser write comes first across storage instances',
    () async {
      final storage = createProjectStorage();
      await storage.write(
        'first',
        _record('first', 'a' * 64),
        expectedToken: null,
      );
      await storage.write(
        'second',
        _record('second', 'b' * 64),
        expectedToken: null,
      );
      final other = createProjectStorage();
      expect(await other.list(), ['second', 'first']);
      await other.write(
        'first',
        _record('first', 'c' * 64),
        expectedToken: 'a' * 64,
      );
      expect(await storage.list(), ['first', 'second']);
      expect(projectStorageToken(await storage.readHeader('first')), 'c' * 64);
      await storage.remove('first', expectedToken: 'c' * 64);
      expect(await other.list(), ['second']);
      expect(await other.read('first'), isNull);
      expect(await other.readHeader('first'), isNull);
      await other.remove('second', expectedToken: 'b' * 64);
    },
    skip: !kIsWeb,
  );

  test('browser deletion cannot discard a newer checkpoint', () async {
    final storage = createProjectStorage();
    final before = 'a' * 64, after = 'b' * 64;
    await storage.write(
      'shared',
      _record('shared', before),
      expectedToken: null,
    );
    await storage.write(
      'shared',
      _record('shared', after),
      expectedToken: before,
    );
    await expectLater(
      storage.remove('shared', expectedToken: before),
      throwsA(isA<ProjectStorageConflict>()),
    );
    expect(jsonDecode((await storage.read('shared'))!)['storageToken'], after);
    await storage.remove('shared', expectedToken: after);
    expect(await storage.list(), isEmpty);
  }, skip: !kIsWeb);
}

class _CountedSheet extends Sheet {
  _CountedSheet(String id) : super(id: id, name: id, number: id);
  int encodings = 0;

  @override
  Map<String, Object?> toJson({JsonRecords records = encodeRecords}) {
    encodings++;
    return super.toJson(records: records);
  }
}

class _CountedList<T> extends UnmodifiableListView<T> {
  _CountedList(super.source);
  int reads = 0;

  @override
  T operator [](int index) {
    reads++;
    return super[index];
  }
}

class _Polygon extends DrawingGeometry {
  _Polygon(this.vertices) : super(DrawingShape.polygon, vertices);
  final _CountedList<Vec2> vertices;

  @override
  List<Vec2> get points => vertices;
}

class _Function extends ComponentFunction {
  _Function(String id, this.ids) : super(id: id, name: id, terminalIds: ids);
  final _CountedList<String> ids;

  @override
  List<String> get terminalIds => ids;
}

class _ObservedPersistence extends ProjectPersistence {
  _ObservedPersistence() : super(storage: createProjectStorage());
  final revisions = <int>[];

  @override
  Future<String> saveWorkingCopy(
    WorkingCopy copy, {
    EncodedProject? encoded,
  }) async {
    final token = await super.saveWorkingCopy(copy, encoded: encoded);
    revisions.add(copy.project.revision);
    return token;
  }
}

EcadProject _largeProject({bool titleBlock = true}) {
  final document = SheetDocument('Notes.txt', utf8.encode('Žluťoučký ' * 5000));
  final attachment = Sheet(
    id: 'notes',
    name: 'Notes',
    number: '2',
    type: SheetType.form,
    document: document,
    graphics: [document.caption('caption')],
  );
  final seeds = [
    for (var i = 0; i < 80; i++)
      createBuiltinComponent(
        componentId: 'component_$i',
        deviceId: 'device_$i',
        designation: '-Q${i + 1}',
        kind: DeviceKind.breaker,
        position: Vec2(100.0 + (i % 10) * 80, 100.0 + (i ~/ 10) * 70),
      ),
  ];
  return EcadProject(
    id: 'drawing',
    name: 'Přípojnice',
    continuationFormat: '>{ref}',
    pageSeparator: '-',
    articles: [
      Article(
        id: 'item',
        name: 'Lead',
        unit: QuantityUnit.metre,
        packSize: const Quantity.millimetres(625),
        unitPrice: ArticlePrice(amount: '987654321098.123456', currency: 'CZK'),
        attachments: ArticleAttachments([document]),
      ),
      Article(
        id: 'relay',
        name: 'Test relay',
        unit: QuantityUnit.piece,
        composition: ArticleComposition(
          functions: [
            ArticleFunctionTemplate(DeviceKind.coil, ['A1', 'A2']),
          ],
          parts: const [
            ArticlePart(
              articleId: 'holder',
              role: ArticlePartRole.requiredAccessory,
            ),
          ],
        ),
      ),
      const Article(
        id: 'holder',
        name: 'Test holder',
        unit: QuantityUnit.piece,
      ),
    ],
    sections: const [SheetSection(id: 'group', name: 'Group', number: '4')],
    sheetProfiles: const [
      SheetProfile(
        id: 'draft',
        name: 'Draft',
        base: SheetType.multiLine,
        analysed: false,
      ),
    ],
    sheetTemplates: [
      SheetTemplate(
        EcadProject(id: 'template', name: 'Template', pages: [attachment]),
      ),
    ],
    components: seeds.map((item) => item.component).toList(),
    pages: [
      Sheet(
        id: 'plan',
        number: '4-1',
        sectionId: 'group',
        profileId: 'draft',
        name: 'Plan',
        jumpStyle: JumpStyle.bridge,
        jumpWire: JumpWire.horizontal,
        teeDot: TeeDot.large,
        drawingLayers: const [DrawingLayer(id: 'outline', name: 'Outline')],
        activeLayerId: 'outline',
        devices: seeds.map((item) => item.device).toList(),
        graphics: [
          drawingFromPoints(
            'line',
            DrawingGeometry(DrawingShape.line, const [
              Vec2(60, 60),
              Vec2(90, 90),
            ]),
          ).copyWith(layerId: 'outline'),
          DrawingElement(
            id: 'graphic',
            kind: DrawingKind.text,
            position: const Vec2(100, 50),
            width: 300,
            height: 50,
            fill: '#000000',
            text: '${'a' * 32767}💡\n"α"',
          ),
          DrawingElement(
            id: 'path',
            kind: DrawingKind.path,
            position: const Vec2(30, 40),
            width: 300,
            height: 300,
            stroke: '#000000',
            path: [
              for (var i = 0; i < 300; i++)
                PathSegment(
                  verb: i == 0 ? PathVerb.moveTo : PathVerb.lineTo,
                  points: [Vec2(i.toDouble(), i * 0.5)],
                ),
            ],
          ),
        ],
      ),
      attachment.copyWith(
        locked: true,
        frame: FrameChoice.inherit(titleBlock: titleBlock),
      ),
    ],
  );
}

Future<void> _interruptEncoding(
  EcadProject project,
  _CountedList<Object> items,
  int expectedReads,
) async {
  final persistence = _ObservedPersistence();
  items.reads = 0;
  persistence.warmRecords(project, () => items.reads == 0);
  await SchedulerBinding.instance.scheduleTask(() {}, Priority.idle - 1);
  expect(items.reads, inExclusiveRange(0, expectedReads));
  expect(persistence.revisions, isEmpty);

  items.reads = 0;
  persistence.warmRecords(project, () => true);
  await SchedulerBinding.instance.scheduleTask(() {}, Priority.idle - 1);
  expect(items.reads, expectedReads);
  final encoded = await persistence.prepareProject(project);
  expect(items.reads, expectedReads);
  expect(encoded.source, persistence.encode(project));
  expect(encoded.bytes, utf8.encode(encoded.source));
}

void _workingCopies() {
  test('idle work can stop inside a single polygon', () async {
    final points = _CountedList([
      const Vec2(0, -0.0),
      const Vec2(1e-8, .25),
      for (var i = 2; i < ProjectLimits.maxPathSegments - 2; i++)
        Vec2(i / 11, (i % 71).toDouble()),
    ]);
    final polygon = drawingFromPoints('outline', _Polygon(points));
    final project = EcadProject(
      id: 'drawing',
      name: 'Plan',
      pages: [
        Sheet(id: 's', name: 'Plan', number: '1', graphics: [polygon]),
      ],
    );
    await _interruptEncoding(project, points, points.length);
  }, skip: !kIsWeb);

  test('idle work can stop inside nested lists of one component', () async {
    final ids = _CountedList([for (var i = 0; i < 256; i++) 't$i']);
    final model = ElectricalModel(
      terminals: [
        for (final id in ids) ComponentTerminal(id: id, designation: id),
      ],
      functions: [for (var i = 0; i < 64; i++) _Function('f$i', ids)],
    );
    final project = EcadProject(
      id: 'drawing',
      name: 'Plan',
      components: [Component(id: 'c', designation: '-X1', electrical: model)],
      pages: [Sheet(id: 's', name: 'Plan', number: '1')],
    );
    await _interruptEncoding(project, ids, ids.length * model.functions.length);
  }, skip: !kIsWeb);

  test('idle encoding prepares only the current open document', () async {
    final old = _CountedSheet('old'), closed = _CountedSheet('closed');
    final first = _CountedSheet('first'), other = _CountedSheet('other');
    EcadProject project(List<Sheet> sheets) =>
        EcadProject(id: 'drawing', name: 'Plan', pages: sheets);
    final persistence = _ObservedPersistence();
    final session = DocumentSession(project([old]), persistence: persistence);
    session.replace(project([first, other]));
    final before = (old.encodings, other.encodings);
    await SchedulerBinding.instance.scheduleTask(() {}, Priority.idle - 1);
    expect(old.encodings, before.$1);
    expect(other.encodings, before.$2 + 1);
    expect(persistence.revisions, isEmpty);
    session.engine.execute([UpdateSheet(first.copyWith(name: 'Changed'))]);
    final count = other.encodings;
    final encoded = await persistence.prepareProject(session.project);
    expect(other.encodings, count);
    expect(encoded.source, persistence.encode(session.project));
    session.replace(project([closed]));
    session.dispose();
    final last = closed.encodings;
    await SchedulerBinding.instance.scheduleTask(() {}, Priority.idle - 1);
    expect(closed.encodings, last);
  }, skip: !kIsWeb);

  test(
    'web encoding reuses unchanged sheets and drops superseded versions',
    () async {
      final persistence = ProjectPersistence();
      final first = _CountedSheet('first');
      final other = _CountedSheet('other');
      final engine = ProjectEngine(
        EcadProject(id: 'drawing', name: 'Plan', pages: [first, other]),
      );
      final original = await persistence.prepareProject(engine.project);
      engine.execute([UpdateSheet(first.copyWith(name: 'Changed'))]);
      await persistence.prepareProject(engine.project);
      expect(engine.undo(), isTrue);
      final before = (first.encodings, other.encodings);
      final restored = await persistence.prepareProject(engine.project);
      expect(first.encodings, before.$1 + 1);
      expect(other.encodings, before.$2);
      expect(restored.source, persistence.encode(engine.project));
      expect(
        jsonDecode(restored.source)['pages'],
        jsonDecode(original.source)['pages'],
      );
    },
    skip: !kIsWeb,
  );

  test(
    'browser encoding yields and keeps canonical bytes and both digests',
    () async {
      final persistence = ProjectPersistence(storage: createProjectStorage());
      final project = _largeProject();
      var yielded = false;
      Timer.run(() => yielded = true);
      final encoded = await persistence.prepareProject(project);
      expect(yielded, isTrue);
      expect(encoded.source, persistence.encode(project));
      expect(encoded.bytes, utf8.encode(encoded.source));
      expect(encoded.hash, sha256.convert(encoded.bytes).toString());
      const id = 'synthetic';
      final token = await persistence.saveWorkingCopy(
        WorkingCopy(project, sessionId: id),
        encoded: encoded,
      );
      final source = (await persistence.storage.read(id))!;
      final header = (await persistence.storage.readHeader(id))!;
      expect(header, projectStorageHeader(source));
      expect(header.length, lessThan(1024));
      final metadata = projectStorageMetadata(source)..remove('storageToken');
      expect(
        token,
        sha256.convert([
          ...utf8.encode(jsonEncode(metadata)),
          ...encoded.bytes,
        ]).toString(),
      );
      expect(
        (await persistence.loadAutosave(sessionId: id))!.project.toJson(),
        project.toJson(),
      );
      await persistence.storage.remove(id, expectedToken: token);
    },
    skip: !kIsWeb,
  );

  test('a locked attachment protects the printed project name', () {
    final project = _largeProject();
    final editor = EditorController(
      initialProject: project,
      autosaveEnabled: false,
    );
    addTearDown(editor.dispose);
    expect(editor.execute([const RenameProject('First')], 'First'), isFalse);
    expect(editor.status, Msg.lockedSheetPrint('2').render());
    expect(editor.project, same(project));
    expect(editor.canUndo, isFalse);
  });

  test(
    'rapid edits and history during a save end at the last revision',
    () async {
      final persistence = _ObservedPersistence();
      final editor = EditorController(
        initialProject: _largeProject(titleBlock: false),
        persistence: persistence,
      );
      addTearDown(editor.dispose);
      expect(editor.execute([const RenameProject('First')], 'First'), isTrue);
      final save = editor.flushWorkingCopy();
      await Future<void>.delayed(Duration.zero);
      expect(persistence.revisions, isEmpty);
      editor.undo();
      editor.redo();
      expect(editor.execute([const RenameProject('Last')], 'Last'), isTrue);
      expect(await save, isTrue, reason: editor.status);
      expect(persistence.revisions, [1, 4]);
      final saved = await persistence.loadAutosave(
        sessionId: editor.documentSessionId,
      );
      expect(saved!.project.revision, 4);
      expect(saved.project.name, 'Last');
      expect(editor.changesSaved, isTrue);
      await persistence.storage.remove(
        editor.documentSessionId,
        expectedToken: saved.storageToken,
      );
    },
    skip: !kIsWeb,
  );
}

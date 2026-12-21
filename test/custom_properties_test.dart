// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
import 'package:open_ecad/services/schematic_placement.dart';
import 'package:open_ecad/widgets/inventory.dart';

import 'linked_block_fixture.dart' show placedTextBlock;
import 'localization_test.dart' show pdfText;
import 'wiring_fixtures.dart' show wiringScene;

EcadProject _project(
  List<CaptionEntry> entries, {
  String value = 'Úroveň <&> 789',
}) {
  final demo = DemoProject.create();
  return demo.copyWith(
    propertyBook: PropertyBook(
      specs: [
        PropertySpec(
          id: 'text',
          key: 'extra',
          name: 'Extra',
          scope: PropertyScope.component,
          type: CustomType.text,
          defaultValue: value,
        ),
      ],
      schemes: [
        CaptionScheme(
          id: 'scheme',
          name: 'Coils',
          kind: DeviceKind.coil,
          layout: CaptionLayout(entries),
        ),
      ],
    ),
    pages: [
      demo.pages.first.copyWith(
        drawingLayers: const [
          DrawingLayer(id: 'guide', name: 'Guide', printable: false),
        ],
        devices: [
          demo.pages.first.devices.single.copyWith(
            rotation: 90,
            mirrored: true,
          ),
        ],
        wires: const [],
      ),
      ...demo.pages.skip(1),
    ],
  );
}

SchematicLayout _layout(EcadProject project, int index) =>
    SchematicLayout(ProjectResolver(project), project.pages[index]);

const _longCaption = 'Exhaust fan motor protection relay 24 VDC';

EcadProject _edgeProject() {
  final p = _project([
    CaptionEntry('text', anchor: const Vec2(40, 0)),
  ], value: 'K1');
  final page = p.pages.first;
  return p.copyWith(
    pages: [
      page.copyWith(
        devices: [
          page.devices.single.copyWith(
            position: const Vec2(1000, 250),
            rotation: 0,
            mirrored: false,
          ),
        ],
      ),
      ...p.pages.skip(1),
    ],
  );
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _input(WidgetTester tester, String label, String value) =>
    tester.enterText(
      find
          .byWidgetPredicate(
            (w) => w is TextField && w.decoration?.labelText == label,
          )
          .last,
      value,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'random transactions preserve every locked SVG or leave the revision and history intact',
    () async {
      await ExportFonts.load();
      final random = Random(81);
      final export = ProjectExportService();
      const article = PropertyTarget(PropertyScope.article, 'article_relay');
      const piece = PropertyTarget(PropertyScope.component, 'component_relay');
      const guide = DrawingLayer(id: 'guide', name: 'Guide', printable: false);
      CaptionEntry overlay() => CaptionEntry(
        'text',
        layerId: guide.id,
        wrap: 1,
        anchor: const Vec2(60, 40),
      );
      StructureContext path(String parent) =>
          StructureContext(locationPath: [parent, 'Room']);
      for (final locked in [
        {'sheet_contact'},
        {'sheet_components'},
        {'sheet_control', 'sheet_components'},
        {'sheet_control', 'sheet_contact'},
      ]) {
        final source = _project([
          overlay(),
          CaptionEntry('@designation'),
        ], value: 'A');
        final standalone =
            locked.length == 1 && locked.contains('sheet_contact');
        final first = source.pages.first, second = source.pages[1];
        final printed = PropertySpec(
          id: 'printed',
          key: 'printed',
          name: 'Printed',
          scope: PropertyScope.component,
          type: CustomType.text,
          defaultValue: 'base',
        );
        final seed = source.copyWith(
          propertyBook: source.propertyBook.withSpec(printed),
          components: [
            source.components.first.copyWith(
              designation: null,
              reference: ComponentReference(
                context: path('X'),
                localDesignation: 'K1',
              ),
            ),
            ...source.components.skip(1),
          ],
          pages: [
            first.copyWith(
              locked: locked.contains(first.id),
              structure: path('A'),
              devices: [
                first.devices.single.copyWith(
                  labels: DeviceLabels(
                    contactImage:
                        standalone ? null : const ContactImageSettings(),
                  ),
                ),
              ],
              continuations: standalone ? const [] : first.continuations,
            ),
            second.copyWith(
              locked: locked.contains(second.id),
              drawingLayers: const [guide],
              devices: [
                for (final d in second.devices)
                  if (d.id == 'dev_contact' && !standalone)
                    d.copyWith(
                      captionOverride: CaptionLayout([
                        CaptionEntry('@designation'),
                        CaptionEntry('printed'),
                      ]),
                    )
                  else
                    d,
              ],
              continuations: standalone ? const [] : second.continuations,
              wires: standalone ? const [] : second.wires,
            ),
            for (final sheet in source.pages.skip(2))
              sheet.copyWith(locked: locked.contains(sheet.id)),
          ],
        );
        final engine = ProjectEngine(seed);
        Map<String, String> snapshot(EcadProject project) => {
          for (final id in locked) id: export.svg(project, sheetId: id),
        };
        var accepted = 0, rejected = 0;
        bool run(List<EcadCommand> commands) {
          final before = engine.project;
          final svg = snapshot(before);
          final data = jsonEncode(before);
          final history = engine.undoHistory.length;
          try {
            engine.execute(commands, expectedRevision: before.revision);
          } on EcadException catch (e) {
            expect(e.code, 'locked_sheet', reason: '$locked $commands');
            expect(engine.project, same(before));
            expect(jsonEncode(engine.project), data);
            expect(engine.undoHistory, hasLength(history));
            rejected++;
            return false;
          }
          final after = snapshot(engine.project);
          final reloaded = snapshot(
            EcadProject.fromJson(decodeEcadJson(jsonEncode(engine.project))),
          );
          for (final id in locked) {
            expect(
              after[id] == svg[id] && reloaded[id] == svg[id],
              isTrue,
              reason: '$id changed after $commands',
            );
          }
          accepted++;
          return true;
        }

        if (standalone) {
          expect(
            run([
              MoveStructureBranch(
                StructureAspect.location,
                ['A', 'Room'],
                ['B', 'Room'],
              ),
            ]),
            isFalse,
          );
        }
        if (locked.length == 1 && locked.contains('sheet_components')) {
          expect(
            run([
              MoveStructureBranch(
                StructureAspect.location,
                ['X', 'Room'],
                ['Y', 'Room'],
              ),
            ]),
            isFalse,
          );
        }
        expect(run([const WriteProperty('text', article, 'ABCD')]), isTrue);
        final order = [
          for (var round = 0; round < 3; round++)
            ...List.generate(10, (i) => i),
        ]..shuffle(random);
        for (final (i, op) in order.indexed) {
          final p = engine.project;
          final component = p.components.first;
          final page = p.pages.first;
          final value = 'v${random.nextInt(99999)}';
          final commands = <EcadCommand>[
            if (random.nextBool())
              UpdateArticle(p.articles.first.copyWith(note: 'private-$value')),
            switch (op) {
              0 => WriteProperty('text', article, value),
              1 =>
                PropertyTable(ProjectResolver(p))
                    .importJson(
                      jsonEncode([
                        {
                          ...piece.toJson(),
                          'propertyId': 'text',
                          'value': value,
                        },
                      ]),
                    )
                    .single,
              2 => SetPropertyBook(
                p.propertyBook.withScheme(
                  'scheme',
                  CaptionScheme(
                    id: 'scheme',
                    name: 'Coils',
                    kind: DeviceKind.coil,
                    layout: CaptionLayout([
                      overlay(),
                      CaptionEntry('@designation', wrap: 4, prefix: value),
                    ]),
                  ),
                ),
              ),
              3 => RenameStructureBranch(
                StructureAspect.location,
                page.structure.locationPath,
                ['A', 'Area$i'],
              ),
              4 => MoveStructureBranch(
                StructureAspect.location,
                component.reference!.context.locationPath,
                ['X$i', 'Room'],
              ),
              5 => UpdateComponent(component.copyWith(description: value)),
              6 => UpdateArticle(
                p.articles.first.copyWith(specification: value),
              ),
              7 => SetCaptionOverride(
                page.id,
                page.devices.single.id,
                CaptionLayout([CaptionEntry('text', prefix: value)]),
              ),
              8 => SetPropertyBook(
                p.propertyBook.withSpec(
                  PropertySpec.fromJson({
                    ...printed.toJson(),
                    'default': value,
                  }),
                ),
              ),
              _ => UpdateSheet(
                page.copyWith(
                  structureAreas: [
                    StructureArea(
                      id: 'area',
                      start: const Vec2(20, 20),
                      end: const Vec2(80, 80),
                      structure: path('Area$i'),
                    ),
                  ],
                ),
              ),
            },
          ];
          run(commands);
        }
        expect(accepted, greaterThan(3));
        expect(rejected, greaterThan(2));
        final result = engine.project;
        final count = engine.undoHistory.length;
        final issued = snapshot(seed);
        engine.undoSteps(count, expectedRevision: result.revision);
        expect(engine.project.sameContent(seed), isTrue);
        expect(snapshot(engine.project), issued);
        engine.redoSteps(count, expectedRevision: engine.project.revision);
        expect(engine.project.sameContent(result), isTrue);
        expect(snapshot(engine.project), issued);
      }
    },
  );

  test('manual legacy offsets cannot displace anchored fields', () async {
    await ExportFonts.load();
    const anchor = Vec2(70, 50);
    final p = _project([CaptionEntry('text', anchor: anchor)]);
    final sheet = p.pages.first;
    final d = sheet.devices.single.copyWith(
      labels: DeviceLabels(caption: const Vec2(-70, -50)),
    );
    final edited = p.copyWith(
      pages: [
        sheet.copyWith(devices: [d]),
        ...p.pages.skip(1),
      ],
    );
    final line = _layout(edited, 0).printableLines(d.id).first;
    final point = d.transform.toWorld(anchor);
    expect(line.baseline, point.y);
    expect(line.bounds.left, point.x);
  });
  test(
    'a screen overlay changes neither printing nor reference placement',
    () async {
      await ExportFonts.load();
      final p = _project([
        CaptionEntry(
          'text',
          layerId: 'guide',
          wrap: 1,
          anchor: const Vec2(60, 40),
        ),
        CaptionEntry('@designation'),
      ], value: 'A');
      final engine = ProjectEngine(p)
        ..execute([SetSheetLocked(p.pages.first.id, true)]);
      final before = engine.project;
      String svg(EcadProject project) =>
          ProjectExportService().svg(project, sheetId: p.pages.first.id);
      final output = svg(before);
      engine.execute([
        const WriteProperty(
          'text',
          PropertyTarget(PropertyScope.article, 'article_relay'),
          'ABCD',
        ),
      ]);
      final after = engine.project;
      expect(_layout(after, 0).captionLines['dev_coil']!.length, 5);
      expect(svg(after), output);
      expect(
        _layout(after, 0).printableLines('dev_coil'),
        _layout(before, 0).printableLines('dev_coil'),
      );
    },
  );

  test(
    'a standard caption survives a foreign default and repeated transfers',
    () async {
      await ExportFonts.load();
      final source = DemoProject.create();
      final page = source.pages[1];
      final d = page.devices.first;
      final target = EcadProject(
        id: 'dest',
        name: 'Destination',
        pages: [Sheet(id: 'to', number: '1', name: 'To')],
        propertyBook: PropertyBook(
          schemes: [
            CaptionScheme(
              id: 'target',
              name: 'Target',
              kind: d.captionKind,
              layout: CaptionLayout([]),
            ),
          ],
        ),
      );
      List<String> caption(EcadProject project, int sheet, String id) =>
          _layout(
            project,
            sheet,
          ).printableLines(id).map((l) => l.text).toList();
      final expected = caption(source, 1, d.id);
      expect(expected.join(' '), contains(source.articles.first.specification));
      var fragment = SchematicSelection.capture(source, page, {d.id});
      for (var i = 0; i < 2; i++) {
        final copy = fragment.prepareCopy(
          target,
          target.pages.first,
          sameDocument: false,
        );
        final engine = ProjectEngine(target)..execute([
          ...copy.dependencies,
          ...insertSchematicObjects(
            copy.preview.pages.single,
            const Vec2(0, 0),
            copy: true,
          ),
        ]);
        final result = EcadProject.fromJson(
          decodeEcadJson(jsonEncode(engine.project)),
        );
        final next = result.pages.first.devices.single;
        expect(next.captionOverride?.standard, isTrue);
        expect(caption(result, 0, next.id), expected);
        expect(buildBom(result).articles, isEmpty);
        fragment = SchematicSelection.capture(result, result.pages.first, {
          next.id,
        });
        engine.execute([SetCaptionOverride('to', next.id, null)]);
        expect(caption(engine.project, 0, next.id), isEmpty);
      }
    },
  );

  test(
    'wrapped fields retain their text, local anchor and printable layers',
    () async {
      await ExportFonts.load();
      const anchor = Vec2(55, 60);
      final project = _project([
        CaptionEntry(
          'text',
          prefix: 'AB',
          suffix: 'XY',
          anchor: anchor,
          wrap: 8,
          scale: 1.5,
        ),
        CaptionEntry('@designation', prefix: 'Screen-only', layerId: 'guide'),
        CaptionEntry('@description', prefix: 'Hidden', visible: false),
      ]);
      final p = EcadProject.fromJson(jsonDecode(jsonEncode(project)));
      final page = p.pages.first;
      final layout = _layout(p, 0);
      final position = page.devices.single.transform.toWorld(anchor);
      final lines = layout.printableLines('dev_coil').toList();
      expect(lines.map((line) => line.text).join(), 'ABÚroveň <&> 789XY');
      expect(lines.length, 3);
      expect(lines.first.bounds.left, position.x);
      expect(lines.first.baseline, position.y);
      expect(lines.first.size, 13.5);
      expect(
        layout.captionLines['dev_coil']!.last.text,
        startsWith('Screen-only'),
      );
      final export = ProjectExportService();
      final svg = export.svg(p, sheetId: page.id);
      expect(svg, contains('&lt;&amp;&gt;'));
      expect(svg, contains('XY'));
      expect(svg, isNot(contains('Screen-only')));
      expect(svg, isNot(contains('Hidden')));
      expect(await export.pdf(p, sheetId: page.id), isNotEmpty);
    },
  );

  test('caption whitespace survives wrapping and XML escaping', () async {
    await ExportFonts.load();
    final p = _project([CaptionEntry('text', wrap: 4)], value: ' A   <  ');
    final page = p.pages.first;
    expect(_layout(p, 0).printableLines('dev_coil').map((l) => l.text), [
      ' A  ',
      ' <  ',
    ]);
    final export = ProjectExportService();
    final svg = export.svg(p, sheetId: page.id);
    expect(svg, contains('xml:space="preserve"> A  </text>'));
    expect(svg, contains('xml:space="preserve"> &lt;  </text>'));
    expect(await export.pdf(p, sheetId: page.id), isNotEmpty);
  });

  test(
    'an issued A3 sheet omits a field beyond the paper in SVG and PDF',
    () async {
      await ExportFonts.load();
      final engine = ProjectEngine(_edgeProject());
      const target = PropertyTarget(PropertyScope.component, 'component_relay');
      final page = engine.project.pages.first;
      final id = page.devices.single.id;
      expect(_layout(engine.project, 0).printableLines(id).single.text, 'K1');
      void edit(EcadCommand command) {
        final before = engine.project;
        engine.execute(
          [command],
          expectedRevision: before.revision,
          validateCandidate:
              (next) => checkSchematicPlacement(before, next, [command]),
        );
      }

      edit(const WriteProperty('text', target, _longCaption));
      edit(SetSheetLocked(page.id, true));
      final issued = engine.project;
      expect(issued.pages.first.locked, isTrue);
      final layout = _layout(issued, 0);
      expect(layout.printableLines(id), isEmpty);
      expect(layout.references[id], isNotEmpty);
      final warning = Msg.captionOutsidePaper(id, fullPageDesignation(page), 1);
      expect(
        layoutDocument(issued).firstPageFor(page.id).diagnostics,
        contains(warning.render()),
      );

      final export = ProjectExportService();
      final warnings = <CoreText>[];
      final svg = export.svg(issued, sheetId: page.id, onWarning: warnings.add);
      expect(svg, isNot(contains('Exhaust')));
      expect(svg, contains('data-device="dev_coil"'));
      expect(warnings.single.render('cs'), warning.render('cs'));
      warnings.clear();
      final pdf = await export.pdf(issued, onWarning: warnings.add);
      expect(pdf, isNotEmpty);
      expect(warnings.single.render('en'), warning.render('en'));
      if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
        final text = await pdfText(pdf, python);
        expect('Exhaust'.allMatches(text), hasLength(1));
        expect(
          await pdfText(await export.pdf(issued, sheetId: page.id), python),
          isNot(contains('Exhaust')),
        );
      }
      edit(
        const WriteProperty(
          'text',
          target,
          'Another very long equipment description',
        ),
      );
      expect(export.svg(engine.project, sheetId: page.id), svg);
      expect(
        () => edit(const WriteProperty('text', target, 'K1')),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'locked_sheet'),
        ),
      );
      expect(engine.undo(), isTrue);
      expect(export.svg(engine.project, sheetId: page.id), svg);
    },
  );

  test(
    'one overflowing line omits the whole field but preserves its neighbours',
    () {
      final p = _project([
        CaptionEntry('@designation', prefix: 'Keep '),
        CaptionEntry('text', wrap: 0),
        CaptionEntry('@description', prefix: 'Also '),
      ], value: 'Short\n${'X' * 4090}');
      final layout = _layout(p, 0);
      final lines = layout.printableLines('dev_coil').map((l) => l.text).join();
      expect(lines, contains('Keep '));
      expect(lines, contains('Also '));
      expect(lines, isNot(contains('Short')));
      expect(layout.captionWarnings.single.parameters['field'], 2);
    },
  );

  testWidgets(
    'the import preview warns about the omitted field before confirmation',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1120, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final app = EditorController(
        initialProject: _edgeProject(),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: InventoryPanel(app: app))),
      );
      await _tap(tester, l10n.customProperties);
      await _tap(tester, l10n.propertyImport);
      await tester.enterText(
        find.byType(TextField).last,
        jsonEncode([
          {
            'scope': 'component',
            'objectId': 'component_relay',
            'propertyId': 'text',
            'value': _longCaption,
          },
        ]),
      );
      await _tap(tester, l10n.captionPreview);
      final warning = Msg.captionOutsidePaper(
        'dev_coil',
        fullPageDesignation(app.sheet),
        1,
      );
      expect(find.text(warning.render()), findsOneWidget);
      expect(app.project.revision, 0);
      await _tap(tester, l10n.cancel);
      await _tap(tester, l10n.close);
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  test(
    'hidden fields keep references, only dependent layouts are recalculated',
    () {
      final p = _project([CaptionEntry('text')]);
      final engine = ProjectEngine(p);
      void edit(PropertyEdit change) {
        final before = engine.project;
        engine.execute(
          [change],
          expectedRevision: before.revision,
          validateCandidate:
              (next) => checkSchematicPlacement(before, next, [change]),
        );
      }

      edit(
        SetCaptionOverride('sheet_contact', 'dev_reference', CaptionLayout([])),
      );
      final old = engine.project;
      final visible = _layout(old, 0), hidden = _layout(old, 1);
      expect(hidden.captionLines['dev_reference'], isEmpty);
      expect(hidden.references['dev_reference'], isNotEmpty);
      edit(
        const WriteProperty(
          'text',
          PropertyTarget(PropertyScope.component, 'component_relay'),
          'updated',
        ),
      );
      final next = engine.project;
      expect(_layout(next, 0), isNot(same(visible)));
      expect(_layout(next, 0).captionLines['dev_coil']!.first.text, 'updated');
      expect(_layout(next, 1), same(hidden));
      edit(const SetCaptionOverride('sheet_contact', 'dev_reference', null));
      expect(
        _layout(engine.project, 1).captionLines['dev_reference']!.first.text,
        'updated',
      );
    },
  );

  test(
    'an encoded auxiliary selection keeps its value source and screen overlay',
    () {
      final original = _project([CaptionEntry('text', layerId: 'guide')]);
      final page = original.pages[1].copyWith(
        drawingLayers: original.pages.first.drawingLayers,
      );
      final source = original.copyWith(
        pages: [original.pages.first, page, ...original.pages.skip(2)],
        articles: [
          original.articles.first.copyWith(
            properties: PropertyBag({'text': 'catalogue'}),
          ),
          ...original.articles.skip(1),
        ],
      );
      final fragment = SchematicFragment.capture(
        project: source,
        sheet: page,
        selectedIds: {'dev_reference'},
        sessionId: 'a',
        instanceId: 'i',
        generation: 1,
      );
      final fresh = EcadProject(
        id: 'p',
        name: 'Blank',
        pages: [Sheet(id: 's', name: 'New', number: '1')],
      );
      final encoded = fragment.encode();
      final pasted = SchematicFragment.decode(encoded).prepare(
        project: fresh,
        target: fresh.pages.single,
        sessionId: 'b',
        instanceId: 'i',
        generation: 1,
      );
      final engine = ProjectEngine(fresh);
      engine.execute([
        ...pasted.dependencies,
        ...insertSchematicObjects(
          pasted.preview.pages.single,
          Vec2.zero,
          copy: true,
        ),
      ]);
      final result = engine.project;
      final layout = _layout(result, 0);
      final id = result.pages.single.devices.single.id;
      expect(layout.captionLines[id]!.single.text, 'catalogue');
      expect(layout.printableLines(id), isEmpty);
      expect(buildBom(result).articles, isEmpty);
      expect(
        () => SchematicFragment.decode(
          encoded.replaceFirst('catalogue', r'left\u000bright'),
        ),
        throwsA(isA<EcadException>()),
      );
      engine.undo();
      expect(engine.project.sameContent(fresh), isTrue);
    },
  );

  test('restoring an old sheet template cannot undo a revocation', () {
    final demo = DemoProject.create();
    final spec = PropertySpec(
      id: 'text',
      name: 'Text',
      key: 'extra',
      scope: PropertyScope.component,
      type: CustomType.text,
      defaultValue: 'base',
      access: PropertyAccess.propose,
    );
    final p = demo.copyWith(propertyBook: PropertyBook(specs: [spec]));
    final app = EditorController(initialProject: p, autosaveEnabled: false);
    addTearDown(app.dispose);
    expect(app.saveSheetTemplate(p.pages.first.id, 'Saved'), isTrue);
    final snapshot = app.project.sheetTemplates.single;
    expect(
      app.executeEdit([
        SetPropertyBook(PropertyTransfer.privateSnapshot(p.propertyBook)),
      ], () => 'Saved'),
      isTrue,
    );
    expect(
      app.executeEdit([
        const SetPropertyBook(PropertyBook.empty()),
      ], () => 'Deleted'),
      isTrue,
    );
    expect(app.insertSheetTemplate(snapshot), isTrue, reason: app.status);
    expect(
      app.project.propertyBook.specs['text']!.access,
      PropertyAccess.private,
    );
    expect(
      PropertyTable(
        ProjectResolver(app.project),
      ).shared(app.sheet.devices.single.componentId),
      isEmpty,
    );
  });

  test(
    'a foreign clipboard keeps fields without replacing another project default',
    () {
      final origin = _project([CaptionEntry('text', prefix: 'source')]);
      final target = _project([CaptionEntry('text', prefix: 'target')]);
      final fragment = SchematicFragment.capture(
        project: origin,
        sheet: origin.pages.first,
        selectedIds: {'dev_coil'},
        sessionId: 'original',
        instanceId: 'instance',
        generation: 1,
      );
      final copy = fragment.prepare(
        project: target,
        target: target.pages.first,
        sessionId: 'other',
        instanceId: 'instance',
        generation: 1,
      );
      expect(copy.preview.propertyBook.specs.keys, ['text']);
      expect(
        copy
            .preview
            .pages
            .single
            .devices
            .single
            .captionOverride!
            .entries
            .single
            .prefix,
        'source',
      );
      expect(copy.dependencies.whereType<SetPropertyBook>(), isEmpty);
      expect(
        target.propertyBook.schemes.values.single.layout.entries.single.prefix,
        'target',
      );
    },
  );

  test(
    'a shared field refreshes both linked captions and retains 500 other sheet layouts',
    () {
      final demo = _project([CaptionEntry('text')]);
      final parts = [
        for (var i = 0; i < 500; i++)
          createBuiltinComponent(
            componentId: 'part_$i',
            deviceId: 'ref_$i',
            kind: DeviceKind.coil,
            designation: '-A$i',
            position: const Vec2(200, 280),
          ),
      ];
      final p = demo.copyWith(
        pages: [
          ...demo.pages,
          for (final (i, part) in parts.indexed)
            Sheet(
              id: 'extra_$i',
              number: 'S$i',
              name: 'Sheet',
              devices: [part.device],
            ),
        ],
        components: [...demo.components, ...parts.map((p) => p.component)],
      );
      final engine = ProjectEngine(p);
      final resolver = ProjectResolver(p);
      final layouts = [
        for (final sheet in p.pages) SchematicLayout(resolver, sheet),
      ];
      const commands = [
        WriteProperty(
          'text',
          PropertyTarget(PropertyScope.component, 'component_relay'),
          'updated',
        ),
      ];
      engine.execute(
        commands,
        expectedRevision: p.revision,
        validateCandidate: (next) => checkSchematicPlacement(p, next, commands),
      );
      final next = ProjectResolver(engine.project);
      for (final (i, page) in engine.project.pages.indexed.skip(
        demo.pages.length,
      )) {
        expect(SchematicLayout(next, page), same(layouts[i]));
      }
      expect(
        _layout(engine.project, 0).captionLines['dev_coil']!.single.text,
        'updated',
      );
      expect(
        _layout(engine.project, 1).captionLines['dev_reference']!.single.text,
        'updated',
      );
    },
  );

  testWidgets(
    'a previous label offset is offered once and saved on the local field',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1120, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final demo = DemoProject.create();
      const previous = Vec2(-70, -50);
      final first = demo.pages.first;
      final page = first.copyWith(
        devices: [
          first.devices.single.copyWith(
            labels: DeviceLabels(caption: previous),
          ),
        ],
      );
      final app = EditorController(
        initialProject: demo.copyWith(pages: [page, ...demo.pages.skip(1)]),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: InventoryPanel(app: app))),
      );
      await _tap(tester, l10n.customProperties);
      await _tap(tester, l10n.captionSchemes);
      await tester.tap(find.textContaining('dev_coil').last);
      await tester.pumpAndSettle();
      await _tap(tester, l10n.captionAdoptPosition);
      expect(find.text(l10n.captionAdoptPosition), findsNothing);
      await _tap(tester, l10n.captionPreview);
      await _tap(tester, l10n.applyChanges);
      final fields =
          app.project.pages.first.devices.single.captionOverride!.entries;
      expect(fields.first.anchor, previous);
      expect(fields.skip(1).map((e) => e.anchor), everyElement(isNull));
      await _tap(tester, l10n.close);
      await tester.pump(const Duration(milliseconds: 500));
      app.undo();
      expect(app.project.pages.first.devices.single.captionOverride, isNull);
      expect(app.project.pages.first.devices.single.labels.caption, previous);
    },
  );

  testWidgets(
    'the editor previews both generic blocks and assigns one scheme',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1120, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final app = EditorController(
        initialProject: wiringScene(),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: InventoryPanel(app: app))),
      );
      await _tap(tester, l10n.customProperties);
      await _tap(tester, l10n.captionSchemes);
      await _tap(tester, l10n.captionNew);
      expect(find.text(l10n.genericBlock), findsWidgets);
      await _input(tester, l10n.name, 'Field');
      await _tap(tester, l10n.captionPreview);
      final preview =
          find.widgetWithText(AlertDialog, l10n.captionAffected).last;
      expect(
        find.descendant(of: preview, matching: find.byType(ListTile)),
        findsNWidgets(2),
      );
      await _tap(tester, l10n.applyChanges);
      final book = app.project.propertyBook;
      expect(book.schemes.keys.single, CaptionKind.portBlock);
      for (final d in app.sheet.devices) {
        expect(d.captionOverride, isNull);
        expect(book.layoutFor(d), same(book.schemes.values.single.layout));
      }
      await _tap(tester, l10n.close);
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  testWidgets(
    'a linked caption is only changed after reviewing its printed text',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1120, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final block = placedTextBlock().project;
      final page = block.pages.single;
      final d = page.devices.single;
      final original = block.copyWith(
        propertyBook:
            _project([
              CaptionEntry('text', prefix: 'Tag '),
            ], value: 'ABC').propertyBook,
        pages: [
          page.copyWith(
            devices: [
              d.copyWith(
                captionOverride: CaptionLayout([
                  CaptionEntry('text', prefix: 'Tag '),
                ]),
              ),
            ],
          ),
        ],
      );
      final app = EditorController(
        initialProject: original,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: InventoryPanel(app: app))),
      );
      await _tap(tester, l10n.customProperties);
      await _tap(tester, l10n.propertyValues);
      for (final confirm in [false, true]) {
        await tester.tap(find.textContaining(d.componentId).last);
        await tester.pumpAndSettle();
        await _input(tester, l10n.propertyValue, 'XYZ');
        await _tap(tester, l10n.save);
        expect(find.text(l10n.blockReview), findsOneWidget);
        expect(find.textContaining('“Tag ABC” → “Tag XYZ”'), findsOneWidget);
        expect(app.project.revision, original.revision);
        await _tap(tester, confirm ? l10n.applyChanges : l10n.cancel);
      }
      expect(app.project.revision, original.revision + 1);
      expect(app.project.components.single.properties.values['text'], 'XYZ');
      await _tap(tester, l10n.close);
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  for (final language in ['cs', 'en']) {
    testWidgets('definitions, pinned values and scheme preview in $language', (
      tester,
    ) async {
      final old = Languages.current;
      Languages.current = language;
      addTearDown(() => Languages.current = old);
      await tester.binding.setSurfaceSize(const Size(1120, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final app = EditorController(
        initialProject: DemoProject.create(language: language),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: InventoryPanel(app: app))),
      );
      await _tap(tester, l10n.customProperties);
      await _tap(tester, l10n.propertyNew);
      await _input(tester, l10n.propertyTechnicalKey, 'user.label');
      await _input(tester, l10n.propertyDisplayName, 'Serial');
      await _tap(tester, l10n.save);
      final property = app.project.propertyBook.specs.values.single;
      expect(property.access, PropertyAccess.private);
      await _tap(tester, l10n.propertyValues);
      await tester.tap(find.textContaining('component_relay').last);
      await tester.pumpAndSettle();
      await _input(tester, l10n.propertyValue, 'draft');
      await _tap(tester, l10n.save);
      expect(
        app.project.components.first.properties.values[property.id],
        'draft',
      );
      await tester.tap(find.byTooltip(l10n.propertyReset));
      await tester.pumpAndSettle();
      expect(app.project.components.first.properties.values, isEmpty);
      await _tap(tester, l10n.propertyDefinitions);
      await _tap(tester, l10n.propertyImport);
      await tester.enterText(
        find.byType(TextField).last,
        jsonEncode([
          {
            'scope': 'component',
            'objectId': 'component_relay',
            'propertyId': property.id,
            'value': 'bulk',
          },
        ]),
      );
      await _tap(tester, l10n.captionPreview);
      expect(app.project.components.first.properties.values, isEmpty);
      expect(find.textContaining('→ bulk'), findsOneWidget);
      await _tap(tester, l10n.applyChanges);
      expect(
        app.project.components.first.properties.values[property.id],
        'bulk',
      );
      await _tap(tester, l10n.captionSchemes);
      await _tap(tester, l10n.captionNew);
      await _input(tester, l10n.name, 'Coils');
      await _tap(tester, l10n.captionPreview);
      expect(app.project.propertyBook.schemes, isEmpty);
      expect(find.text(l10n.captionAffected), findsOneWidget);
      Finder preview(String id) => find.descendant(
        of: find.widgetWithText(AlertDialog, l10n.captionAffected).last,
        matching: find.textContaining(id),
      );
      expect(preview('dev_reference'), findsOneWidget);
      expect(preview('dev_coil'), findsOneWidget);
      expect(preview('dev_contact'), findsNothing);
      await _tap(tester, l10n.applyChanges);
      expect(app.project.propertyBook.schemes[DeviceKind.coil]!.name, 'Coils');
      await _tap(tester, l10n.close);
      await tester.pump(const Duration(milliseconds: 500));
      app.undo();
      expect(app.project.propertyBook.schemes, isEmpty);
    });
  }
}

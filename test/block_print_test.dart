// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/block_review.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:xml/xml.dart';

import 'block_print_fixture.dart';
import 'linked_block_fixture.dart';

ProjectEngine _setup() {
  final base = textBlockProject();
  final d = base.blockDefinitions.single;
  final terminal = d.source.data.components.single.electrical!.terminals.first;
  final bound = d.revise(
    parameters: [
      ...d.parameters,
      const BlockParameter('PART', BlockValue.article, target: 'coil'),
      BlockParameter(
        'SIGNAL',
        BlockValue.terminalSignal,
        target: d.key(terminal.id),
        initial: 'BeforeSignal',
      ),
    ],
  );
  final engine = ProjectEngine(
    base.copyWith(
      blockDefinitions: [bound],
      articles: const [
        Article(
          id: 'partA',
          name: 'A',
          specification: 'Part before 24 VAC',
          unit: QuantityUnit.piece,
        ),
        Article(
          id: 'partB',
          name: 'B',
          specification: 'Part after 48 VDC',
          unit: QuantityUnit.piece,
        ),
      ],
    ),
  );
  applyWithSvgCheck(engine, [
    InsertBlock(
      's',
      bound.revisionId,
      const SymbolTransform(origin: Vec2(200, 200)),
      values: {'V': '12', 'PART': 'partA'},
    ),
  ]);
  return ProjectEngine(engine.project);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'each visible cabinet label needs approval and respects its sheet lock',
    () {
      final seed = _setup().project;
      final component = seed.components.single.copyWith(
        mountingSizeOverrideMm: const DimensionsMm(width: 40, height: 40),
      );
      final placement = MountingPlacement(
        id: 'body',
        componentId: component.id,
        centerMm: const Vec2(60, 60),
      );
      final project = seed.copyWith(
        components: [component],
        mountingLayouts: [
          MountingLayout(
            id: 'panel',
            name: 'Plate',
            widthMm: 280,
            heightMm: 240,
            placements: [placement],
          ),
        ],
        pages: [
          ...seed.pages,
          for (final (i, id) in ['front', 'detail', 'crop', 'drill'].indexed)
            Sheet(
              id: id,
              name: id,
              number: '${i + 2}',
              type: SheetType.cabinetLayout,
              locked: id == 'crop' || id == 'drill',
              showFrame: false,
              mountingView: MountingView(
                layoutId: 'panel',
                projection:
                    id == 'drill'
                        ? MountingProjection.drilling
                        : MountingProjection.front,
                originMm: id == 'crop' ? const Vec2(100, 0) : Vec2.zero,
                viewport: const RectUnits(
                  x: 40,
                  y: 40,
                  width: 900,
                  height: 660,
                ),
              ),
            ),
        ],
      );
      final edit = UpdateComponent(
        component.copyWith(
          reference: ComponentReference(localDesignation: 'K42'),
        ),
      );
      final engine = ProjectEngine(project);
      final effects = applyWithSvgCheck(engine, [
        edit,
      ]).where((e) => e.printedField?.mounting != null);
      expect(
        effects.map((e) => e.sheetId),
        unorderedEquals(['front', 'detail']),
      );
      for (final e in effects) {
        final id = e.sheetId!;
        expect(e.printedField!.mounting, (
          sheetId: id,
          placementId: placement.id,
        ));
        for (final (p, text) in [
          (project, e.previousRendered),
          (engine.project, e.rendered),
        ]) {
          final sheet = p.sheetById(id)!;
          final item =
              PrintedDocument(p).sheet(sheet).mounting.items[placement.id]!;
          expect(item.field!.id, e.printedField);
          expect(item.label, text);
          final svg = XmlDocument.parse(
            ProjectExportService().svg(p, sheetId: id),
          );
          final label = svg
              .findAllElements('g')
              .singleWhere(
                (g) => g.getAttribute('data-mounting-label') == placement.id,
              );
          expect(label.innerText, text);
        }
      }
      final custom = ProjectEngine(project);
      final schematic = project.pages.first;
      final rows = applyWithSvgCheck(custom, [
        SetCaptionOverride(
          schematic.id,
          schematic.devices.single.id,
          CaptionLayout([CaptionEntry('@description')]),
        ),
      ]);
      expect(rows, isNotEmpty);
      expect(rows.map((e) => e.sheetId), everyElement(schematic.id));
      final mounted = applyWithSvgCheck(custom, [edit]);
      expect(
        mounted.map((e) => e.sheetId),
        unorderedEquals(['front', 'detail']),
      );
      expect(mounted.map((e) => e.rendered), everyElement('-K42'));
      final detail = engine.project.sheetById('detail')!;
      final hidden =
          applyWithSvgCheck(engine, [
            UpdateSheet(
              detail.copyWith(
                mountingView: detail.mountingView!.copyWith(
                  originMm: const Vec2(100, 0),
                ),
              ),
            ),
          ]).single;
      expect(hidden.sheetId, detail.id);
      expect(hidden.previousRendered, '-K42');
      expect(hidden.rendered, isNull);
      final locked = ProjectEngine(
        project.copyWith(
          pages: [
            for (final page in project.pages)
              if (page.id == 'front') page.copyWith(locked: true) else page,
          ],
        ),
      );
      expect(
        () => locked.execute(
          [edit],
          expectedRevision: locked.project.revision,
          confirmBlockText: (effect) => effect.confirm(),
        ),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'locked_sheet'),
        ),
      );
    },
  );

  test(
    'custom rows, locks and block approval agree with the exported fields',
    () {
      final initial = _setup().project;
      final page = initial.pages.single;
      final d = page.devices.single;
      final e = ProjectEngine(
        initial.copyWith(
          pages: [
            page.copyWith(
              drawingLayers: const [
                DrawingLayer(id: 'guide', name: 'Guide', printable: false),
              ],
            ),
          ],
        ),
      );
      final target = PropertyTarget(PropertyScope.component, d.componentId);
      final book = PropertyBook(
        specs: [
          for (final key in ['rating', 'internal'])
            PropertySpec(
              id: key,
              key: key,
              name: key,
              scope: PropertyScope.component,
              type: CustomType.text,
              defaultValue: 'ABCD',
            ),
        ],
        schemes: [
          CaptionScheme(
            id: 'ratings',
            name: 'Ratings',
            kind: d.captionKind,
            layout: CaptionLayout([
              CaptionEntry('rating', wrap: 2),
              CaptionEntry('rating', prefix: 'R '),
              CaptionEntry('internal', layerId: 'guide'),
              CaptionEntry('internal', visible: false),
              CaptionEntry('internal', anchor: const Vec2(-5000, 0)),
            ]),
          ),
        ],
      );
      final installed = applyWithSvgCheck(e, [SetPropertyBook(book)]);
      expect(
        installed.where((v) => v.rendered != null).map((v) => v.rendered),
        unorderedEquals(['AB CD', 'R ABCD']),
      );
      expect(
        installed
            .where((v) => v.rendered == null)
            .map((v) => v.printedField?.kind),
        unorderedEquals([
          PrintedFieldKind.designation,
          PrintedFieldKind.subtitle,
          PrintedFieldKind.description,
        ]),
      );
      final changes = [WriteProperty('rating', target, 'EFGH')];
      final preview = previewPropertyEdit(e.project, changes);
      expect(preview.effects.map((v) => v.printedField?.captionNumber), [1, 2]);
      final effects = applyWithSvgCheck(e, changes);
      expect(effects.map((v) => v.rendered), ['EF GH', 'R EFGH']);
      expect(preview.result.sameContent(e.project), isTrue);
      checkPrintedFields(e, (approve) => e.undo(confirmBlockText: approve));
      checkPrintedFields(e, (approve) => e.redo(confirmBlockText: approve));
      final article = e.project.articleById('partA')!;
      expect(
        applyWithSvgCheck(e, [
          UpdateArticle(article.copyWith(specification: 'Hidden')),
        ]),
        isEmpty,
      );
      applyWithSvgCheck(e, [SetSheetLocked(page.id, true)]);
      expect(
        applyWithSvgCheck(e, [WriteProperty('internal', target, 'Hidden')]),
        isEmpty,
      );
      expect(
        () => previewPropertyEdit(e.project, [
          WriteProperty('rating', target, 'Visible'),
        ]),
        throwsA(
          isA<EcadException>().having((v) => v.code, 'code', 'locked_sheet'),
        ),
      );
    },
  );

  test(
    'the SVG subtitle and pin text follow separate fields and require approval',
    () {
      final e = _setup();
      final block = e.project.pages.single.blocks.single;
      final d = e.project.blockDefinitions.single;
      final signal = d.parameters.singleWhere((p) => p.key == 'SIGNAL');
      for (final (parameter, value, kind, key, old, updated) in [
        (
          'PART',
          'partB',
          PrintedFieldKind.subtitle,
          'coil',
          'Part before 24 VAC',
          'Part after 48 VDC',
        ),
        (
          'SIGNAL',
          'AfterSignal',
          PrintedFieldKind.pin,
          signal.target!,
          'A1 · BeforeSignal',
          'A1 · AfterSignal',
        ),
      ]) {
        final project = e.project;
        expect(
          () => ProjectReadTools(project).call('preview_actions', {
            'sheetId': 's',
            'baseRevision': project.revision,
            'actions': [
              {
                'op': 'update_block',
                'instanceId': block.id,
                'values': {parameter: value},
              },
            ],
          }),
          throwsA(
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              'block_editor_required',
            ),
          ),
        );
        final effect =
            applyWithSvgCheck(e, [
              UpdateBlock([block.id], values: {parameter: value}),
            ]).single;
        expect(
          BlockReview(project, e.project).onlyParameterValues(block, [effect]),
          isTrue,
        );
        expect(effect.key, key);
        expect(effect.printedField!.kind, kind);
        expect(effect.previousRendered, old);
        expect(effect.rendered, updated);
        checkPrintedFields(e, (approve) => e.undo(confirmBlockText: approve));
        checkPrintedFields(e, (approve) => e.redo(confirmBlockText: approve));
      }
      final part = e.project.articleById('partB')!;
      final changed = applyWithSvgCheck(e, [
        UpdateArticle(part.copyWith(specification: 'Revised subtitle')),
      ]);
      expect(changed.single.rendered, 'Revised subtitle');
    },
  );

  test(
    'a blank caption disappears and long words wrap in the printed field',
    () {
      final engine = _setup();
      final component = engine.project.components.single;
      for (final text in ['', '    ', 'A   name', 'Z' * 66]) {
        applyWithSvgCheck(engine, [
          UpdateComponent(component.copyWith(description: text)),
        ]);
      }
      final label = engine.project.pages.single.graphics.single;
      applyWithSvgCheck(engine, [
        UpdateGraphic('s', label.copyWith(opacity: 1e-8)),
      ]);
      final svg = XmlDocument.parse(ProjectExportService().svg(engine.project));
      final group = svg
          .findAllElements('g')
          .singleWhere((e) => e.getAttribute('data-graphic') == label.id);
      expect(double.parse(group.getAttribute('opacity')!), greaterThan(0));
    },
  );

  test(
    'the PLC address and its separately visible pin have independent identities',
    () {
      final base = emptyBlockProject();
      final seed = createBuiltinComponent(
        componentId: 'controller',
        deviceId: 'io',
        kind: DeviceKind.plcIn,
        designation: '-A1',
        position: const Vec2(200, 200),
      );
      final page = base.pages.single.copyWith(devices: [seed.device]);
      final definition = BlockDefinition.capture(
        base.copyWith(pages: [page], components: [seed.component]),
        page,
        {'io'},
        name: 'PLC',
        variant: 'A',
      );
      final engine = ProjectEngine(
        base.copyWith(blockDefinitions: [definition]),
      );
      applyWithSvgCheck(engine, [
        InsertBlock(
          page.id,
          definition.revisionId,
          SymbolTransform(origin: definition.source.anchor),
        ),
      ]);
      final c = engine.project.components.single;
      final electrical = c.electrical!;
      final effects = applyWithSvgCheck(engine, [
        UpdateComponent(
          c.copyWith(
            electrical: electrical.copyWith(
              terminals: [
                electrical.terminals.single.copyWith(designation: 'I1.1'),
              ],
            ),
          ),
        ),
      ]);
      expect(
        effects.map((e) => e.printedField?.kind),
        unorderedEquals([PrintedFieldKind.address, PrintedFieldKind.pin]),
      );
      final d = engine.project.pages.single.devices.single;
      final hidden = applyWithSvgCheck(engine, [
        UpdateDevice(
          page.id,
          d.editPinLabel('io', (p) => p.copyWith(hidden: true)),
        ),
      ]);
      expect(hidden.single.printedField?.kind, PrintedFieldKind.pin);
      expect(hidden.single.previousRendered, 'I1.1');
      expect(hidden.single.rendered, isNull);
    },
  );

  test('opacity hides and restores exactly the printed SVG label', () {
    final e = _setup();
    final project = e.project;
    final label = project.pages.single.graphics.single;
    for (final opacity in [0.0, 1.0]) {
      final effect =
          applyWithSvgCheck(e, [
            UpdateGraphic('s', label.copyWith(opacity: opacity)),
          ]).single;
      expect(effect.printedField!.kind, PrintedFieldKind.graphic);
      expect(effect.previousRendered, opacity == 0 ? label.text : null);
      expect(effect.rendered, opacity == 0 ? null : label.text);
      expect(
        ProjectExportService().svg(e.project).contains(label.text),
        opacity != 0,
      );
    }
    expect(e.project.sameContent(project), isTrue);
  });
}

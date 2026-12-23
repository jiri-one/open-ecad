// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/editor/layout_diagnostics.dart';
import 'package:open_ecad/widgets/export_dialog.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/report_layout.dart';
import 'package:open_ecad/services/schematic_annotations.dart';

EcadProject _schematic({
  bool nearEdge = false,
  bool reference = false,
  String description = '',
}) {
  final template = FrameTemplates.builtin.copyWith(
    marginsMm: const FrameMargins(right: 80),
  );
  final blank = Sheet(id: 'sheet', name: 'Sheet', number: '1');
  final content = frameContentUnits(
    blank,
    layoutFrameGeometry(blank.paperSizeMm, ResolvedFrame(template)),
  );
  final seed = createBuiltinComponent(
    componentId: 'component',
    deviceId: 'device',
    kind: DeviceKind.supply,
    designation: '-P1',
    position: const Vec2(200, 200),
  );
  final device = seed.device.copyWith(
    labels:
        nearEdge
            ? DeviceLabels(caption: const Vec2(120, 0))
            : const DeviceLabels.automatic(),
    position: Vec2(
      nearEdge
          ? content.x + content.width - geometryFor(seed.device).width / 2 - 2
          : 200,
      200,
    ),
  );
  return EcadProject(
    id: 'annotations',
    name: 'Synthetic',
    frameTemplates: [template],
    components: [seed.component.copyWith(description: description)],
    pages: [
      blank.copyWith(devices: [device]),
      if (reference)
        Sheet(
          id: 'second',
          name: 'Second',
          number: '2',
          devices: [
            seed.device.copyWith(id: 'peer', mode: OccurrenceMode.reference),
          ],
        ),
    ],
  );
}

EcadProject _reportProject() {
  final project = _schematic();
  return project.copyWith(
    pages: [
      ...project.pages,
      Sheet(
        id: 'bom',
        name: 'Components',
        number: 'B1',
        type: SheetType.billOfMaterials,
        report: const BomTableSpec(kind: BomReportKind.components),
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  for (final language in ['cs', 'en']) {
    testWidgets(
      'export warning identifies the sheet and component ($language)',
      (tester) async {
        final previous = Languages.current;
        addTearDown(() => Languages.current = previous);
        Languages.current = language;
        final project = _schematic(nearEdge: true, reference: true);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ExportDialog(
                project: project,
                current: project.pages.first,
                pdf: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final warning = find.byType(LayoutDiagnostics);
        await tester.ensureVisible(warning);
        await tester.tap(warning);
        await tester.pumpAndSettle();
        expect(find.text(l10n.layoutWarnings), findsOneWidget);
        expect(
          find.textContaining(
            language == 'cs' ? 'List 1: -P1' : 'Sheet 1: -P1',
          ),
          findsOneWidget,
        );
      },
    );
  }

  test('outside warnings name up to five objects separately on each sheet', () {
    final parts = [
      for (var i = 0; i < 14; i++)
        createBuiltinComponent(
          componentId: 'part$i',
          deviceId: 'symbol$i',
          kind: DeviceKind.breaker,
          designation: '-Q${i + 1}',
          position: Vec2(10.0 + i % 7, 80 + (i % 7) * 90.0),
        ),
    ];
    final project = EcadProject(
      id: 'outside',
      name: 'Outside',
      components: [for (final part in parts) part.component],
      pages: [
        for (var n = 0; n < 2; n++)
          Sheet(
            id: 's$n',
            name: 'Sheet $n',
            number: '0${n + 1}',
            devices: [
              for (final part in parts.skip(n * 7).take(7)) part.device,
            ],
          ),
      ],
    );
    for (final (n, page) in layoutDocument(project).pages.indexed) {
      final names = [
        for (var i = 1; i <= 7; i++)
          l10n.sheet(page.number, l10n.outsideUsableFrame('-Q${n * 7 + i}')),
      ];
      expect(page.layoutMessages.where(names.contains), names.take(5));
      expect(
        page.layoutMessages,
        contains(l10n.sheet(page.number, l10n.andMore(2))),
      );
    }
  });

  test(
    'diagnostics include manually anchored cross references beyond the frame',
    () {
      final project = _schematic(nearEdge: true, reference: true);
      final sheet = project.pages.first;
      final page = layoutDocument(project).firstPageFor(sheet.id);
      final reference =
          layoutDeviceCrossReferences(
            ProjectResolver(project),
            sheet.devices.single,
          ).single;
      expect(
        SheetTransform(
          sheet,
        ).toPaperMm(Vec2(reference.bounds.left, reference.bounds.top)).x,
        greaterThan(page.frame.source.geometry.borderRectMm!.right),
      );
      expect(page.diagnostics, isNotEmpty);
      expect(
        layoutDocument(
          _schematic(reference: true),
        ).pages.every((p) => p.diagnostics.isEmpty),
        isTrue,
      );
    },
  );

  test('only the painted lines of a wrapped caption can exceed the frame', () {
    final wrapped = _schematic(
      description: List.filled(50, 'description').join(' '),
    );
    final sheet = wrapped.pages.single;
    final device = sheet.devices.single;
    final layout = SchematicLayout(ProjectResolver(wrapped), sheet);
    final bounds = layout.captions[device.id]!;
    final content = schematicContent(wrapped, sheet);
    expect(layout.captionLines[device.id]!.length, greaterThan(3));
    expect(bounds.right, lessThan(content.right));
    expect(layoutDocument(wrapped).pages.single.diagnostics, isEmpty);

    final label = layout
        .editableLabels(device.id)
        .singleWhere((item) => item.part == LabelPart.caption);
    final engine = ProjectEngine(wrapped)..execute([
      label.move(
        sheet,
        bounds.center.translate(content.right - bounds.right + 5, 0),
      ),
    ]);
    final project = engine.project;
    final moved = SchematicLayout(
      ProjectResolver(project),
      project.pages.single,
    );
    final lines = moved.captionLines[device.id]!;
    expect(lines.first.bounds.right, lessThan(content.right));
    expect(
      lines.skip(2).any((line) => line.bounds.right > content.right),
      isTrue,
    );
    final page = layoutDocument(project).pages.single;
    final previous = Languages.current;
    addTearDown(() => Languages.current = previous);
    for (final language in ['cs', 'en', 'cs']) {
      Languages.current = language;
      expect(page.diagnostics, [
        l10n.sheet(page.number, l10n.outsideUsableFrame('-P1')),
      ]);
      expect(layoutDocument(project).pages.single, same(page));
    }
    expect(layoutDocument(_schematic()).pages.single.diagnostics, isEmpty);
  });

  test(
    'continuation labels and rotated glyphs are included in diagnostics',
    () {
      for (final direction in PortSide.values) {
        final blank = Sheet(id: 's', name: 'Sheet', number: '1');
        final area = frameContentUnits(
          blank,
          layoutFrameGeometry(
            blank.paperSizeMm,
            ResolvedFrame(FrameTemplates.builtin),
          ),
        );
        EcadProject at(double x, {bool manual = false}) {
          final marker = ContinuationMarker(
            id: 'marker',
            linkId: 'link',
            position: Vec2(x, 200),
            direction: direction,
            glyph: ContinuationGlyph.earth,
          );
          return EcadProject(
            id: 'markers',
            name: 'Markers',
            continuationLinks: const [
              ContinuationLink(id: 'link', label: 'Continuation'),
            ],
            pages: [
              blank.copyWith(
                continuations: [
                  if (manual)
                    marker.copyWith(
                      nameAnchor: marker.labelTransform.toLocal(
                        Vec2(x + 75, 180),
                      ),
                    )
                  else
                    marker,
                ],
              ),
            ],
          );
        }

        final edge = area.x + area.width;
        expect(layoutDocument(at(edge - 35)).pages.single.diagnostics, isEmpty);
        expect(
          layoutDocument(at(edge - 35, manual: true)).pages.single.diagnostics,
          contains(l10n.sheet('1', l10n.outsideUsableFrame('Continuation'))),
        );
        expect(
          layoutDocument(at(edge + 1)).pages.single.diagnostics,
          isNotEmpty,
        );
        expect(
          layoutDocument(at(200, manual: true)).pages.single.diagnostics,
          isEmpty,
        );
      }
    },
  );

  test(
    'frame preview repaginates cached report data when content height changes',
    () {
      final source = _reportProject().copyWith(
        components: [
          ..._reportProject().components,
          for (var i = 0; i < 100; i++)
            Component(
              id: 'material-$i',
              kind: ComponentKind.material,
              description: 'Material $i',
            ),
        ],
        pages: [
          Sheet(
            id: 'bom',
            name: 'Components',
            number: 'B1',
            type: SheetType.billOfMaterials,
            report: const BomTableSpec(kind: BomReportKind.components),
          ),
        ],
      );
      final original = layoutDocument(source);
      final template = source.frameTemplates.single;
      final candidate = source.copyWith(
        frameTemplates: [
          template.copyWith(
            titleBlock: template.titleBlock.copyWith(heightMm: 140),
          ),
        ],
      );
      final preview = previewDocumentFrames(candidate, source: source);
      expect(preview.pages.length, greaterThan(original.pages.length));
      expect(preview.reports['bom']!.data, same(original.reports['bom']!.data));
      expect(preview.pages.length, layoutDocument(candidate).pages.length);
    },
  );

  test('fresh and demo mounting sheets keep captions inside frame content', () {
    final app = EditorController(startEmpty: true);
    addTearDown(app.dispose);
    app.addSheet(type: SheetType.cabinetLayout, name: 'Mounting');
    expect(app.configureMounting(width: 600, height: 800, scale: 10), isTrue);
    final view = app.sheet.mountingView!;
    expect(view.scaleDenominator, 10);
    expect(
      layoutDocument(app.project).firstPageFor(app.sheet.id).diagnostics,
      isEmpty,
    );
    expect(
      layoutDocument(
        DemoProject.create(),
      ).firstPageFor('sheet_mounting').diagnostics,
      isEmpty,
    );
  });

  test('report pagination reuses pages after device moves and field drags', () {
    final project = _reportProject();
    final original = layoutReport(project, project.pages.last);
    final moved = project.copyWith(
      revision: 1,
      pages: [
        project.pages.first.copyWith(
          devices: [
            project.pages.first.devices.single.copyWith(
              position: const Vec2(250, 220),
            ),
          ],
        ),
        project.pages.last,
      ],
    );
    final movedReport = layoutReport(moved, moved.pages.last);
    expect(movedReport.pages.first, same(original.pages.first));
    expect(movedReport.data.sourceRevision, 1);
    final template = project.frameTemplates.single;
    final fields = template.titleBlock.fields;
    final dragged = moved.copyWith(
      frameTemplates: [
        template.copyWith(
          titleBlock: template.titleBlock.copyWith(
            fields: [
              fields.first.copyWith(
                rectMm: RectMm(
                  x: fields.first.rectMm.x + 1,
                  y: fields.first.rectMm.y,
                  width: fields.first.rectMm.width - 1,
                  height: fields.first.rectMm.height,
                ),
              ),
              ...fields.skip(1),
            ],
          ),
        ),
      ],
    );
    expect(
      layoutReport(dragged, dragged.pages.last).pages.first,
      same(original.pages.first),
    );
    final extraSheet = dragged.copyWith(
      pages: [...dragged.pages, Sheet(id: 'extra', name: 'Extra', number: '3')],
    );
    expect(
      layoutDocument(extraSheet).pages.length,
      layoutDocument(project).pages.length + 1,
    );
  });

  test('report cache invalidates all table and page inputs', () {
    final project = _reportProject();
    final sheet = project.pages.last;
    final original = layoutReport(project, sheet);
    final variants = [
      project.copyWith(
        components: [
          project.components.single.copyWith(
            description: 'Changed description',
          ),
        ],
      ),
      project.copyWith(
        components: [
          project.components.single,
          Component(
            id: 'material',
            kind: ComponentKind.material,
            quantity: const Quantity.pieces(3),
          ),
        ],
      ),
      project.copyWith(
        pages: [project.pages.first, sheet.copyWith(name: 'New heading')],
      ),
      project.copyWith(
        pages: [project.pages.first, sheet.copyWith(number: 'B2')],
      ),
      project.copyWith(
        pages: [
          project.pages.first,
          sheet.copyWith(
            report: const BomTableSpec(
              kind: BomReportKind.components,
              note: 'A note',
            ),
          ),
        ],
      ),
      project.copyWith(
        pages: [
          project.pages.first,
          sheet.copyWith(
            frame: const FrameChoice.template(
              FrameTemplates.builtinId,
              titleBlock: false,
            ),
          ),
        ],
      ),
      project.copyWith(
        pages: [
          project.pages.first,
          sheet.copyWith(paperSizeMm: SizeMm.a4Landscape),
        ],
      ),
    ];
    for (final candidate in variants) {
      final result = layoutReport(candidate, candidate.pages.last);
      expect(result.pages.first, isNot(same(original.pages.first)));
    }
    final changed = layoutReport(variants.first, variants.first.pages.last);
    expect(
      changed.data.rows.single.cells.first,
      contains('Changed description'),
    );
  });

  test('preview caching never bypasses full export validation', () {
    final valid = _reportProject();
    layoutDocument(valid);
    final invalid = valid.copyWith(
      pages: [valid.pages.first, valid.pages.first],
    );
    previewDocumentFrames(invalid, source: valid);
    expect(() => layoutDocument(invalid), throwsA(isA<EcadException>()));
  });
}

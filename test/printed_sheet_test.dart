// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';

import '../packages/ecad_core/test/cabinet_fixture.dart';
import '../packages/ecad_core/test/mechanics_fixture.dart';
import '../packages/ecad_core/test/contact_image_fixture.dart';
import '../packages/ecad_core/test/print_edits.dart';
import '../packages/ecad_core/test/support.dart' show terminalProject;
import 'pdf_drawing.dart';

Matcher failsWith(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

EcadProject _lock(EcadProject project) => project.copyWith(
  pages: [for (final sheet in project.pages) sheet.copyWith(locked: true)],
);

Iterable<EcadCommand> _variants(EcadProject p, Random random) sync* {
  final component = p.components.first;
  final model = component.electrical!;
  final page = p.pages[1];
  final device = page.devices[random.nextInt(page.devices.length)];
  final value = 'Value ${random.nextInt(100000)}';
  yield SetProjectDocumentFields({'note': 'Field value'});
  yield SetSheetDocumentFields(page.id, {'note': 'Field value'});
  yield SetSheetDocumentFields(page.id, {'note': value});
  if (p.pages.last.report case final spec?) {
    yield UpdateSheet(
      p.pages.last.copyWith(report: spec.copyWith(note: 'Report note')),
    );
  }
  yield SetProjectDocumentFields({...p.documentFields, 'unused': value});
  yield SetProjectDocumentFields({'note': value});
  yield RenameProject(value);
  yield SetDocumentLanguage(p.documentLanguage == 'en' ? 'cs' : 'en');
  yield SetReferenceSettings(
    ReferenceSettings(
      order: ReferenceOrder.values[random.nextInt(3)],
      includeDrafts: random.nextBool(),
      firstOnly: random.nextBool(),
      automaticContactImages: random.nextBool(),
      showReferences: random.nextBool(),
    ),
  );
  yield UpdateFrameTemplate(
    p.frameTemplates.single.copyWith(
      strokeWidthMm: .2 + random.nextDouble() / 4,
    ),
  );
  yield UpdateComponent(component.copyWith(description: 'Relay assembly'));
  yield UpdateComponent(component.copyWith(description: value));
  yield UpdateComponent(component.copyWith(note: value));
  yield UpdateComponent(
    component.copyWith(designation: '-K${random.nextInt(800) + 2}'),
  );
  final pin = model.terminals[random.nextInt(model.terminals.length)];
  yield UpdateComponent(
    component.copyWith(
      electrical: model.copyWith(
        terminals: [
          for (final t in model.terminals)
            if (t == pin) t.copyWith(designation: value, signal: value) else t,
        ],
      ),
    ),
  );
  yield RenameSheet(page.id, value);
  yield SetSheetFrame(page.id, const FrameChoice.none());
  yield UpdateSheet(page.copyWith(documentCode: 'S', number: '101'));
  yield UpdateDevice(
    page.id,
    device.copyWith(
      position: Vec2(
        100 + random.nextDouble() * 700,
        120 + random.nextDouble() * 240,
      ),
      mirrored: random.nextBool(),
      rotation: 90.0 * random.nextInt(4),
    ),
  );
  if (p.articles.isNotEmpty) {
    yield UpdateArticle(
      p.articles.first.copyWith(name: value, specification: value),
    );
    yield UpdateArticle(p.articles.first.copyWith(note: value));
    yield UpdateContinuationLink(
      p.continuationLinks.first.copyWith(label: value),
    );
    final layout = p.mountingLayouts.single;
    yield UpdateMountingLayout(
      layout.copyWith(
        placements: [
          layout.placements.single.copyWith(
            centerMm: Vec2(40 + random.nextDouble() * 30, 80),
          ),
        ],
      ),
    );
    yield UpdateComponent(
      component.copyWith(mountingSizeOverrideMm: const DimensionsMm(width: 50)),
    );
    yield UpdateSheet(
      p.pages.last.copyWith(
        report: BomTableSpec(kind: BomReportKind.components, note: value),
      ),
    );
  }
}

EcadProject _wrapped(EcadProject project) {
  final frame = project.frameTemplates.single;
  return project.copyWith(
    pages: [
      for (final page in project.pages)
        page.copyWith(
          report: page.report?.copyWith(note: 'Report  note'),
          devices: [
            for (final d in page.devices)
              if (d.symbol case BuiltinSymbolSpec(:final bindings))
                d.copyWith(manualPorts: ManualPorts(bindings.keys))
              else
                d,
          ],
        ),
    ],
    components: [
      project.components.first.copyWith(description: 'Relay  assembly'),
      ...project.components.skip(1),
    ],
    documentFields: const {'note': 'Field  value'},
    frameTemplates: [
      frame.copyWith(
        titleBlock: frame.titleBlock.copyWith(
          fields: [
            for (final f in frame.titleBlock.fields)
              if (f.id == 'revision')
                f.copyWith(
                  text: '{{document.note}}',
                  overflow: FrameTextOverflow.wrap,
                )
              else
                f,
          ],
        ),
      ),
    ],
  );
}

final _export = ProjectExportService();

String _svg(EcadProject project, String id) {
  final svg = _export.svg(project, sheetId: id);
  return svg.substring(svg.indexOf('<svg data-sheet='));
}

Future<Map<String, List<Object?>>> _pdf(EcadProject project) async {
  final parsed = PdfDrawing(await _export.pdf(project));
  final pages = layoutDocument(project).pages;
  expect(parsed.pages, hasLength(pages.length));
  final result = <String, List<Object?>>{};
  for (final (i, page) in pages.indexed) {
    (result[page.sheet.id] ??= []).add(parsed.page(i));
  }
  return result;
}

EcadProject _replace(EcadProject project, Sheet page) => project.copyWith(
  pages: [
    for (final s in project.pages)
      if (page.id == s.id) page else s,
  ],
);

bool _same(EcadProject a, EcadProject b, String id) => PrintedDocument(
  a,
).sheet(a.sheetById(id)!).sameAs(PrintedDocument(b).sheet(b.sheetById(id)!));

Future<void> _compare(
  EcadProject a,
  EcadProject b,
  String id, {
  bool changed = true,
}) async {
  expect(_same(a, b, id), !changed, reason: 'print $id');
  expect(_svg(a, id) == _svg(b, id), !changed, reason: 'SVG $id');
  final before = (await _pdf(a))[id]!;
  final actual = (await _pdf(b))[id]!;
  expect(
    actual,
    changed ? isNot(equals(before)) : equals(before),
    reason: 'PDF $id',
  );
}

void _checkEngine(
  EcadProject original,
  EcadProject project,
  List<EcadCommand> commands,
  List<String> affected,
  String reason,
) {
  final engine = ProjectEngine(original);
  void edit() => engine.execute([
    for (final command in commands)
      if (command is UpdateSheet)
        UpdateSheet(command.sheet.copyWith(locked: true))
      else if (command is InsertJunction)
        JunctionPlacement(
          original,
          command.sheetId,
          command.corner,
        ).choices().single
      else
        command,
  ]);
  if (affected.isEmpty) {
    edit();
    expect(engine.project.sameContent(project), isTrue, reason: reason);
  } else {
    expect(
      edit,
      throwsA(
        isA<EcadException>()
            .having((e) => e.code, 'code', 'locked_sheet')
            .having(
              (e) => (e.parameters['sheets'] as String).split(', '),
              'sheets',
              unorderedEquals(affected),
            ),
      ),
      reason: reason,
    );
    expect(engine.project, same(original));
    expect(engine.canUndo, isFalse);
  }
}

Future<void> _checkMountingEdit(
  EcadProject p,
  EcadCommand edit,
  bool visible,
) async {
  final page = p.pages.single;
  final unlocked = ProjectEngine(_replace(p, page.copyWith(locked: false)))
    ..execute([edit]);
  final after = _replace(unlocked.project, page);
  await _compare(p, after, page.id, changed: visible);
  _checkEngine(
    p,
    after,
    [edit],
    visible ? [fullPageDesignation(page)] : [],
    edit.toString(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  test(
    'a change in clearance protects only the pages that actually move',
    () async {
      const bottom = ContactImageSettings(place: ContactImagePlace.bottom);
      final seed = contactProject(image: bottom);
      final form = Sheet(
        id: 'form',
        number: '3',
        name: 'Form',
        type: SheetType.form,
      );
      final table = Sheet(
        id: 'list',
        name: 'List',
        type: SheetType.billOfMaterials,
        number: '4',
        report: const BomTableSpec(kind: BomReportKind.components),
      );
      final base = seed.copyWith(pages: [...seed.pages, form, table]);
      final frame = FrameTemplates.builtin;
      final edit = UpdateFrameTemplate(
        frame.copyWith(contentPaddingMm: frame.contentPaddingMm + 1),
      );
      final changed = ProjectEngine(base)..execute([edit]);
      final before = _lock(base), after = _lock(changed.project);
      final original = await _pdf(before), current = await _pdf(after);
      final affected = <String>[];
      for (final sheet in before.pages) {
        final id = sheet.id;
        final moved = _svg(before, id) != _svg(after, id);
        expect(
          current[id],
          moved ? isNot(equals(original[id])) : equals(original[id]),
          reason: 'PDF $id',
        );
        expect(_same(before, after, id), !moved, reason: 'print $id');
        if (moved) affected.add(sheet.number);
      }
      expect(affected, ['1', '4']);
      _checkEngine(before, after, [edit], affected, 'clearance');
    },
  );

  test('only automatic continuation text follows the inner edge', () async {
    final frame = FrameTemplates.builtin;
    final blank = Sheet(id: 's', name: 'Source', number: '1');
    final content = frameContentUnits(
      blank,
      layoutFrameGeometry(blank.paperSizeMm, ResolvedFrame(frame)),
    );
    final x = ((content.x + content.width) / 10).floor() * 10.0 - 10;
    for (final manual in [false, true]) {
      final marker = ContinuationMarker(
        id: 'm',
        linkId: 'line',
        position: Vec2(x, 210),
        direction: PortSide.right,
        nameAnchor: manual ? const Vec2(-120, -40) : null,
        referenceAnchor: manual ? const Vec2(-120, 40) : null,
      );
      final base = EcadProject(
        id: 'continuations',
        name: 'Continuation',
        continuationLinks: const [
          ContinuationLink(id: 'line', label: 'Line to motor'),
        ],
        pages: [
          blank.copyWith(continuations: [marker]),
          Sheet(
            id: 'target',
            name: 'Target',
            number: '2',
            continuations: [
              marker.copyWith(id: 'other', position: const Vec2(200, 200)),
            ],
          ),
        ],
      );
      final edit = UpdateFrameTemplate(frame.copyWith(contentPaddingMm: 8));
      final changed = ProjectEngine(base)..execute([edit]);
      final before = _lock(base), after = _lock(changed.project);
      await _compare(before, after, 's', changed: !manual);
      await _compare(before, after, 'target', changed: false);
      _checkEngine(before, after, [edit], manual ? [] : ['1'], 'marker');
    }
  });

  test('issued sheets change exactly when their SVG or PDF changes', () async {
    final random = Random(2319);
    var equal = 0, changed = 0;
    for (final seed in [
      DemoProject.create(language: 'en'),
      DemoProject.create(language: 'cs'),
      for (final form in ContactImageForm.values)
        contactProject(
          image: ContactImageSettings(form: form),
          mirrored: random.nextBool(),
        ),
    ]) {
      final source = _wrapped(seed);
      final original = _lock(source);
      final pdf = await _pdf(original);
      final svg = {for (final s in original.pages) s.id: _svg(original, s.id)};
      for (final (step, command) in _variants(source, random).indexed) {
        final unlocked = ProjectEngine(source)..execute([command]);
        final project = _lock(unlocked.project);
        final nextPdf = await _pdf(project);
        final affected = <String>[];
        final reason =
            '${project.id} ${project.documentLanguage} step $step ${command.runtimeType}';
        for (final page in project.pages) {
          final svgChanged = _svg(project, page.id) != svg[page.id];
          final pdfChanged =
              !equals(pdf[page.id]).matches(nextPdf[page.id], {});
          final different = svgChanged || pdfChanged;
          expect(
            _same(original, project, page.id),
            !different,
            reason: '$reason ${page.id}, SVG $svgChanged, PDF $pdfChanged',
          );
          if (different) {
            changed++;
            affected.add(fullPageDesignation(original.sheetById(page.id)!));
          } else {
            equal++;
          }
        }
        _checkEngine(original, project, [command], affected, reason);
      }
    }
    expect(equal, greaterThan(60));
    expect(changed, greaterThan(60));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test(
    'local batches and multi-step history preserve equal physical drawings',
    () async {
      final seed = wiredExample();
      final engine = ProjectEngine(seed);
      final original = await _pdf(seed);
      final batches = localPrintEdits(seed, Random(2703)).toList();
      for (final (i, batch) in batches.indexed) {
        engine.execute(batch);
        final edited = engine.project;
        final pdf = await _pdf(edited);
        final affected = <String>[];
        for (final page in seed.pages) {
          final svgChanged = _svg(seed, page.id) != _svg(edited, page.id);
          final pdfChanged =
              !equals(original[page.id]).matches(pdf[page.id], {});
          final different = svgChanged || pdfChanged;
          expect(
            _same(seed, edited, page.id),
            !different,
            reason:
                'batch $i ${batch.first.runtimeType} ${page.id}, SVG $svgChanged, PDF $pdfChanged',
          );
          if (different) affected.add(fullPageDesignation(page));
        }
        _checkEngine(_lock(seed), _lock(edited), batch, affected, 'batch $i');
        engine.undo();
      }
      engine.execute(
        batches.firstWhere((b) => b.first is DeleteContinuationMarker),
      );
      engine.execute(
        batches.firstWhere((b) => b.first is SetPreferredOccurrence),
      );
      final after = await _pdf(engine.project);
      engine.undoSteps(2);
      expect(await _pdf(engine.project), equals(original));
      engine.redoSteps(2);
      expect(await _pdf(engine.project), equals(after));
    },
  );

  test(
    'a hidden terminal starts the run even when its label is suppressed',
    () async {
      final seed = terminalProject({
        'a': const Vec2(200, 300),
        'b': const Vec2(230, 300),
      });
      final sheet = seed.pages.single, first = sheet.devices.first;
      final part = seed.components.first;
      final joined = seed.copyWith(
        pages: [
          sheet.copyWith(
            locked: true,
            showFrame: false,
            devices: [
              first.copyWith(
                symbol: (first.symbol as TerminalSymbolSpec).copyWith(
                  hideStripLabel: true,
                ),
              ),
              sheet.devices.last,
            ],
          ),
        ],
        terminalStrips: [
          ...seed.terminalStrips,
          TerminalStrip(
            id: 'second',
            reference: ComponentReference(localDesignation: 'X2'),
          ),
        ],
      );
      final split = joined.copyWith(
        components: [
          part.copyWith(terminal: part.terminal!.copyWith(stripId: 'second')),
          seed.components.last,
        ],
      );
      final before = PrintedDocument(split).sheet(split.pages.single);
      expect(before.terminals[first.id]!.designation, isNull);
      expect(before.terminals[sheet.devices.last.id]!.designation, '-X1');
      expect(_svg(split, sheet.id), contains('>-X1</text>'));
      expect(_svg(joined, sheet.id), isNot(contains('>-X1</text>')));
      await _compare(split, joined, sheet.id);
      expect(
        () => ProjectEngine(split).execute([UpdateComponent(part)]),
        failsWith('locked_sheet'),
      );
    },
  );

  test('a locked mounting view protects only printed changes', () async {
    final seed = wiredTerminalProject(external: false);
    final sheet = seed.pages.first.copyWith(locked: true);
    final cable = wiredTerminalProject().componentById('cable')!;
    final layout = seed.mountingLayouts.single;
    final rail = layout.rails.first;
    for (final cropped in [false, true]) {
      final page =
          cropped
              ? sheet.copyWith(
                mountingView: sheet.mountingView!.copyWith(
                  originMm: const Vec2(0, 120),
                ),
              )
              : sheet;
      final p = seed.copyWith(pages: [page]);
      for (final (edit, visible) in <(EcadCommand, bool)>[
        (UpdateComponent(cable), !cropped),
        (UpdateMountingLayout(layout.copyWith(usableDepthMm: 64)), false),
        (
          UpdateMountingLayout(
            layout.copyWith(
              rails: [
                DinRail.fromJson({...rail.toJson(), 'name': 'Bar'}),
                layout.rails.last,
              ],
            ),
          ),
          !cropped,
        ),
        (
          UpdateMountingLayout(
            layout.copyWith(
              rails: [rail.copyWith(profileType: 'Other'), layout.rails.last],
            ),
          ),
          false,
        ),
        (
          UpdateMountingLayout(
            layout.copyWith(
              keepoutsMm: const [
                RectUnits(x: 40, y: 80, width: 20, height: 12),
              ],
            ),
          ),
          !cropped,
        ),
      ]) {
        await _checkMountingEdit(p, edit, visible);
      }
    }
  });

  for (final projection in MountingProjection.values) {
    test(
      'a locked ${projection.name} view follows the printed holes and bars',
      () async {
        final seed = mechanicsProject(projection: projection);
        final page = seed.pages.first.copyWith(locked: true);
        final p = seed.copyWith(pages: [page]);
        final layout = p.mountingLayouts.single;
        final parts = !projection.holesOnly;
        final rename = UpdateComponent(
          p.componentById('one')!.copyWith(designation: '-K91'),
        );
        final moved = UpdateMountingLayout(
          layout.copyWith(
            placements: [benchItem.copyWith(centerMm: const Vec2(95, 50))],
          ),
        );
        final span = UpdateMountingLayout(layout.copyWith(measures: []));
        for (final (edit, visible) in <(EcadCommand, bool)>[
          (rename, parts),
          (moved, true),
          (
            UpdateMountingLayout(
              layout.copyWith(
                busbars: [testBar.copyWith(startMm: const Vec2(40, 130))],
              ),
            ),
            true,
          ),
          (
            UpdateMountingLayout(
              layout.copyWith(
                busbars: [
                  Busbar.fromJson({...testBar.toJson(), 'conductor': 'Line B'}),
                ],
              ),
            ),
            parts,
          ),
          (
            UpdateMountingLayout(
              layout.copyWith(
                busbars: [
                  Busbar.fromJson({...testBar.toJson(), 'lossWatts': 7}),
                ],
              ),
            ),
            false,
          ),
          (span, true),
        ]) {
          await _checkMountingEdit(p, edit, visible);
        }
        final view = page.mountingView!;
        final plain = _replace(
          p,
          page.copyWith(mountingView: view.copyWith(showMeasures: false)),
        );
        await _checkMountingEdit(plain, span, false);
        final cropped = _replace(
          p,
          page.copyWith(
            mountingView: view.copyWith(originMm: const Vec2(0, 180)),
          ),
        );
        await _checkMountingEdit(cropped, moved, false);
        await _checkMountingEdit(cropped, span, false);
      },
    );
  }

  test('the mounting label and link use the same clipping tolerance', () async {
    final seed = DemoProject.create(language: 'en');
    final page = seed.sheetById('sheet_mounting')!;
    final item = seed.mountingLayouts.single.placements.single;
    final bounds = ProjectResolver(seed).mountingBounds(item)!;
    final change = seed
        .componentById(item.componentId)!
        .copyWith(designation: '-K99');
    for (final overlap in [5e-9, 1.5e-8]) {
      final visible = overlap > 1e-8;
      final before = _replace(
        seed,
        page.copyWith(
          locked: true,
          showFrame: false,
          mountingView: page.mountingView!.copyWith(
            originMm: Vec2(bounds.x + bounds.width - overlap, 0),
          ),
        ),
      );
      final after = before.copyWith(
        components: [
          for (final c in before.components)
            if (c.id == change.id) change else c,
        ],
      );
      final printed = PrintedDocument(before).sheet(before.sheetById(page.id)!);
      expect(printed.mounting.items[item.id]!.visible, visible);
      expect(
        _svg(before, page.id).contains('data-mounting-label="${item.id}"'),
        visible,
      );
      await _compare(before, after, page.id, changed: visible);
      final engine = ProjectEngine(before);
      void edit() => engine.execute([UpdateComponent(change)]);
      if (visible) {
        expect(edit, failsWith('locked_sheet'));
      } else {
        edit();
        expect(engine.project.revision, before.revision + 1);
      }
    }
    final before = _replace(seed, page.copyWith(locked: true));
    final scaled = before
        .sheetById(page.id)!
        .copyWith(
          mountingView: page.mountingView!.copyWith(scaleDenominator: 3),
        );
    await _compare(before, _replace(before, scaled), page.id);
    expect(
      () => ProjectEngine(before).execute([UpdateSheet(scaled)]),
      failsWith('locked_sheet'),
    );
  });

  test('only envelope metadata can change outside the drawing', () async {
    final seed = DemoProject.create(language: 'en');
    final page = seed.pages.first.copyWith(showFrame: false, locked: true);
    final before = _replace(seed, page);
    final engine = ProjectEngine(before)..execute([
      const RenameProject('Other'),
      const SetProjectDescription('Details'),
    ]);
    expect(
      _export.svg(before, sheetId: page.id) ==
          _export.svg(engine.project, sheetId: page.id),
      isFalse,
    );
    await _compare(before, engine.project, page.id, changed: false);
  });

  test(
    'inherited logo data, type, line styles and printable layers reach the drawing',
    () async {
      final seed = DemoProject.create(language: 'en');
      final template = FrameTemplates.builtin;
      FrameLogo logo(int channel) => FrameLogo(
        rectMm: const RectMm(x: 166, y: 2, width: 5, height: 5),
        imageData: base64Encode(
          img.encodePng(
            img.Image(width: 2, height: 2, numChannels: 4)
              ..clear(img.ColorRgba8(channel, 90, 140, 255)),
          ),
        ),
      );
      final frame = template.copyWith(
        titleBlock: template.titleBlock.copyWith(logo: logo(38)),
      );
      final page = seed.pages.first.copyWith(
        locked: true,
        drawingLayers: const [
          DrawingLayer(id: 'ink', name: 'Ink', pattern: StrokePattern.dashed),
        ],
        graphics: [
          DrawingElement(
            id: 'line',
            kind: DrawingKind.path,
            position: const Vec2(120, 400),
            width: 100,
            height: 20,
            layerId: 'ink',
            stroke: '#123456',
            path: [
              PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
              PathSegment(verb: PathVerb.lineTo, points: const [Vec2(100, 20)]),
            ],
          ),
        ],
      );
      final before = _replace(seed, page).copyWith(frameTemplates: [frame]);
      for (final replacement in [
        frame.copyWith(strokeWidthMm: .6),
        frame.copyWith(titleBlock: frame.titleBlock.copyWith(logo: logo(143))),
        frame.copyWith(
          titleBlock: frame.titleBlock.copyWith(
            fields: [
              for (final (i, f) in frame.titleBlock.fields.indexed)
                i == 0
                    ? f.copyWith(fontSizeMm: f.fontSizeMm + .25, bold: !f.bold)
                    : f,
            ],
          ),
        ),
      ]) {
        await _compare(
          before,
          before.copyWith(frameTemplates: [replacement]),
          page.id,
        );
        expect(
          () =>
              ProjectEngine(before).execute([UpdateFrameTemplate(replacement)]),
          failsWith('locked_sheet'),
        );
      }
      for (final layer in const [
        DrawingLayer(
          id: 'ink',
          name: 'Ink',
          printable: false,
          pattern: StrokePattern.dashed,
        ),
        DrawingLayer(
          id: 'ink',
          name: 'Ink',
          lineWidth: 3,
          pattern: StrokePattern.dotted,
        ),
      ]) {
        final edited = page.copyWith(drawingLayers: [layer]);
        await _compare(before, _replace(before, edited), page.id);
        expect(
          () => ProjectEngine(before).execute([UpdateSheet(edited)]),
          failsWith('locked_sheet'),
        );
      }
    },
  );

  test(
    'physical totals and prefixes track wrapping for every report type',
    () async {
      final seed = DemoProject.create(language: 'en');
      final base = FrameTemplates.builtin;
      FrameTemplate frame(String text) => base.copyWith(
        titleBlock: base.titleBlock.copyWith(
          fields: [base.titleBlock.fields.first.copyWith(text: text)],
        ),
      );
      for (final kind in BomReportKind.values) {
        final report = seed.pages.last.copyWith(
          report: BomTableSpec(kind: kind),
        );
        final short = report.copyWith(
          report: report.report!.copyWith(note: 'Checked'),
        );
        final long = report.copyWith(
          report: report.report!.copyWith(note: 'Line of notes\n' * 110),
        );
        final middle = seed.pages.first.copyWith(locked: true);
        for (final (token, first, protected) in [
          ('page.count', false, true),
          ('page.index', true, true),
          ('page.index', false, false),
        ]) {
          final before = seed.copyWith(
            frameTemplates: [frame('{{$token}}')],
            pages: [
              if (first) report,
              middle,
              seed.pages[1],
              seed.pages[2],
              if (!first) report,
            ],
          );
          final engine = ProjectEngine(before)..execute([UpdateSheet(short)]);
          final next = engine.project;
          final grown = _replace(next, long);
          final pages = PrintedDocument(grown).sheet(long).physicalCount;
          expect(pages, greaterThan(1));
          expect(
            layoutDocument(grown).pages.length,
            before.pages.length + pages - 1,
          );
          await _compare(before, next, middle.id, changed: false);
          await _compare(next, grown, middle.id, changed: protected);
          expect(_same(next, grown, report.id), isFalse);
          if (first) {
            final book = await _pdf(grown);
            expect(book[report.id], hasLength(pages));
            expect(
              _svg(grown, report.id).split('<svg data-sheet=').length - 1,
              pages,
            );
          }
          void edit() => engine.execute([UpdateSheet(long)]);
          if (protected) {
            expect(edit, failsWith('locked_sheet'));
            expect(engine.project, same(next));
          } else {
            edit();
            expect(engine.project.sameContent(grown), isTrue);
          }
        }
        final issued = seed.copyWith(
          pages: [...seed.pages.take(4), report.copyWith(locked: true)],
        );
        expect(
          () => ProjectEngine(
            issued,
          ).execute([UpdateSheet(short.copyWith(locked: true))]),
          failsWith('locked_sheet'),
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

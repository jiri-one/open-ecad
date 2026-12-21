// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/print_layout.dart' show PrintedRun;
import 'package:open_ecad/editor/spatial_index.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as raster;
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/export_options.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/widgets/export_dialog.dart';

import '../packages/ecad_core/test/junction_scene.dart' as junction;
import 'localization_test.dart' show pdfText;

EcadProject _numbered(String value, {bool crossing = false}) {
  final project = junction.scene(crossing: crossing);
  final source = project.copyWith(
    pages: [project.pages.single.copyWith(showFrame: false)],
  );
  final engine = ProjectEngine(source)..execute([
    WireNumbering(source)
        .preview(
          fixed: [
            (wireId: 'rail', number: value),
            if (crossing) (wireId: 'drop', number: 'D45'),
          ],
        )
        .command,
  ]);
  engine.execute([const MoveWireNumber('rail', Vec2(-100, -60))]);
  if (crossing) {
    engine.execute([const MoveWireNumber('drop', Vec2(-100, -60))]);
  }
  return engine.project;
}

EcadProject _with(EcadProject project, List<DrawingElement> marks) =>
    project.copyWith(pages: [project.pages.single.copyWith(graphics: marks)]);

SchematicTextLine _label(EcadProject p) =>
    SchematicLayout(
      ProjectResolver(p),
      p.pages.single,
      printing: true,
    ).wireNumbers['rail']!;

List<Rect> _glyphs(SchematicTextLine line) => [
  for (final box in PrintedRun(line.text, line.size, false).glyphBoxes)
    box.toRect().shift(Offset(line.bounds.left, line.baseline)),
];

DrawingElement _bar(Rect r, {String color = '#272727', double opacity = 1}) =>
    DrawingElement(
      id: 'bar',
      kind: DrawingKind.path,
      position: Vec2(r.left, r.top),
      width: r.width,
      height: r.height,
      fill: color,
      opacity: opacity,
      path: [
        PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
        PathSegment(verb: PathVerb.lineTo, points: [Vec2(r.width, 0)]),
        PathSegment(verb: PathVerb.lineTo, points: [Vec2(r.width, r.height)]),
        PathSegment(verb: PathVerb.lineTo, points: [Vec2(0, r.height)]),
        PathSegment(verb: PathVerb.close),
      ],
    );

DrawingElement _stroke(Offset center, {double length = 2}) => DrawingElement(
  id: 'stroke',
  kind: DrawingKind.path,
  position: Vec2(center.dx, center.dy - length / 2),
  width: 0,
  height: length,
  stroke: '#111111',
  strokeWidth: .2,
  path: [
    PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
    PathSegment(verb: PathVerb.lineTo, points: [Vec2(0, length)]),
  ],
);

Future<void> _check(
  EcadProject p, {
  ReadabilityKind? reason,
  ExportOptions options = const ExportOptions(),
  bool pdf = false,
}) async {
  final page = layoutDocument(p, options: options).pages.single;
  final issues = page.readability.where((i) => i.item == 'rail');
  expect(page.layoutError, isNull);
  expect(page.printableWireNumbers.any((e) => e.key == 'rail'), reason == null);
  if (reason == null) {
    expect(issues, isEmpty);
  } else {
    final issue = issues.single;
    expect(issue.kind, reason);
    expect(issue.severity, DiagnosticSeverity.warning);
    expect(
      issue.message,
      allOf(contains('rail'), contains(page.number), contains(_label(p).text)),
    );
  }
  final output = ProjectExportService();
  expect(
    output.svg(p, options: options).contains('data-wire-number="rail"'),
    reason == null,
  );
  if (pdf && !kIsWeb && Platform.environment['ECAD_PDF_PYTHON'] != null) {
    final value = await pdfText(
      await output.pdf(p, options: options),
      Platform.environment['ECAD_PDF_PYTHON']!,
    );
    expect(value.contains(_label(p).text), reason == null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  const collision = ReadabilityKind.wireNumber;

  testWidgets(
    'export warns for the selected print pen without rejecting the sheet',
    (tester) async {
      final p = _numbered('W77');
      final first = _glyphs(_label(p)).first;
      final project = _with(p, [
        _stroke(first.centerLeft - const Offset(.55, 0)),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExportDialog(
              project: project,
              current: project.pages.single,
              pdf: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
      await tester.tap(find.text(l10n.exportOriginalWidth).last);
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(l10n.exportWidthMm(localDecimal('0.50'))).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.warning_amber_rounded));
      await tester.pumpAndSettle();
      expect(
        find.text(
          l10n.wireNumberNoSpace(
            fullPageDesignation(p.pages.single),
            'rail',
            'W77',
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(l10n.close));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, l10n.exportConfirm),
            )
            .onPressed,
        isNotNull,
      );
    },
  );

  test(
    'only visible marks inside a glyph block the whole wire number',
    () async {
      final p = _numbered('O 7');
      final label = _label(p);
      final glyphs = _glyphs(label);
      expect(glyphs, hasLength(2));
      final first = glyphs.first;
      final gap = (first.right + glyphs.last.left) / 2;
      await _check(
        _with(p, [_stroke(Offset(gap, first.center.dy), length: 20)]),
      );
      await _check(
        _with(p, [
          _bar(
            Rect.fromLTRB(
              label.bounds.left,
              label.bounds.top,
              label.bounds.right,
              first.top - .5,
            ),
          ),
        ]),
      );
      final stroke = _stroke(first.center);
      await _check(_with(p, [stroke]), reason: collision, pdf: true);
      final white = _bar(first.inflate(1), color: '#ffffff');
      await _check(_with(p, [stroke, white]), pdf: true);
      await _check(_with(p, [white, stroke]), reason: collision);
      await _check(
        _with(p, [stroke, white.copyWith(opacity: .8)]),
        reason: collision,
      );
      await _check(_with(p, [stroke.copyWith(opacity: 0)]));
      await _check(
        _with(p, [
          stroke.copyWith(
            position: Vec2(first.center.dx, first.top - 3),
            height: 18,
            path: [
              PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
              PathSegment(verb: PathVerb.lineTo, points: [const Vec2(0, 18)]),
            ],
            dash: [1, 14],
          ),
        ]),
      );
    },
  );

  test(
    'print stroke width changes the glyph check in both output formats',
    () async {
      final source = _numbered('W77');
      final first = _glyphs(_label(source)).first;
      final p = _with(source, [
        _stroke(first.centerLeft - const Offset(.55, 0)),
      ]);
      await _check(p, pdf: true);
      await _check(
        p,
        reason: collision,
        options: const ExportOptions(minimumWidthMm: .5),
        pdf: true,
      );
      await _check(p);
    },
  );

  test('the top of the line can extend past the edge of the paper', () async {
    final p = _numbered('TW19');
    final label = _label(p);
    final top = _glyphs(
      label,
    ).map((g) => g.top).reduce((a, b) => a < b ? a : b);
    final edge = SheetTransform(p.pages.single).paperBoundsUnits.y;
    EcadProject move(double delta) =>
        (ProjectEngine(p)..execute([
          MoveWireNumber('rail', Vec2(-100, -60 + edge - top + delta)),
        ])).project;
    final fits = move(.25);
    expect(_label(fits).bounds.top, lessThan(edge));
    await _check(fits, pdf: true);
    await _check(
      move(-.25),
      reason: ReadabilityKind.wireNumberOutside,
      pdf: true,
    );
  });

  test('negative bearings count even outside the text advance', () async {
    final p = _numbered('J24');
    final line = _label(p);
    final first = _glyphs(line).first;
    expect(first.left, lessThan(line.bounds.left - .4));
    final stroke = _stroke(Offset(first.left + .2, first.center.dy));
    await _check(_with(p, [stroke]), reason: collision, pdf: true);
    final edge = SheetTransform(p.pages.single).paperBoundsUnits.x;
    final clipped =
        (ProjectEngine(p)..execute([
          MoveWireNumber('rail', Vec2(-100 + edge - first.left - .2, -60)),
        ])).project;
    expect(_label(clipped).bounds.left, greaterThan(edge));
    await _check(clipped, reason: ReadabilityKind.wireNumberOutside);
  });

  test(
    'an oblique glyph leaves the corners of its bounding box clear',
    () async {
      final p = _numbered('A31');
      final label = _label(p);
      final center = Vec2(label.bounds.center.dx, label.bounds.center.dy);
      final diagonal = DrawingElement(
        id: 'diagonal',
        kind: DrawingKind.text,
        position: center - const Vec2(20, 50),
        rotation: 45,
        width: 100,
        height: 14,
        text: 'W',
        fontSize: 10,
        fill: '#101010',
      );
      await _check(_with(p, [diagonal]), pdf: true);
      await _check(
        _with(p, [
          diagonal.copyWith(position: center - const Vec2(50, 7).rotated(45)),
        ]),
        reason: collision,
        pdf: true,
      );
    },
  );

  test(
    'rotated and stretched text blocks wire numbers only at its letters',
    () async {
      final p = _numbered('J12');
      final label = _label(p);
      final text = DrawingElement(
        id: 'word',
        kind: DrawingKind.text,
        position: Vec2(label.bounds.center.dx + 6, label.bounds.center.dy - 50),
        rotation: 90,
        width: 100,
        height: 14,
        text: 'I            I',
        fontSize: 10,
        fill: '#101010',
      );
      await _check(_with(p, [text]), pdf: true);
      await _check(
        _with(p, [text.copyWith(text: 'IIIIIIIIIIIIII')]),
        reason: collision,
        pdf: true,
      );
    },
  );

  test(
    'image alpha distinguishes covered, transparent and visible strokes',
    () async {
      final p = _numbered('M02');
      final target = _glyphs(_label(p)).first.center;
      final pixels = raster.Image(width: 2, height: 1, numChannels: 4);
      pixels.setPixelRgba(0, 0, 255, 255, 255, 255);
      final image = DrawingElement(
        id: 'image',
        kind: DrawingKind.image,
        position: Vec2(target.dx + 3, target.dy - 6),
        rotation: 90,
        width: 24,
        height: 6,
        imageData: base64Encode(raster.encodePng(pixels)),
      );
      final stroke = _stroke(target);
      await _check(_with(p, [stroke, image]));
      final shifted = image.copyWith(
        position: image.position - const Vec2(0, 12),
      );
      await _check(_with(p, [shifted]));
      await _check(_with(p, [stroke, shifted]), reason: collision);
      pixels.setPixelRgba(1, 0, 0, 0, 0, 128);
      await _check(
        _with(p, [
          shifted.copyWith(imageData: base64Encode(raster.encodePng(pixels))),
        ]),
        reason: collision,
      );
    },
  );

  test('discarded wire text never obstructs another number', () async {
    final p = _numbered('N9', crossing: true);
    final labels =
        SchematicLayout(ProjectResolver(p), p.pages.single).wireNumbers;
    expect(labels['drop']!.bounds.center, labels['rail']!.bounds.center);
    final before = layoutDocument(p).pages.single;
    expect(before.printableWireNumbers.map((e) => e.key), ['drop']);
    final left = _glyphs(labels['drop']!).first.left;
    final stroke = _stroke(Offset(left + .5, labels['drop']!.bounds.center.dy));
    final q = _with(p, [stroke]);
    await _check(q);
    final after = layoutDocument(q).pages.single;
    expect(after.printableWireNumbers.map((e) => e.key), ['rail']);
    expect(
      after.readability.singleWhere((i) => i.kind == collision).item,
      'drop',
    );
  });
}

// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:io';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/widgets/export_dialog.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/live_findings.dart';
import 'package:open_ecad/services/export_options.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_layout.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/services/wire_strokes.dart';
import 'wiring_fixtures.dart';

EcadProject maskedScene() {
  final p = wiringScene(withCorner: true), s = p.pages.single;
  return p.copyWith(
    pages: [
      s.copyWith(
        graphics: [
          DrawingElement(
            id: 'mask',
            kind: DrawingKind.path,
            position: const Vec2(450, 280),
            width: 60,
            height: 40,
            fill: '#ffffff',
            path: [
              PathSegment(verb: PathVerb.moveTo, points: const [Vec2(0, 0)]),
              PathSegment(verb: PathVerb.lineTo, points: const [Vec2(60, 0)]),
              PathSegment(verb: PathVerb.lineTo, points: const [Vec2(60, 40)]),
              PathSegment(verb: PathVerb.lineTo, points: const [Vec2(0, 40)]),
              PathSegment(verb: PathVerb.close),
            ],
          ),
          DrawingElement(
            id: 'text',
            kind: DrawingKind.text,
            position: const Vec2(450, 290),
            width: 60,
            height: 20,
            text: 'MASK',
            fontSize: 20,
            fill: '#ff0000',
          ),
        ],
      ),
    ],
  );
}

String _pdfPage(List<int> bytes) {
  final raw = latin1.decode(bytes);
  final streams = <String>[];
  for (final match in RegExp(
    r'stream\r?\n([\s\S]*?)\r?\nendstream',
  ).allMatches(raw)) {
    final body = latin1.encode(match[1]!);
    try {
      streams.add(latin1.decode(ZLibDecoder().convert(body)));
    } on Object {
      streams.add(match[1]!);
    }
  }
  return streams.where((s) => s.contains('BT') && s.contains('ET')).single;
}

Future<void> expectExportedGridRoute(
  EcadProject project,
  List<Vec2> path,
) async {
  final export = ProjectExportService();
  final svg = export.svg(project);
  expect(svg, isNot(contains('data-no-route')));
  expect(
    svg,
    contains(
      'points="${path.map((p) => '${p.x.toInt()},${p.y.toInt()}').join(' ')}"',
    ),
  );
  final page = _pdfPage(await export.pdf(project));
  expect(
    page,
    contains(
      RegExp(
        [
          for (final (i, p) in path.indexed)
            '${p.x.toInt()} ${p.y.toInt()} ${i == 0 ? 'm' : 'l'}',
        ].join(r'\s+'),
      ),
    ),
  );
}

Future<void> _mount(WidgetTester tester, EcadProject p) async {
  tester.view.physicalSize = const Size(1100, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final viewport = SchematicViewportController();
  await tester.pumpWidget(
    MaterialApp(
      home: SchematicCanvas(
        sheet: p.pages.single,
        project: p,
        selectedIds: const {},
        mode: CanvasMode.select,
        showGrid: false,
        palette: const CanvasPalette(
          background: Colors.white,
          paper: Colors.white,
          ink: Colors.black,
          muted: Colors.black,
          grid: Colors.grey,
          selection: Colors.blue,
          wire: Colors.black,
          sheetBorder: Colors.black,
        ),
        controller: viewport,
        onSelectionChanged: (_) {},
        onMoveDevices: (_) {},
        onPlaceDevice: (_, _) {},
        onConnect: (_, _, _) {},
        onDeleteWire: (_) {},
      ),
    ),
  );
  viewport.reset();
  await tester.pump();
}

EcadProject _earthScene() {
  final seed = createTerminalComponent(
    componentId: 'component',
    deviceId: 'terminal',
    stripId: 'strip',
    position: const Vec2(300, 200),
  );
  return EcadProject(
    id: 'p',
    name: 'Earth',
    components: [seed.component],
    terminalStrips: [
      TerminalStrip(
        id: 'strip',
        reference: ComponentReference(localDesignation: 'X1'),
      ),
    ],
    continuationLinks: const [ContinuationLink(id: 'pe', label: 'PE')],
    pages: [
      Sheet(
        id: 's',
        name: 'Earth',
        number: '1',
        showFrame: false,
        devices: [seed.device],
        continuations: const [
          ContinuationMarker(
            id: 'm',
            linkId: 'pe',
            position: Vec2(300, 400),
            glyph: ContinuationGlyph.earth,
            direction: PortSide.top,
          ),
        ],
      ),
    ],
  );
}

EcadProject _blocked({bool pinned = true}) {
  final p = _earthScene();
  final sheet = p.pages.single;
  final wire = AutoConnect.wires(sheet).single.copyWith(
    id: 'run',
    waypoints: pinned ? const [Vec2(300, 300)] : const [],
  );
  final other = createBuiltinComponent(
    componentId: 'other',
    deviceId: 'f',
    kind: DeviceKind.fuse,
    designation: '-F1',
    position: const Vec2(300, 300),
  );
  return (ProjectEngine(
    p.copyWith(
      pages: [
        sheet.copyWith(wires: [wire]),
      ],
    ),
  )..execute([
    AddComponent(other.component),
    AddDevice(sheet.id, other.device),
  ])).project;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('caption wrapping keeps complete graphemes at the boundary', () {
    final prefix = 'x' * 41;
    for (final grapheme in ['😀', 'b\u0301']) {
      expect(wrapSchematicText('$prefix${grapheme}y', 42), [
        '$prefix$grapheme',
        'y',
      ]);
    }
    final composed = '${'č' * 40} A';
    expect(wrapSchematicText(composed, 42), [composed]);
    final decomposed = '${'c\u030c' * 40} A';
    expect(wrapSchematicText(decomposed, 42), [decomposed]);
    expect(wrapSchematicText('${'😀' * 40} A', 42), ['${'😀' * 40} A']);
    expect(wrapSchematicText('abcdefg h', 4), ['abcd', 'efg', 'h']);
    expect(wrapSchematicText('abcdef h', 4), ['abcd', 'ef h']);
  });

  EcadProject coil(String name, Vec2 point, {double width = 1100}) {
    final seed = createBuiltinComponent(
      componentId: 'coil',
      deviceId: 'coil-symbol',
      kind: DeviceKind.coil,
      designation: name,
      position: point,
      description: 'DŮKAZ Z9',
    );
    return EcadProject(
      id: 'lab',
      name: 'Edge captions',
      components: [seed.component],
      pages: [
        Sheet(
          id: 'edge',
          number: '1',
          name: 'Test',
          width: width,
          height: width * 780 / 1100,
          paperSizeMm: SizeMm.a4Landscape,
          frame: const FrameChoice.none(),
          devices: [seed.device],
        ),
      ],
    );
  }

  test(
    'the complete automatic caption stays on paper near both edges',
    () async {
      await ExportFonts.load();
      for (final language in ['cs', 'en']) {
        for (final (name, point) in [
          ('-K\nI9', const Vec2(790, 748)),
          ('-${'W' * 46}', const Vec2(1070, 280)),
        ]) {
          final project = coil(
            name,
            point,
          ).copyWith(documentLanguage: language);
          requireValidProject(project);
          final page = project.pages.single;
          final layout = SchematicLayout(ProjectResolver(project), page);
          final paper = schematicContent(project, page);
          final caption = layout.captionAreas['coil-symbol']!;
          expect(caption.intersect(paper), caption);
          expect(
            caption.overlaps(layout.bodies['coil-symbol']!.single),
            isFalse,
          );
          final rows = layout.captionLines['coil-symbol']!;
          expect(
            rows.map((l) => l.text),
            containsAll([...name.split('\n'), 'DŮKAZ Z9']),
          );
          expect(layout.warnings, isEmpty);
          final export = ProjectExportService();
          final svg = export.svg(project);
          final pdf = _pdfPage(await export.pdf(project));
          for (final row in rows) {
            expect(svg, contains('>${row.text}</text>'));
            final baseline = RegExp(
              r'1 0 -?0 -1 ([\d.]+) ([\d.]+) cm [\d. ]+rg BT /F\d+ ([\d.]+) Tf',
            ).allMatches(pdf);
            expect(
              baseline.any(
                (m) =>
                    (double.parse(m[1]!) - row.bounds.left).abs() < .001 &&
                    (double.parse(m[2]!) - row.baseline).abs() < .001,
              ),
              isTrue,
              reason: '$row',
            );
          }
        }
      }
    },
  );

  test(
    'a crowded sheet reuses the remaining space without overlapping labels',
    () async {
      await ExportFonts.load();
      final items = [
        for (var i = 0; i < 18; i++)
          createBuiltinComponent(
            componentId: 'coil$i',
            deviceId: 'device$i',
            kind: DeviceKind.coil,
            designation: '-K$i\nWWWWWWWWWW',
            position: Vec2(255.0 + 90 * (i % 3), 32.0 + 56 * (i ~/ 3)),
            description: 'A coil',
          ),
      ];
      final base = coil('-X1', const Vec2(200, 150), width: 500);
      final project = base.copyWith(
        components: [for (final item in items) item.component],
        pages: [
          base.pages.single.copyWith(
            devices: [for (final item in items) item.device],
          ),
        ],
      );
      requireValidProject(project);
      final page = project.pages.single;
      final layout = SchematicLayout(ProjectResolver(project), page);
      final paper = schematicContent(project, page);
      final areas = layout.captionAreas.values;
      expect(areas.length, greaterThan(1));
      expect(areas.any((area) => area.right < 245), isTrue);
      final missing = layout.warnings.where(
        (w) => w.code == 'schematic_caption_omitted',
      );
      expect(missing, isNotEmpty);
      expect([
        ...layout.captionAreas.keys,
        ...missing.map((w) => w.deviceId),
      ], unorderedEquals(page.devices.map((d) => d.id)));
      for (final area in areas) {
        expect(area.intersect(paper), area);
        expect(areas.where((r) => r.overlaps(area)), [area]);
        expect(
          layout.bodies.values.expand((b) => b).any(area.overlaps),
          isFalse,
        );
      }
    },
  );

  test(
    'an oversized caption is omitted with its sheet and device in project checks',
    () async {
      await ExportFonts.load();
      final name = '-${'W' * 60}';
      final project = coil(name, const Vec2(100, 80), width: 240);
      requireValidProject(project);
      final layout = SchematicLayout(
        ProjectResolver(project),
        project.pages.single,
      );
      final item = layout.warnings.singleWhere(
        (w) => w.code == 'schematic_caption_omitted',
      );
      expect(
        (item.sheetId, item.deviceId, item.componentId),
        ('edge', 'coil-symbol', 'coil'),
      );
      expect(layout.captionLines['coil-symbol'], isEmpty);
      expect(ProjectExportService().svg(project), isNot(contains('DŮKAZ Z9')));
      expect(
        layoutDocument(project).pages.single.diagnostics.join(),
        contains('coil-symbol'),
      );
      final live = LiveFindings(project);
      addTearDown(live.dispose);
      await live.refresh();
      final finding = live.current!.items.singleWhere(
        (f) => f.key.code == item.code,
      );
      expect((finding.sheetId, finding.deviceId), ('edge', 'coil-symbol'));
    },
  );

  test(
    'a moved caption follows article edits and returns to automatic layout',
    () async {
      await ExportFonts.load();
      final engine = ProjectEngine(DemoProject.create(language: 'en'));
      const id = 'dev_coil';
      SchematicLayout layout() => SchematicLayout(
        ProjectResolver(engine.project),
        engine.project.pages.first,
      );
      void move(Offset? center) {
        final label = layout()
            .editableLabels(id)
            .singleWhere((l) => l.part == LabelPart.caption);
        engine.execute([label.move(engine.project.pages.first, center)]);
      }

      final original = layout().captionLines[id]!;
      final article = engine.project.articles.first;
      expect(original.map((line) => line.text), ['-K1', article.specification]);
      const anchor = Offset(600, 350);
      move(anchor);
      expect(layout().captions[id]!.center, anchor);
      engine.execute([
        UpdateArticle(article.copyWith(specification: 'A new value')),
      ]);
      final changed = layout();
      expect(changed.captionLines[id]!.last.text, 'A new value');
      expect(changed.captions[id]!.center, anchor);
      expect(
        changed.references[id]!.first.bounds.top,
        greaterThan(changed.captions[id]!.bottom),
      );
      engine.execute([UpdateArticle(article)]);
      move(null);
      expect(layout().captionLines[id], original);
    },
  );

  const thick = ExportOptions(minimumWidthMm: .50);
  EcadProject plc(
    String address, {
    DeviceKind kind = DeviceKind.plcIn,
    int rotation = 0,
    bool mirrored = false,
    String language = 'cs',
    SizeMm paper = SizeMm.a3Landscape,
  }) {
    final seed = createBuiltinComponent(
      componentId: 'module',
      deviceId: 'input',
      kind: kind,
      designation: '-A1',
      position: const Vec2(200, 200),
    );
    final engine = ProjectEngine(
      EcadProject(
        id: 'panel',
        name: 'Input',
        documentLanguage: language,
        components: [seed.component],
        pages: [
          Sheet(
            id: 'sheet',
            name: 'Inputs',
            number: '1',
            paperSizeMm: paper,
            frame: const FrameChoice.none(),
            devices: [
              seed.device.copyWith(
                rotation: rotation.toDouble(),
                mirrored: mirrored,
                labels: DeviceLabels(
                  pins: const {'io': PinLabel(hidden: true)},
                ),
              ),
            ],
          ),
        ],
      ),
    );
    final electrical = seed.component.electrical!;
    engine.execute([
      UpdateComponent(
        seed.component.copyWith(
          electrical: electrical.copyWith(
            terminals: [
              electrical.terminals.single.copyWith(designation: address),
            ],
          ),
        ),
      ),
    ]);
    requireValidProject(engine.project);
    return engine.project;
  }

  test(
    'PLC rows avoid printable strokes, notes and fixed labels in sheet coordinates',
    () async {
      await ExportFonts.load();
      final source = plc('I1\n2', paper: SizeMm.a4Landscape);
      final sheet = source.pages.single;
      DocumentPage preview({
        DrawingElement? ink,
        bool print = true,
        Device? device,
      }) {
        final project = source.copyWith(
          pages: [
            sheet.copyWith(
              devices: [device ?? sheet.devices.single],
              drawingLayers: [
                DrawingLayer(id: 'ink', name: 'Ink', printable: print),
              ],
              graphics: [if (ink != null) ink.copyWith(layerId: 'ink')],
            ),
          ],
        );
        return layoutDocument(project, options: thick).pages.single;
      }

      final line = DrawingElement(
        id: 'foreign',
        kind: DrawingKind.path,
        stroke: '#000000',
        position: const Vec2(202, 208.3),
        width: 1,
        height: 4.7,
        path: [
          PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
          PathSegment(verb: PathVerb.lineTo, points: [const Vec2(0, 4.7)]),
        ],
      );
      final first = preview().schematic.addressLines['input']!;
      final result = preview(ink: line);
      final moved = result.schematic.addressLines['input']!;
      expect(moved.map((row) => row.text), ['I1', '2']);
      expect(moved, isNot(first));
      expect(
        moved.any(
          (row) =>
              row.bounds.overlaps(const Rect.fromLTRB(201, 208.3, 203, 213)),
        ),
        isFalse,
      );
      expect(
        result.readability.where((r) => r.kind == ReadabilityKind.line),
        isEmpty,
      );
      expect(
        preview(ink: line, print: false).schematic.addressLines['input'],
        first,
      );
      final note = DrawingElement(
        id: 'note',
        kind: DrawingKind.text,
        text: 'NOTE\nROW',
        fill: '#000000',
        position: const Vec2(187, 200),
        width: 26,
        height: 15,
      );
      final device = sheet.devices.single;
      for (final blocked in [
        preview(ink: note),
        preview(
          device: device.copyWith(
            labels: device.labels.copyWith(caption: const Vec2(0, 7)),
          ),
        ),
      ]) {
        expect(blocked.schematic.addressLines, isEmpty);
        final warning = blocked.warnings.single;
        expect(
          (
            warning.code,
            warning.sheetId,
            warning.deviceId,
            warning.componentId,
          ),
          ('schematic_plc_address_omitted', 'sheet', 'input', 'module'),
        );
      }
    },
  );

  test(
    'the print preview, SVG and PDF share the selected stroke and warnings',
    () async {
      await ExportFonts.load();
      final project = plc('I1\n2', paper: const SizeMm(width: 104, height: 74));
      final export = ProjectExportService();
      for (final width in [...ExportOptions.minimumWidthsMm, .50]) {
        final options = ExportOptions(minimumWidthMm: width);
        final document = layoutDocument(project, options: options);
        final page = document.pages.single;
        final printed = width < .70;
        expect(page.minimumWidthMm, width);
        expect(
          page.warnings.map((w) => w.code),
          printed ? <String>[] : ['schematic_plc_address_omitted'],
        );
        expect(
          page.readability.any(
            (i) => i.kind == ReadabilityKind.omitted && i.item == 'input',
          ),
          !printed,
        );
        final svg = export.svg(project, options: options);
        expect(svg.contains('>I1</text>'), printed);
        final pdf = _pdfPage(await export.pdf(project, options: options));
        expect(
          RegExp(r'BT /F\d+ [\d.]+ Tf').allMatches(pdf),
          hasLength(
            page.schematic.captionLines['input']!.length + (printed ? 2 : 0),
          ),
        );
        expect(
          prepareExportLayout(project, options: options).last,
          same(document),
        );
        expect(layoutDocument(project).pages.single.warnings, isEmpty);
      }
    },
  );

  testWidgets('the dialog shows omitted addresses before saving', (
    tester,
  ) async {
    await tester.runAsync(ExportFonts.load);
    final project = plc('I1\n2', paper: const SizeMm(width: 104, height: 74));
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
    final message =
        layoutDocument(
          project,
          options: const ExportOptions(minimumWidthMm: .70),
        ).pages.single.diagnostics.first;
    expect(find.text(message), findsNothing);
    await tester.tap(find.text(l10n.exportOriginalWidth).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.exportWidthMm(localDecimal('0.70'))).last);
    await tester.pumpAndSettle();
    expect(find.text(l10n.exportConfirm), findsOneWidget);
    await tester.tap(find.byIcon(Icons.warning_amber_rounded));
    await tester.pumpAndSettle();
    expect(find.textContaining(message), findsOneWidget);
  });

  test(
    'a PLC address keeps both rows inside the symbol in SVG and PDF',
    () async {
      await ExportFonts.load();
      final project = plc('I1\n2');
      final layout = SchematicLayout(
        ProjectResolver(project),
        project.pages.single,
      );
      final shape =
          layout.symbolGraphics['input']!.whereType<SymbolText>().single;
      final rows = multilineSymbolRows(shape)!.toList();
      expect(rows.map((l) => l.text), ['I1', '2']);
      expect(rows.first.bounds.overlaps(rows.last.bounds), isFalse);
      final export = ProjectExportService();
      final svg = export.svg(project, options: thick);
      final pdf = _pdfPage(await export.pdf(project, options: thick));
      final texts = RegExp(
        r'<text x="([-\d.]+)[^"]*" y="([-\d.]+)" font-size="([\d.]+)"[^>]*textLength="([\d.]+)"[^>]*>([^<]+)</text>',
      ).allMatches(svg);
      final positions = RegExp(
        r'1 0 -?0 -1 ([-\d.]+) ([-\d.]+) cm [\d. ]+rg BT /F\d+ ([\d.]+) Tf',
      ).allMatches(pdf);
      for (final row in rows) {
        bool matches(RegExpMatch m) =>
            (double.parse(m[1]!) - row.bounds.left).abs() < .001 &&
            (double.parse(m[2]!) - row.baseline).abs() < .001 &&
            (double.parse(m[3]!) - row.size).abs() < .001;
        final element = texts.singleWhere(matches);
        expect(element[5], row.text);
        expect(double.parse(element[4]!), closeTo(row.bounds.width, .001));
        expect(positions.any(matches), isTrue, reason: '$row');
      }
    },
  );

  test(
    'PLC rows clear the complete outline and inner marks in every orientation',
    () async {
      await ExportFonts.load();
      for (final kind in [
        DeviceKind.plcIn,
        DeviceKind.plcOut,
        DeviceKind.plcAi,
        DeviceKind.plcAo,
      ]) {
        for (final angle in [0, 90, 180, 270]) {
          for (final mirror in [false, true]) {
            final project = plc(
              'I1\n2',
              kind: kind,
              rotation: angle,
              mirrored: mirror,
            );
            final page = project.pages.single;
            final radius = .25 / SheetTransform(page).mmPerUnit;
            final layout = SchematicLayout(ProjectResolver(project), page);
            final shapes = layout.symbolGraphics['input']!;
            expect(layout.warnings, isEmpty, reason: '$kind $angle $mirror');
            final rows =
                multilineSymbolRows(shapes.whereType<SymbolText>().single)!;
            final paths = shapes.whereType<SymbolPath>();
            final corners = paths.singleWhere((p) => p.closed).points;
            final outline = Rect.fromPoints(
              Offset(corners[0].x, corners[0].y),
              Offset(corners[2].x, corners[2].y),
            ).deflate(radius);
            for (final row in rows) {
              expect(outline.intersect(row.bounds), row.bounds);
              for (final path in paths) {
                final points = [
                  ...path.points,
                  if (path.closed) path.points.first,
                ];
                expect(
                  strokeAreas(points, radius: radius).any(row.bounds.overlaps),
                  isFalse,
                );
              }
            }
          }
        }
      }
    },
  );

  test(
    'unprintable PLC rows with a hidden pin produce an explicit finding',
    () async {
      await ExportFonts.load();
      for (final language in ['cs', 'en']) {
        for (final address in [
          'I\n1\n2\n3\n4',
          'I\n1\n2\n3\n4\n5\n6\n7',
          'I\nWWWWWWWWWW',
        ]) {
          final project = plc(address, language: language);
          final page = project.pages.single;
          final layout = SchematicLayout(ProjectResolver(project), page);
          final item = layout.warnings.single;
          expect(
            (item.code, item.sheetId, item.deviceId, item.componentId),
            ('schematic_plc_address_omitted', 'sheet', 'input', 'module'),
          );
          expect(
            layout.symbolGraphics['input']!.whereType<SymbolText>(),
            isEmpty,
          );
          expect(layout.ports['input'], isEmpty);
          expect(
            layoutDocument(project).pages.single.diagnostics.join(),
            contains('input'),
          );
          final export = ProjectExportService();
          final svg = export.svg(project, options: thick);
          final group =
              svg.split('data-device="input"').last.split('</g>').first;
          expect(group, contains('<path'));
          expect(group, isNot(contains('<text')));
          final pdf = _pdfPage(await export.pdf(project, options: thick));
          expect(
            RegExp(r'BT /F\d+ [\d.]+ Tf').allMatches(pdf),
            hasLength(layout.captionLines['input']!.length),
          );
          final live = LiveFindings(project);
          addTearDown(live.dispose);
          await live.refresh();
          expect(
            live.current!.items.any(
              (f) => f.key.code == item.code && f.deviceId == 'input',
            ),
            isTrue,
          );
        }
      }
    },
  );

  test('canvas, SVG and PDF use every line of the same manual caption', () async {
    await ExportFonts.load();
    final export = ProjectExportService();
    for (final (name, description) in [
      ('-K1', 'Sample function'),
      ('-K\nI', 'Sample function'),
      (
        '-K1',
        'One longer description with enough words to wrap across several lines in the exported drawing',
      ),
    ]) {
      final seed = createBuiltinComponent(
        componentId: 'component',
        deviceId: 'device',
        kind: DeviceKind.coil,
        designation: name,
        position: const Vec2(300, 250),
        description: description,
      );
      final d = seed.device.copyWith(
        rotation: 180,
        mirrored: true,
        labels: DeviceLabels(caption: const Vec2(340, -80)),
      );
      final sheet = Sheet(
        id: 's',
        name: 'S',
        number: '1',
        showFrame: false,
        devices: [d],
      );
      final project = EcadProject(
        id: 'p',
        name: 'Anchors',
        documentLanguage: 'en',
        components: [seed.component],
        pages: [sheet],
      );
      final layout = SchematicLayout(ProjectResolver(project), sheet);
      final center = layout.captions[d.id]!.center;
      expect(center, const Offset(640, 330));
      final lines = [
        ...name.split('\n'),
        seed.component.electrical!.functionById(d.functionId)!.nameFor('en'),
        ...wrapSchematicText(description, 42),
      ];
      final placed = layout.captionLines[d.id]!;
      expect(placed.map((line) => line.text), lines);
      final svg = export.svg(project);
      final pdf = _pdfPage(await export.pdf(project));
      final texts =
          RegExp(
            r'<text x="([^ "]+)[^"]*" y="([^"]+)" font-size="(12|9)"[^>]*>([^<]*)</text>',
          ).allMatches(svg).toList();
      final matrices =
          RegExp(
            r'1 0 -?0 -1 ([\d.]+) ([\d.]+) cm [\d. ]+rg BT /F\d+ (12|9) Tf',
          ).allMatches(pdf).toList();
      Rect block(List<RegExpMatch> entries) {
        final start = entries.indexWhere((m) => m[3] == '12');
        expect(start, isNonNegative);
        final bounds = <Rect>[];
        for (final (i, line) in lines.indexed) {
          final match = entries[start + i];
          if (match.groupCount == 4) expect(match[4], line);
          expect(double.parse(match[1]!), closeTo(placed[i].bounds.left, .001));
          expect(double.parse(match[2]!), closeTo(placed[i].baseline, .001));
          expect(double.parse(match[3]!), placed[i].size);
          final painter = reportTextPainter(
            line,
            double.parse(match[3]!),
            bold: placed[i].bold,
          );
          final baseline = painter.computeDistanceToActualBaseline(
            TextBaseline.alphabetic,
          );
          bounds.add(
            Offset(
                  double.parse(match[1]!),
                  double.parse(match[2]!) - baseline,
                ) &
                painter.size,
          );
          painter.dispose();
        }
        return bounds.reduce((a, b) => a.expandToInclude(b));
      }

      expect((block(texts).center - center).distance, lessThan(.001));
      expect((block(matrices).center - center).distance, lessThan(.001));
    }
  });

  test(
    'jumps exclude nodes, bends, endpoints and self crossings and combine close gaps',
    () {
      const paths = {
        'rail': [Vec2(60, 40), Vec2(0, 40)],
        'one': [Vec2(20, 0), Vec2(20, 80)],
        'two': [Vec2(25, 0), Vec2(25, 80)],
        'end': [Vec2(40, 40), Vec2(40, 80)],
        'node': [Vec2(50, 0), Vec2(50, 80)],
        'elbow': [Vec2(30, 40), Vec2(30, 60), Vec2(35, 60)],
      };
      expect(
        WireJumps.strokes(paths, JumpStyle.none, JumpWire.horizontal),
        isEmpty,
      );
      final jumps = WireJumps.strokes(
        paths,
        JumpStyle.gap,
        JumpWire.horizontal,
        connected: const [Vec2(50, 40)],
      );
      expect(jumps, {
        'rail': const [
          [Vec2(60, 40), Vec2(29, 40)],
          [Vec2(16, 40), Vec2(0, 40)],
        ],
      });
      expect(
        WireJumps.strokes(
          const {
            'loop': [
              Vec2(0, 0),
              Vec2(60, 0),
              Vec2(60, 30),
              Vec2(30, 30),
              Vec2(30, -30),
            ],
          },
          JumpStyle.arc,
          JumpWire.vertical,
        ),
        isEmpty,
      );
    },
  );

  test('a drag keeps remote strokes and updates both sides of crossings', () {
    final page = wiringScene(rail: true, crossing: true).pages.single;
    for (final style in [JumpStyle.gap, JumpStyle.arc, JumpStyle.bridge]) {
      for (final wire in JumpWire.values) {
        final sheet = page.copyWith(
          jumpStyle: style,
          jumpWire: wire,
          corners: [
            ConnectionCorner(
              id: 'outside',
              position: const Vec2(700, 500),
              orientation: CornerOrientation.bottomRight,
            ),
          ],
        );
        final routes = {
          for (final w in sheet.wires) w: SheetRouting(sheet).route(w),
        };
        final base = WireJumps.forSheet(sheet);
        final id = wire == JumpWire.horizontal ? 'rail' : 'drop';
        expect(base.keys, [id]);
        expect(
          WireJumps.forRoutes(
            sheet,
            routes,
            positions: const {'outside': Vec2(710, 510)},
          )[id],
          same(base[id]),
        );
        expect(
          WireJumps.forRoutes(
            sheet,
            routes,
            positions: const {'outside': Vec2(400, 300)},
          ),
          isEmpty,
        );
        for (final remove in sheet.wires) {
          expect(
            WireJumps.forRoutes(sheet, {...routes}..remove(remove)),
            isEmpty,
          );
        }
        for (final delta in [const Vec2(50, 40), const Vec2(-70, -50)]) {
          for (final moved in [
            const {'a', 'c'},
            const {'b', 'd'},
            const {'a', 'b', 'c', 'd'},
          ]) {
            final move = MovePreview(sheet, {
              for (final d in sheet.devices)
                if (moved.contains(d.id)) d.id: d.position + delta,
            });
            expect(move.problem, isNull);
            final expected = WireJumps.strokes(
              {for (final e in move.routes.entries) e.key.id: e.value.points},
              style,
              wire,
            );
            expect(expected, isNotEmpty);
            expect(WireJumps.forRoutes(sheet, move.routes), expected);
            final jumps = WireJumps.forMove(sheet, move);
            for (final w in sheet.wires) {
              expect(jumps[w.id], expected[w.id]);
            }
          }
        }
        expect(WireJumps.forSheet(sheet)[id], same(base[id]));
      }
    }
  });

  for (final style in [JumpStyle.gap, JumpStyle.arc, JumpStyle.bridge]) {
    for (final (over, adjacent) in [
      for (final wire in JumpWire.values) (wire, false),
      if (style == JumpStyle.gap) (JumpWire.horizontal, true),
    ]) {
      testWidgets(
        '$style on $over uses the same strokes on the canvas, SVG and PDF (adjacent $adjacent)',
        (tester) async {
          final base = wiringScene(
            rail: true,
            crossing: true,
            adjacentDrop: adjacent,
          );
          final sheet = base.pages.single.copyWith(
            jumpStyle: style,
            jumpWire: over,
          );
          final project = base.copyWith(pages: [sheet]);
          final horizontal = over == JumpWire.horizontal;
          final id = horizontal ? 'rail' : 'drop';
          final strokes = WireJumps.forSheet(sheet);
          expect(strokes.keys, [id]);
          expect(strokes[id]!, hasLength(style == JumpStyle.gap ? 2 : 1));
          final points = strokes[id]!.expand((stroke) => stroke).toList();
          expect(
            points[1],
            horizontal ? const Vec2(396, 300) : const Vec2(400, 296),
          );
          expect(
            points[points.length - 2],
            horizontal ? Vec2(adjacent ? 409 : 404, 300) : const Vec2(400, 304),
          );
          expect(points.length, switch (style) {
            JumpStyle.bridge => 6,
            JumpStyle.arc => 15,
            _ => 4,
          });
          if (style == JumpStyle.arc) {
            expect(
              points[7],
              horizontal ? const Vec2(400, 296) : const Vec2(404, 300),
            );
          }
          final nets = ConnectivityIndex.build(project);
          expect(
            nets.connected(
              nets.portNodes[sheet.wires.first.from]!,
              nets.portNodes[sheet.wires.last.from]!,
            ),
            isFalse,
          );
          expect(ProjectResolver(project).wirePath(sheet, sheet.wires.first), [
            const Vec2(260, 300),
            const Vec2(540, 300),
          ]);
          await _mount(tester, project);
          final lengths = <double>[];
          expect(
            find
                .descendant(
                  of: find.byType(SchematicCanvas),
                  matching: find.byType(CustomPaint),
                )
                .first,
            paints..everything((method, args) {
              if (method == #drawPath &&
                  ((args.last as Paint).strokeWidth - 1.35).abs() < .001) {
                lengths.addAll(
                  (args.first as Path).computeMetrics().map(
                    (metric) => metric.length,
                  ),
                );
              }
              return true;
            }),
          );
          expect(lengths, contains(280.0));
          lengths.remove(280.0);
          if (adjacent) expect(lengths.remove(280.0), isTrue);
          expect(lengths, hasLength(strokes[id]!.length));
          for (final stroke in strokes[id]!) {
            var length = 0.0;
            for (var i = 1; i < stroke.length; i++) {
              length += stroke[i].distanceTo(stroke[i - 1]);
            }
            expect(lengths.removeAt(0), closeTo(length, .01));
          }
          await tester.runAsync(() async {
            final export = ProjectExportService();
            final svg = export.svg(project);
            final page = _pdfPage(await export.pdf(project));
            for (final stroke in strokes[id]!) {
              final integers = stroke.indexed.where(
                (e) => e.$2.x % 1 == 0 && e.$2.y % 1 == 0,
              );
              for (final (i, p) in integers) {
                expect(svg, contains('${p.x.toInt()},${p.y.toInt()}'));
                expect(
                  page,
                  contains(
                    '${p.x.toInt()} ${p.y.toInt()} ${i == 0 ? 'm' : 'l'}',
                  ),
                );
              }
            }
          });
        },
      );
    }
  }

  test(
    'tee style changes only its dot and a conducting cross always has a dot',
    () async {
      for (final kind in [JunctionKind.tee, JunctionKind.cross]) {
        final source = wiringScene(
          rail: true,
          crossing: kind == JunctionKind.cross,
        );
        final cut =
            JunctionPlacement(
              source,
              's',
              ConnectionCorner(
                id: 'join',
                position: const Vec2(400, 300),
                kind: kind,
              ),
            ).choices().single;
        final base = (ProjectEngine(source)..execute([cut])).project;
        for (final dot in TeeDot.values) {
          final sheet = base.pages.single.copyWith(
            jumpStyle: JumpStyle.arc,
            teeDot: dot,
          );
          final restored = EcadProject.fromJson(
            jsonDecode(jsonEncode(base.copyWith(pages: [sheet])))
                as Map<String, dynamic>,
          );
          final same = restored.pages.single;
          expect(same.teeDot, dot);
          expect(same.jumpStyle, JumpStyle.arc);
          expect(WireJumps.forSheet(same), isEmpty);
          final export = ProjectExportService();
          final svg = export.svg(restored);
          expect(
            svg,
            contains('data-corner="join" points="390,300 400,300 410,300"'),
          );
          final radius =
              kind == JunctionKind.cross
                  ? 3.5
                  : switch (dot) {
                    TeeDot.none => 0,
                    TeeDot.normal => 3.5,
                    TeeDot.large => 5,
                  };
          if (radius == 0) {
            expect(svg, isNot(contains('data-junction="join"')));
          } else {
            expect(
              svg,
              contains('data-junction="join" cx="400" cy="300" r="$radius"'),
            );
          }
          final mono = export.svg(
            restored,
            options: const ExportOptions(mode: PrintMode.monochrome),
          );
          expect(
            RegExp(r'data-corner="join"[^>]+stroke="#000000"').allMatches(mono),
            hasLength(2),
          );
          if (radius > 0) {
            expect(
              mono,
              matches(RegExp(r'data-junction="join"[^>]+fill="#000000"')),
            );
          }
          final page = _pdfPage(await export.pdf(restored));
          expect(page, contains(RegExp(r'390 300 m\s+400 300 l\s+410 300 l')));
        }
      }
    },
  );
  testWidgets('an obstructed wire is marked on the canvas', (tester) async {
    await _mount(tester, _blocked());
    final marks = <Offset>[];
    expect(
      find
          .descendant(
            of: find.byType(SchematicCanvas),
            matching: find.byType(CustomPaint),
          )
          .first,
      paints..everything((method, args) {
        if (method == #drawCircle &&
            args[1] == 7 &&
            (args.last as Paint).color.toARGB32() == 0xffc62828) {
          marks.add(args.first as Offset);
        }
        return true;
      }),
    );
    expect(marks, [const Offset(300, 300)]);
  });

  test('SVG and PDF flag the same blocked section', () async {
    final export = ProjectExportService();
    final project = _blocked();
    final svg = export.svg(project);
    expect(svg, contains('data-no-route="run" transform="translate(300 300)"'));
    expect(
      svg,
      contains('points="300,210 300,400" fill="none" stroke="#c62828"'),
    );
    final page = _pdfPage(await export.pdf(project));
    expect(page, contains('300 300 cm'));
    expect(page, contains(RegExp(r'0 -4 m\s+0 1 l')));
  });

  testWidgets('canvas, SVG and PDF agree on an unpinned detour', (
    tester,
  ) async {
    final project = _blocked(pinned: false);
    final sheet = project.pages.single;
    final path = ProjectResolver(project).wirePath(sheet, sheet.wires.single);
    expect(path.length, greaterThan(2));
    await _mount(tester, project);
    final bounds = <Rect>[];
    expect(
      find
          .descendant(
            of: find.byType(SchematicCanvas),
            matching: find.byType(CustomPaint),
          )
          .first,
      paints..everything((method, args) {
        if (method == #drawPath &&
            ((args.last as Paint).strokeWidth - 1.35).abs() < .001) {
          bounds.add((args.first as Path).getBounds());
        }
        return true;
      }),
    );
    final points = [for (final p in path) Offset(p.x, p.y)];
    expect(bounds.single, (Path()..addPolygon(points, false)).getBounds());
    await tester.runAsync(() => expectExportedGridRoute(project, path));
  });

  testWidgets('the automatic wire stops at the earth lead above the bars', (
    tester,
  ) async {
    await _mount(tester, _earthScene());
    final wires = <Rect>[];
    final bars = <double>[];
    Offset? origin;
    expect(
      find
          .descendant(
            of: find.byType(SchematicCanvas),
            matching: find.byType(CustomPaint),
          )
          .first,
      paints..everything((method, args) {
        if (method == #translate && args.first == 300 && args.last == 410) {
          origin = Offset(args.first as double, args.last as double);
        }
        if (method == #drawLine && origin != null) {
          final a = args[0] as Offset, b = args[1] as Offset;
          if (a.dy == b.dy && a.dx < 0 && b.dx > 0) bars.add(origin!.dy + a.dy);
        }
        if (method == #drawPath &&
            ((args[1] as Paint).strokeWidth - 1.35).abs() < .001) {
          wires.add((args.first as Path).getBounds());
        }
        return true;
      }),
    );
    expect(wires.single, const Rect.fromLTRB(300, 210, 300, 400));
    expect(bars, [410, 412.5, 415]);
    expect(bars, everyElement(greaterThan(wires.single.bottom)));
  });

  test('SVG and PDF stop the wire at the same earth lead', () async {
    final project = _earthScene();
    final export = ProjectExportService();
    final svg = export.svg(project);
    expect(svg, contains('translate(300 410) rotate(0)'));
    expect(svg, contains('M0 -10 L0 0'));
    expect(svg, contains('M-6.25 0 L6.25 0'));
    expect(svg, contains('points="300,210 300,400"'));
    final page = _pdfPage(await export.pdf(project));
    expect(page, contains(RegExp(r'300 210 m\s+300 400 l')), reason: page);
    expect(page, contains('300 410 cm'));
    expect(page, contains(RegExp(r'0 -10 m\s+0 0 l')));
    expect(page, contains(RegExp(r'-6.25 0 m\s+6.25 0 l')));
  });

  test(
    'SVG draws open corners and final wire strokes above labels and masks',
    () {
      final svg = ProjectExportService().svg(maskedScene());
      final wireIndex = svg.indexOf('<polyline points="410,300 540,300"');
      expect(wireIndex, greaterThan(svg.indexOf('>MASK</text>')));
      expect(wireIndex, greaterThan(svg.lastIndexOf('</text>')));
      expect(
        svg,
        contains(
          '<polyline data-corner="c" points="410,300 400,300 400,310" fill="none"',
        ),
      );
      expect(
        RegExp('<polyline points="410,300 540,300"').allMatches(svg),
        hasLength(1),
      );
    },
  );

  test('PDF content paints the final wire after text operators', () async {
    final bytes = await ProjectExportService().pdf(maskedScene());
    final page = _pdfPage(bytes);
    final wire = RegExp(
      r'410(?:\.0+)?\s+300(?:\.0+)?\s+m\s+540(?:\.0+)?\s+300(?:\.0+)?\s+l',
    ).firstMatch(page);
    expect(wire, isNotNull, reason: page);
    expect(wire!.start, greaterThan(page.lastIndexOf('ET')));
  });

  testWidgets(
    'canvas keeps the wire over a text mask and corners stay open paths',
    (tester) async {
      await _mount(tester, maskedScene());
      final events = <String>[];
      Path? corner;
      expect(
        find
            .descendant(
              of: find.byType(SchematicCanvas),
              matching: find.byType(CustomPaint),
            )
            .first,
        paints..everything((method, arguments) {
          if (method == #drawParagraph) events.add('text');
          if (method == #drawPath) {
            final path = arguments[0] as Path, paint = arguments[1] as Paint;
            if (paint.style == PaintingStyle.fill) events.add('mask');
            if ((paint.strokeWidth - 1.35).abs() < 1e-3 &&
                paint.style == PaintingStyle.stroke) {
              events.add('wire');
            }
            if (path.getBounds() == const Rect.fromLTRB(400, 300, 410, 310)) {
              corner = path;
            }
          }
          return true;
        }),
      );
      expect(events.where((v) => v == 'wire'), hasLength(2));
      expect(events.indexOf('wire'), greaterThan(events.lastIndexOf('text')));
      expect(events.indexOf('wire'), greaterThan(events.lastIndexOf('mask')));
      expect(corner, isNotNull);
      final metrics = corner!.computeMetrics().single;
      expect(metrics.isClosed, isFalse);
      expect(metrics.length, closeTo(20, 1e-6));
    },
  );
}

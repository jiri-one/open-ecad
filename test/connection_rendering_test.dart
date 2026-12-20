// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/services/project_export.dart';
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

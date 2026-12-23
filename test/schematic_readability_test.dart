// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-analysis/tests/it/model_crate/text.rs: scaled text bounds.
// openecraft-core/src/render/readability/tests.rs: font metrics, collisions,
// clearance, frame limits and minimum sizes. See THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_layout.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../packages/ecad_core/test/support.dart';

DrawingElement _text(
  String id,
  double x,
  double y, {
  double height = 12,
  double rotation = 0,
  String value = 'Value',
}) => DrawingElement(
  id: id,
  kind: DrawingKind.text,
  position: Vec2(x, y),
  width: 40,
  height: height,
  rotation: rotation,
  fontSize: 24,
  text: value,
);

EcadProject _project(
  List<DrawingElement> graphics, {
  List<Device> devices = const [],
  List<Wire> wires = const [],
  bool frame = false,
}) => syntheticProject(
  id: 'p',
  name: 'Labels',
  pages: [
    Sheet(
      id: 's',
      number: '1',
      name: 'Wiring',
      devices: devices,
      wires: wires,
      graphics: graphics,
      showFrame: frame,
    ),
  ],
);

FrameGeometry _frame(EcadProject project) {
  final s = project.pages.single;
  return layoutFrameGeometry(s.paperSizeMm, resolveSheetFrame(project, s));
}

List<ReadabilityIssue> _issues(
  EcadProject project, {
  double clearance = 1,
  double minimum = 8,
}) => checkReadability(
  ProjectResolver(project),
  project.pages.single,
  _frame(project),
  clearance: clearance,
  minimum: minimum,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  test(
    'wide and narrow designations use the exported font at the drawn size',
    () async {
      final device = block('a', const Vec2(400, 300), PortSide.top).copyWith(
        symbol: PortBlockSpec(
          width: 160,
          height: 50,
          ports: [
            for (final (index, id) in ['WWWW', 'IIII'].indexed)
              BlockPort(
                id: id,
                terminalId: 't$index',
                side: PortSide.top,
                fraction: .25 + .5 * index,
              ),
          ],
        ),
      );
      final project = _project([], devices: [device]);
      final layout = SchematicLayout(
        ProjectResolver(project),
        project.pages.single,
      );
      final labels = layout.ports['a']!;
      final export = ProjectExportService();
      final svg = export.svg(project);
      final font = pw.Font.ttf(
        (await ExportFonts.load()).regular,
      ).getFont(pw.Context(document: PdfDocument()));
      for (final label in labels) {
        final painter = reportTextPainter(label.text, 9);
        expect(label.bounds.width, closeTo(painter.width, 1e-5));
        painter.dispose();
        final pdfWidth = (font.stringMetrics(label.text) * 9).advanceWidth;
        expect(label.lines.single.width, closeTo(pdfWidth, .02));
        final match =
            RegExp(
              '<text x="([^ "]+)[^"]*" [^>]*font-size="9"[^>]*>${label.text}</text>',
            ).firstMatch(svg)!;
        expect(double.parse(match.group(1)!), closeTo(label.bounds.left, 1e-5));
      }
      expect(
        labels.first.bounds.width,
        greaterThan(labels.last.bounds.width * 2),
      );
      expect(await export.pdf(project), isNotEmpty);
    },
  );

  test(
    'scaled text reports each pair once, including exact contact and clearance',
    () {
      List<ReadabilityIssue> at(double distance, {double clearance = 1}) =>
          _issues(
            _project([_text('a', 200, 200), _text('b', 240 + distance, 200)]),
            clearance: clearance,
          );
      for (final delta in [-30.0, 0.0]) {
        final issue = at(delta).single;
        expect({issue.item, issue.other}, {'a', 'b'});
        expect(issue.kind, ReadabilityKind.overlap);
      }
      expect(at(.99999).single.kind, ReadabilityKind.near);
      expect(at(1), isEmpty);
      expect(at(1.00001), isEmpty);
      expect(at(.00001, clearance: 0), isEmpty);
      expect(at(0, clearance: 0).single.kind, ReadabilityKind.overlap);
      final rotated = _text('a', 200, 200, rotation: 90);
      expect(
        _issues(_project([rotated, _text('b', 189, 239)])).single.kind,
        ReadabilityKind.overlap,
      );
      expect(_issues(_project([rotated, _text('b', 189, 242)])), isEmpty);
    },
  );

  test('a text identifies the wire stroke or the symbol it touches', () {
    List<ReadabilityIssue> at(double x, double y) =>
        _issues(
          _project(
            [_text('text', x, y)],
            devices: [
              block('a', const Vec2(100, 300), PortSide.right),
              block('b', const Vec2(500, 300), PortSide.left),
            ],
            wires: [
              Wire(
                id: 'wire',
                from: const TerminalRef(deviceId: 'a', portId: 'port'),
                to: const TerminalRef(deviceId: 'b', portId: 'port'),
              ),
            ],
          ),
        ).where((i) => i.item == 'text').toList();
    final wire = at(300, 300.9).single;
    expect(wire.kind, ReadabilityKind.line);
    expect(wire.other, 'wire');
    expect(at(300, 301.89999).single.kind, ReadabilityKind.near);
    expect(at(300, 301.90001), isEmpty);
    final body = at(60, 300).single;
    expect(body.kind, ReadabilityKind.symbol);
    expect(body.other, 'a');
  });

  for (final frame in [true, false]) {
    test('right and bottom edges are inclusive with frame $frame', () {
      final blank = _project([], frame: frame);
      final area = schematicContent(blank, blank.pages.single);
      List<ReadabilityIssue> at(double dx, double dy) => _issues(
        _project([
          _text('t', area.right - 40 + dx, area.bottom - 12 + dy),
        ], frame: frame),
      );
      expect(at(0, 0), isEmpty);
      expect(at(.0001, 0).single.kind, ReadabilityKind.outside);
      expect(at(0, .0001).single.kind, ReadabilityKind.outside);
      expect(at(-.0001, -.0001), isEmpty);
    });
  }

  test('the title block and margins only apply to visible frames', () {
    final blank = _project([], frame: true);
    final title = _frame(blank).titleBlockRectMm!;
    final start = SheetTransform(blank.pages.single).fromPaperMm(title.topLeft);
    final text = _text('note', start.x + 10, start.y + 5);
    expect(
      _issues(_project([text], frame: true)).single.kind,
      ReadabilityKind.titleBlock,
    );
    expect(_issues(_project([text])), isEmpty);
    final area = schematicContent(blank, blank.pages.single);
    expect(
      _issues(
        _project([_text('note', start.x, area.bottom - 12)], frame: true),
      ),
      isEmpty,
    );
    final left = _text('note', area.left - 5, 200);
    expect(
      _issues(_project([left], frame: true)).single.kind,
      ReadabilityKind.outside,
    );
    expect(_issues(_project([left])), isEmpty);
  });

  test('outside wires without a number identify their endpoints', () {
    final project = _project(
      [],
      devices: [
        block('a', const Vec2(200, 8), PortSide.right),
        block('b', const Vec2(500, 8), PortSide.left),
      ],
      frame: true,
    );
    final page = layoutDocument(project).pages.single;
    expect(
      page.diagnostics,
      contains(
        l10n.sheet(page.number, l10n.outsideUsableFrame('-a:port → -b:port')),
      ),
    );
  });

  test('a manual overrun is reported without adjusting its position', () {
    final d = block(
      'a',
      const Vec2(300, 300),
      PortSide.top,
    ).copyWith(labels: DeviceLabels(caption: const Vec2(-500, 0)));
    final project = _project([], devices: [d]);
    final page = layoutDocument(project).pages.single;
    expect(page.readability.map((i) => i.kind), [
      ReadabilityKind.outside,
      ReadabilityKind.clipped,
    ]);
    expect(page.diagnostics, [
      l10n.sheet(page.number, l10n.outsideUsableFrame('-a')),
      l10n.sheet(page.number, l10n.printOmission(l10n.printClipped('a'))),
    ]);
    expect(
      SchematicLayout(
        ProjectResolver(project),
        page.sheet,
      ).captions['a']!.center,
      const Offset(-200, 300),
    );
  });

  test(
    'only the smallest text per item counts and the floor takes precedence',
    () {
      final project = _project(
        [
          _text('small', 400, 400, height: 10, value: 'A\nB'),
          _text('error', 500, 400, height: 9, value: 'A\nB'),
          _text('ok', 600, 400, height: 10),
        ],
        devices: [block('d', const Vec2(200, 200), PortSide.top)],
      );
      final issues = _issues(project, minimum: 10);
      expect(issues, hasLength(3));
      final sizes = {for (final i in issues) i.item: i.size};
      expect(sizes, {'small': 5, 'error': 4.5, 'd': 9});
      final error = issues.singleWhere((i) => i.item == 'error');
      expect(error.kind, ReadabilityKind.belowFloor);
      expect(error.message, contains(l10n.drawingUnitCount(4.5)));
      expect(error.severity, DiagnosticSeverity.error);
      expect(
        issues
            .where((i) => i.severity == DiagnosticSeverity.warning)
            .map((i) => i.kind),
        everyElement(ReadabilityKind.small),
      );
    },
  );
}

// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/export_options.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_layout.dart';

import 'print_pixels.dart';

EcadProject _matrix(String language) {
  final cs = language == 'cs';
  final devices = <Device>[];
  final components = <Component>[];
  final strips = <TerminalStrip>[];
  void add(Component component, Device device, int orientation) {
    components.add(component);
    devices.add(
      device.copyWith(
        rotation: (orientation % 4) * 90.0,
        mirrored: orientation >= 4,
      ),
    );
  }

  void plc(
    Vec2 position,
    DeviceKind kind,
    int orientation, {
    String address = 'I1\n2',
  }) {
    final id = devices.length;
    final seed = createBuiltinComponent(
      componentId: 'module$id',
      deviceId: 'input$id',
      kind: kind,
      designation: '-A$id',
      position: position,
    );
    final electrical = seed.component.electrical!;
    add(
      seed.component.copyWith(
        electrical: electrical.copyWith(
          terminals: [
            electrical.terminals.single.copyWith(designation: address),
          ],
        ),
      ),
      seed.device.copyWith(
        labels: DeviceLabels(pins: const {'io': PinLabel(hidden: true)}),
      ),
      orientation,
    );
  }

  const kinds = [
    DeviceKind.plcAo,
    DeviceKind.plcAi,
    DeviceKind.plcOut,
    DeviceKind.plcIn,
  ];
  for (var i = 0; i < 8; i++) {
    final x = [688.0, 100, 220, 340, 460, 580, 870, 980][i].toDouble();
    final y = 98.0 + 83 * i;
    for (final (edge, position)
        in [Vec2(x, 28), Vec2(1072, y), Vec2(x, 752), Vec2(28, y)].indexed) {
      plc(position, kinds[(i + edge) % kinds.length], i);
    }
    final coil = createBuiltinComponent(
      componentId: 'relay$i',
      deviceId: 'coil$i',
      kind: DeviceKind.coil,
      designation: '-K$i\n${cs ? 'ŘÍZENÍ' : 'CONTROL'}',
      position: Vec2(200.0 + 210 * (i % 4), 325.0 + 230 * (i ~/ 4)),
      description: cs ? 'Vývod\nZkouška $i' : 'Circuit\nTest $i',
    );
    add(coil.component, coil.device, i);
    final strip = TerminalStrip(
      id: 'strip$i',
      reference: ComponentReference(
        localDesignation: 'X$i\u2028${cs ? 'ŘADA' : 'ROW'}',
      ),
    );
    strips.add(strip);
    final terminal = createTerminalComponent(
      componentId: 'block$i',
      deviceId: 'terminal$i',
      stripId: strip.id,
      number: '7$i\u2028W$i',
      position: Vec2(240.0 + 210 * (i % 4), 440.0 + 220 * (i ~/ 4)),
    );
    add(terminal.component, terminal.device, i);
  }
  plc(const Vec2(200, 200), DeviceKind.plcIn, 0);
  plc(const Vec2(660, 200), DeviceKind.plcIn, 0, address: 'Q9\n${'W' * 37}');
  return EcadProject(
    id: 'matrix',
    name: 'Print',
    documentLanguage: language,
    components: components,
    terminalStrips: strips,
    pages: [
      Sheet(
        id: 'page',
        name: 'Control',
        number: '1',
        paperSizeMm: SizeMm.a4Landscape,
        frame: const FrameChoice.none(),
        devices: devices,
        graphics: [
          DrawingElement(
            id: 'line',
            kind: DrawingKind.path,
            stroke: '#000000',
            position: const Vec2(202, 208.3),
            width: 1,
            height: 4.7,
            path: [
              PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
              PathSegment(verb: PathVerb.lineTo, points: [const Vec2(0, 4.7)]),
            ],
          ),
          DrawingElement(
            id: 'note',
            kind: DrawingKind.text,
            position: const Vec2(780, 14),
            width: 70,
            height: 23,
            fill: '#26374d',
            fontSize: 9,
            text: cs ? 'Poznámka\nČíslo 8' : 'Note\nNumber 8',
          ),
        ],
      ),
    ],
  );
}

Map<String, Object> _regions(DocumentPage page) {
  final sheet = page.sheet;
  final transform = SheetTransform(sheet);
  final layout = page.schematic;
  final rows = <(String, Rect)>[];
  void line(String text, Rect box) {
    if (text.isEmpty) return;
    expect(
      rows.where((r) => r.$2.deflate(.001).overlaps(box)),
      isEmpty,
      reason: '$text $box',
    );
    rows.add((text, box));
  }

  void block(Device device, String code, List<LabelLine> lines) {
    final omitted = page.warnings.where(
      (w) => w.code == code && w.deviceId == device.id,
    );
    if (lines.isEmpty) {
      expect(omitted.single.sheetId, sheet.id);
      expect(omitted.single.componentId, device.componentId);
      expect(page.diagnostics.join(), contains(device.id));
    } else {
      expect(omitted, isEmpty);
      for (final row in lines) {
        line(row.text, row.bounds);
      }
    }
  }

  final note = sheet.graphics.last;
  for (final (i, text) in note.text.split('\n').indexed) {
    line(
      text,
      Rect.fromLTWH(
        note.position.x,
        note.position.y + i * note.height / 2,
        note.width,
        note.height / 2,
      ),
    );
  }
  for (final device in sheet.devices) {
    final id = device.id;
    if (device.symbol is TerminalSymbolSpec) {
      final labels = layout.terminals[id]!;
      expect(labels, hasLength(4));
      block(device, 'schematic_terminal_label_omitted', labels);
      continue;
    }
    for (final pin in layout.ports[id]!) {
      final parts = pin.text.split('\n');
      for (final (i, box) in pin.lines.indexed) {
        line(parts[i], box);
      }
    }
    final caption = layout.captionLines[id]!;
    expect(caption, isNotEmpty);
    block(device, 'schematic_caption_omitted', caption);
    if (device.kind == DeviceKind.coil) {
      expect(caption.length, greaterThanOrEqualTo(4));
      continue;
    }
    final address = layout.addressLines[id] ?? const <LabelLine>[];
    block(device, 'schematic_plc_address_omitted', address);
    if (device == sheet.devices.last ||
        page.minimumWidthMm == 2 && device.rotation % 180 == 0) {
      expect(address, isEmpty);
    } else if (page.minimumWidthMm < 2 || address.isNotEmpty) {
      expect(address.map((row) => row.text), ['I1', '2']);
    }
  }
  expect(
    page.warnings.every((w) => w.code == 'schematic_plc_address_omitted'),
    isTrue,
  );
  List<double> at(Offset p) {
    final v = transform.toPdfPoints(Vec2(p.dx, p.dy));
    return [v.x, v.y];
  }

  return {
    'allText': true,
    'rows': [
      for (final (text, box) in rows)
        [
          text,
          [...at(box.topLeft), ...at(box.bottomRight)],
        ],
    ],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  for (final language in ['cs', 'en']) {
    for (final width in [.25, .50, 2.0]) {
      test(
        'each schematic row clears the complete print ($language, $width mm)',
        () async {
          final project = _matrix(language);
          final options = ExportOptions(
            minimumWidthMm: width,
            mode: PrintMode.monochrome,
          );
          final page = layoutDocument(project, options: options).pages.single;
          final regions = _regions(page);
          final service = ProjectExportService();
          final svg = service.svg(project, options: options);
          final pdf = await service.pdf(project, options: options);
          expect(
            prepareExportLayout(project, options: options).last!.pages.single,
            same(page),
          );
          if (Platform.environment['ECAD_PDF_PYTHON'] != null) {
            await checkPrintPixels(pdf: pdf, svg: svg, pages: [regions]);
          }
        },
      );
    }
  }
}

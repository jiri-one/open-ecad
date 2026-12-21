// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:xml/xml.dart';

Iterable<String> printedRows(String svg) => XmlDocument.parse(svg).descendants
    .whereType<XmlElement>()
    .where((e) => e.name.local == 'text' || e.name.local == 'foreignObject')
    .expand((e) => e.innerText.split(drawingLineBreak))
    .map((s) => s.trim());

void expectPrintedSymbol(String svg, DeviceKind kind) {
  final symbol = ProjectExportService.symbolSvg(kind);
  final definition = definitionFor(kind);
  if (definition.category != SymbolCategory.plc ||
      definition.ports.length != 1) {
    expect(svg, contains(symbol), reason: kind.name);
    return;
  }
  final paths = symbol.split('<text ').first;
  final start = svg.indexOf(paths);
  expect(start, greaterThanOrEqualTo(0), reason: kind.name);
  final group = svg.substring(start + paths.length, svg.indexOf('</g>', start));
  final label = XmlDocument.parse(group).rootElement;
  expect(
    label.innerText,
    definition.graphics.whereType<SymbolText>().single.text,
  );
  final outline = definition.graphics.whereType<SymbolPath>().singleWhere(
    (shape) => shape.closed,
  );
  final x = double.parse(label.getAttribute('x')!);
  final y = double.parse(label.getAttribute('y')!);
  expect(outline.points.any((p) => p.x < x && p.y < y), isTrue);
  expect(outline.points.any((p) => p.x > x && p.y > y), isTrue);
}

Future<List<dynamic>> checkPrintPixels({
  required List<int> pdf,
  required String svg,
  required List<Map<String, Object>> pages,
  bool blank = false,
  String? expectedFailure,
}) async {
  final process = await Process.start(
    Platform.environment['ECAD_PDF_PYTHON']!,
    ['-I', 'test/cabinet_ink.py'],
  );
  final text = process.stdout.transform(utf8.decoder).join();
  final error = process.stderr.transform(utf8.decoder).join();
  process.stdin
    ..writeln(
      jsonEncode({'length': pdf.length, 'blank': blank, 'pages': pages}),
    )
    ..add(pdf)
    ..add(utf8.encode(svg));
  await process.stdin.close();
  if (expectedFailure != null) {
    expect(await process.exitCode, isNot(0));
    expect(await error, contains(expectedFailure));
    return const [];
  }
  expect(await process.exitCode, 0, reason: await error);
  return jsonDecode(await text) as List;
}

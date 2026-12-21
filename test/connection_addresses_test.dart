// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/services/wire_hover_info.dart';

import '../packages/ecad_core/test/address_scene.dart';
import 'localization_test.dart' show pdfText;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) setUpAll(ExportFonts.load);

  for (final language in ['cs', 'en']) {
    for (final variant in AddressCase.values) {
      test(
        'drawing and wire ends use the printed address in $language, ${variant.name}',
        () async {
          final project = addressScene(variant, language);
          final exporter = ProjectExportService();
          for (final order in [
            project.pages,
            project.pages.reversed.toList(),
          ]) {
            final p = project.copyWith(pages: order);
            final resolver = ProjectResolver(p);
            final reports = WiringReports(p);
            final expected = {
              for (final end in reports.ends) end.point.ref: end.point.text,
              for (final c in reports.contacts)
                for (final o in c.occurrences) o.port.ref: c.address,
            };
            for (final sheet in p.pages) {
              final layout = SchematicLayout(resolver, sheet);
              final svg = exporter.svg(p, sheetId: sheet.id);
              for (final d in sheet.devices) {
                final labels = layout.ports[d.id]!;
                expect(labels, hasLength(resolver.ports(d).length));
                for (final label in labels) {
                  final ref = label.port.ref;
                  final address = expected[ref]!;
                  final printed = label.text.replaceAll('\n', ' ');
                  expect(address, endsWith(printed));
                  expect(label.port.address, address);
                  expect(
                    describeWireHoverEndpoint(
                      resolver: resolver,
                      sheet: sheet,
                      endpoint: ref,
                    ).label,
                    address,
                  );
                  for (final line in label.text.split('\n')) {
                    expect(svg, contains('>$line</text>'));
                  }
                }
              }
              for (final marker in sheet.continuations) {
                final text = layout.markerLabels[marker.id]!.names
                    .map((run) => run.text)
                    .join(' ');
                expect(text, expected[ContinuationRef(markerId: marker.id)]);
                expect(svg, contains(text));
              }
            }
          }
          if (!kIsWeb &&
              variant == AddressCase.scope &&
              Platform.environment['ECAD_PDF_PYTHON'] != null) {
            final text = await pdfText(
              await exporter.pdf(project),
              Platform.environment['ECAD_PDF_PYTHON']!,
            );
            expect(text, contains('24 V [A]'));
            expect(text, contains('24 V [B]'));
          }
        },
      );
    }
  }
}

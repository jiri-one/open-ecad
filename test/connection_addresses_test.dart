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

  test('placing a remote paired symbol preserves a locked block drawing', () {
    final part = createBuiltinComponent(
      componentId: 'pair',
      deviceId: 'remote',
      designation: '-XP',
      kind: DeviceKind.plugPair,
      position: const Vec2(480, 300),
    );
    final model = part.component.electrical!;
    final generic = ComponentFunction.fromSymbol(
      id: part.device.functionId,
      kind: null,
      terminalIds: [model.terminals.single.id],
    );
    final source = EcadProject(
      id: 'drawing',
      name: 'Drawing',
      documentLanguage: 'en',
      components: [
        part.component.copyWith(
          electrical: model.copyWith(functions: [generic]),
        ),
      ],
      continuationLinks: const [ContinuationLink(id: 'feed', label: '24 V')],
      pages: [
        suppliedSheet(
          'locked',
          '1',
          blockOccurrence(part.device, id: 'local'),
          'block_port',
          link: 'feed',
        ).copyWith(locked: true),
        Sheet(id: 'blank', number: '2', name: 'Blank'),
      ],
    );
    final engine = ProjectEngine(source);
    String svg() =>
        ProjectExportService().svg(engine.project, sheetId: 'locked');
    final before = svg();
    try {
      engine.execute([AddDevice('blank', part.device)]);
    } on EcadException catch (e) {
      expect(e.code, 'locked_sheet');
    }
    expect(svg() == before, isTrue);
  }, skip: 'Requires protection of printed content on locked sheets.');
  for (final language in ['cs', 'en']) {
    test(
      'visible marker names and block references survive SVG and PDF ($language)',
      () async {
        final exporter = ProjectExportService();
        Future<void> check(
          EcadProject project,
          String sheetId,
          String text,
        ) async {
          expect(
            exporter.svg(project, sheetId: sheetId),
            contains('>$text</text>'),
          );
          if (!kIsWeb && Platform.environment['ECAD_PDF_PYTHON'] != null) {
            expect(
              await pdfText(
                await exporter.pdf(project, sheetId: sheetId),
                Platform.environment['ECAD_PDF_PYTHON']!,
              ),
              contains(text),
            );
          }
        }

        final p = blockReference(language);
        final resolver = ProjectResolver(p);
        const ref = TerminalRef(deviceId: 'landing', portId: 'block_port');
        final label = resolver.addresses.endpoint(ref)!;
        final source = p.pages[1];
        final m = source.continuations.single;
        final cross = SchematicLayout(resolver, source).markerLabels[m.id]!;
        expect(cross.references.map((r) => r.text).join(' '), label);
        await check(p, source.id, label);
        for (final project in visibleSources(language).values) {
          final printed = <String>{};
          final lookup = ProjectResolver(project);
          for (final sheet in project.pages) {
            final marker = sheet.continuations.single;
            final text = SchematicLayout(
              lookup,
              sheet,
            ).markerLabels[marker.id]!.names.map((run) => run.text).join(' ');
            expect(printed.add(printedTextKey(text)), isTrue);
            expect(lookup.endpointByDesignation(null, text).ownerId, marker.id);
            await check(project, sheet.id, text);
          }
        }
      },
    );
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

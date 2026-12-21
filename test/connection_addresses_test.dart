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
import '../packages/ecad_core/test/support.dart' show terminalProject;
import 'localization_test.dart' show pdfText;

Iterable<List<String>> _csvRows(
  EcadProject project,
  BomReportKind kind, {
  bool protected = false,
}) sync* {
  final table = buildWiringTable(project, kind);
  final csv = reportCsv(table.columns, table.rows);
  final cells =
      RegExp(r'"((?:[^"]|"")*)"(?=,|\r\n)')
          .allMatches(csv)
          .map((m) => m[1]!.replaceAll('""', '"'))
          .map(
            (value) =>
                protected
                    ? value
                    : value.replaceFirst(RegExp(r"^'(?=['=+@\-\t\r\n])"), ''),
          )
          .iterator;
  for (final expected in [table.columns, for (final r in table.rows) r.cells]) {
    final row = <String>[];
    for (final _ in expected) {
      expect(cells.moveNext(), isTrue);
      row.add(cells.current);
    }
    expect(
      row,
      protected ? expected.map(csvCellText) : expected,
      reason: kind.name,
    );
    if (!identical(expected, table.columns)) yield row;
  }
  expect(cells.moveNext(), isFalse);
}

void _checkPrinted(
  ProjectReadTools tools,
  String text,
  WireEndpoint ref,
  String sheet,
) {
  final expected = tools.call('get_net', {'endpoint': ref.toJson()})['items'];
  for (final context in [sheet, null]) {
    final reason = '$text ($context)';
    try {
      final result = tools.call('get_net', {
        'designation': text,
        if (context != null) 'sheetId': context,
      });
      expect(result['items'], expected, reason: reason);
    } on AmbiguousPort catch (error) {
      expect(error.candidates, contains(ref), reason: reason);
    }
  }
}

void _checkGlobalNames(EcadProject project) {
  requireValidProject(project);
  final issues = validateProject(
    project,
  ).where((d) => d.code == 'printed_designation_conflict');
  expect(issues, hasLength(2));
  expect(issues.every((d) => d.severity == DiagnosticSeverity.warning), isTrue);
  final resolver = ProjectResolver(project);
  final registry = resolver.addresses;
  final tools = ProjectReadTools(project);
  final exporter = ProjectExportService();
  final names = <String, WireEndpoint>{};
  final sheets = <String, String>{};
  final printed = <String>{};
  final csv = <String>{};
  void add(String name, WireEndpoint ref) {
    for (final form in {name, csvCellText(name)}) {
      expect(
        names.putIfAbsent(printedTextKey(form), () => ref),
        ref,
        reason: form,
      );
    }
  }

  void check(String text) {
    final ref = names[printedTextKey(text)]!;
    _checkPrinted(tools, text, ref, sheets[ref.ownerId]!);
    final matches =
        PropertySearch(
          text,
          caseSensitive: true,
        ).preview(resolver, project.documentLanguage).matches;
    expect(
      matches.map((m) => m.property.endpoint).nonNulls,
      contains(ref),
      reason: text,
    );
  }

  for (final sheet in project.pages) {
    final wire = sheet.wires.single;
    final device = sheet.devices.single;
    final c = resolver.components[device.componentId]!;
    final name = resolver.fullDesignation(c);
    final label = c.terminal == null ? name : resolver.terminalStripLabel(c);
    final potential = registry.endpoint(wire.from)!;
    sheets[wire.from.ownerId] = sheets[wire.to.ownerId] = sheet.id;
    add(potential, wire.from);
    add(name, wire.to);
    add(label, wire.to);
    for (final port in resolver.ports(device)) {
      add(port.address, port.ref);
    }
    final svg = exporter.svg(project, sheetId: sheet.id);
    final texts =
        RegExp(
          r'<text\b[^>]*>([^<]+)</text>',
        ).allMatches(svg).map((m) => m[1]!.replaceAll('&apos;', "'")).toList();
    for (final expected in [label, potential]) {
      final text = texts.firstWhere((value) => value == expected);
      expect(printed.add(text), isTrue, reason: text);
      check(text);
    }
    for (final form in [name, csvCellText(name)]) {
      final results =
          tools.call('list_components', {'designation': form})['items'] as List;
      expect(results.single['componentId'], c.id);
    }
  }
  expect(printed, hasLength(6));
  for (final kind in BomReportKind.wiringReports) {
    for (final row in _csvRows(project, kind, protected: true)) {
      for (final cell in row) {
        if (names.containsKey(printedTextKey(cell))) {
          check(cell);
          csv.add(cell);
        }
      }
    }
  }
  expect(csv, containsAll(printed.map(csvCellText)));
}

void _roundTrip(EcadProject p, bool collision) {
  requireValidProject(p);
  final resolver = ProjectResolver(p);
  final tools = ProjectReadTools(p);
  final owner = <String, WireEndpoint>{};
  final sheetIds = <String, String>{};
  final exporter = ProjectExportService();
  void check(String name, WireEndpoint ref, String sheet) {
    final found =
        resolver.addresses.occurrences(name).map((o) => o.ref).toSet();
    expect(found, contains(ref), reason: name);
    _checkPrinted(tools, name, ref, sheet);
    final hits =
        PropertySearch(name, caseSensitive: true)
            .preview(resolver, p.documentLanguage)
            .matches
            .map((m) => m.property.endpoint)
            .nonNulls;
    expect(hits, unorderedEquals(found), reason: name);
  }

  for (final sheet in p.pages.where((s) => s.wires.isNotEmpty)) {
    final svg = exporter.svg(p, sheetId: sheet.id);
    final wire = sheet.wires.single;
    final label = resolver.addresses.endpoint(wire.from)!;
    final port = resolver.addresses.endpoint(wire.to)!;
    expect(label, isNotEmpty);
    expect(svg, contains('>$label</text>'));
    final items =
        tools.call('get_sheet', {'sheetId': sheet.id})['items'] as List;
    expect(
      items.singleWhere((e) => e['type'] == 'continuation')['label'],
      label,
    );
    check(label, wire.from, sheet.id);
    sheetIds[wire.from.ownerId] = sheetIds[wire.to.ownerId] = sheet.id;
    owner[csvCellText(label)] = wire.from;
    owner[csvCellText(port)] = wire.to;
  }
  expect(owner, hasLength(4));
  final svg = exporter.svg(p, sheetId: 'source');
  final short =
      RegExp(
        r'<text data-continuation="marker_first"[^>]*>([^<]+)</text>',
      ).firstMatch(svg)![1]!;
  expect(short, collision ? '=A-XA:1' : '-XA:1');
  final landing = p.sheetById('first')!.wires.single.to;
  check(short, landing, 'source');
  check(csvCellText(short), landing, 'source');
  final checked = <String>{};
  for (final kind in BomReportKind.wiringReports) {
    for (final row in _csvRows(p, kind, protected: true)) {
      final addresses = switch (kind) {
        BomReportKind.wiring => row.take(2),
        BomReportKind.connectionPoints ||
        BomReportKind.terminals => row.take(1),
        BomReportKind.potentials when row.first.isNotEmpty => row.take(1),
        BomReportKind.labels when row[2].isNotEmpty => row.skip(1).take(2),
        _ => const <String>[],
      };
      for (final text in addresses) {
        expect(owner, contains(text), reason: kind.name);
        final ref = owner[text]!;
        if (checked.add(text)) check(text, ref, sheetIds[ref.ownerId]!);
      }
    }
  }
  expect(checked, unorderedEquals(owner.keys));
}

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

    final other = source.copyWith(
      continuationLinks: const [ContinuationLink(id: 'feed', label: '-XP:1.1')],
      pages: [
        source.pages.first.copyWith(devices: [], wires: []),
        source.pages.last,
      ],
    );
    final markers = ProjectEngine(other);
    final place = AddDevice('blank', part.device);
    expect(
      () => markers.execute([place]),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'locked_sheet'),
      ),
    );
    markers.execute([const SetSheetLocked('locked', false)]);
    markers.execute([place]);
    expect(
      ProjectResolver(markers.project).addresses.continuation('feed'),
      '-XP:1.1 [2]',
    );
  });
  for (final language in ['cs', 'en']) {
    test('a remote device name identifies the right function in $language', () {
      for (final field in ['{device}', '{device.short}']) {
        final p = remoteFunction(language, field);
        requireValidProject(p);
        final source = p.pages.last;
        final landing = p.pages.first.wires.single.to;
        final tools = ProjectReadTools(p);
        final svg = ProjectExportService().svg(p, sheetId: source.id);
        final text =
            RegExp(
              r'<text data-continuation="marker_first"[^>]*>([^<]+)</text>',
            ).firstMatch(svg)![1]!;
        expect(text, '=A-XA:1');
        _checkPrinted(tools, text, landing, source.id);
        final quoted = csvCellText(text);
        final cells = _csvRows(
          p,
          BomReportKind.labels,
          protected: true,
        ).expand((row) => row);
        expect(cells, contains(quoted));
        _checkPrinted(tools, quoted, landing, source.id);
      }
    });

    test(
      'a printed reference resolves from the sheet that shows it in $language',
      () {
        for (final block in [true, false]) {
          for (final pin in ['1', 'A1', 'K7']) {
            final p = localPortShadow(language, pin: pin, block: block);
            requireValidProject(p);
            final source = p.pages.last;
            final landing = p.pages.first.wires.single.to;
            final local = source.wires.single.to;
            final resolver = ProjectResolver(p);
            final tools = ProjectReadTools(p);
            final svg = ProjectExportService().svg(p, sheetId: source.id);
            final text =
                RegExp(
                  r'<text data-continuation="marker_first"[^>]*>([^<]+)</text>',
                ).firstMatch(svg)![1]!;
            expect(text, '=A-XA:$pin');
            _checkPrinted(tools, csvCellText(text), landing, source.id);
            for (final sheetId in [source.id, null]) {
              expect(resolver.endpointByDesignation(sheetId, text), landing);
              expect(
                tools.call('get_net', {
                  'designation': text,
                  if (sheetId != null) 'sheetId': sheetId,
                })['items'],
                tools.call('get_net', {'endpoint': landing.toJson()})['items'],
              );
            }
            final short = '-XA:$pin';
            expect(resolver.endpointByDesignation(source.id, short), local);
            expect(
              () => tools.call('get_net', {'designation': short}),
              throwsA(
                isA<AmbiguousPort>().having(
                  (e) => e.candidates,
                  'candidates',
                  unorderedEquals([local, landing]),
                ),
              ),
            );
            expect(
              PropertySearch(short, caseSensitive: true)
                  .preview(resolver, language)
                  .matches
                  .map((m) => m.property.endpoint)
                  .nonNulls,
              unorderedEquals([landing, local]),
            );
            expect(
              () => resolver.endpointByDesignation(
                source.id,
                text,
                localOnly: true,
              ),
              throwsA(
                isA<EcadException>().having(
                  (e) => e.code,
                  'code',
                  'invalid_port',
                ),
              ),
            );
          }
        }
      },
    );

    test(
      'printed device, strip and potential names stay distinct in $language',
      () {
        for (final accent in [true, false]) {
          for (final block in [true, false]) {
            final p = nameCollision(language, accent: accent, block: block);
            _checkGlobalNames(p);
            _checkGlobalNames(
              p.copyWith(
                components: p.components.reversed.toList(),
                pages: p.pages.reversed.toList(),
                continuationLinks: p.continuationLinks.reversed.toList(),
              ),
            );
          }
        }
      },
    );
    test('SVG and CSV addresses find the same contacts in $language', () {
      for (final (i, label)
          in [
            '24  V',
            '24\u0001 V',
            '24\u2060 V',
            'Větev',
            'Ve\u030ctev',
            '\u200b',
          ].indexed) {
        for (final collision in [false, true]) {
          for (final block in [false, true]) {
            final p = relativeReference(
              language,
              name: label,
              collision: collision,
              block: block,
              scoped: i.isEven,
            );
            _roundTrip(
              block ? p.copyWith(pages: p.pages.reversed.toList()) : p,
              collision,
            );
          }
        }
      }
    });

    test(
      'distinct strip headers keep the same physical tier number in $language',
      () {
        final project = printedForms(language);
        final resolver = ProjectResolver(project);
        final exporter = ProjectExportService();
        final tools = ProjectReadTools(project);
        final headers = <String>{};
        for (final sheet in project.pages.take(2)) {
          final device = sheet.devices.single;
          final component = resolver.components[device.componentId]!;
          final label = resolver.terminalStripLabel(component);
          expect(headers.add(label), isTrue);
          final layout = SchematicLayout(resolver, sheet);
          expect(layout.terminals[device.id]!.map((t) => t.text), [label, '1']);
          final svg = exporter.svg(project, sheetId: sheet.id);
          expect(svg, contains('>$label</text>'));
          expect(svg, contains('>1</text>'));
          final items =
              tools.call('get_sheet', {'sheetId': sheet.id})['items'] as List;
          expect(
            items.singleWhere((r) => r['type'] == 'device')['designation'],
            '$label:1',
          );
          final levels =
              tools.call('list_terminal_levels', {
                    'stripId': component.terminal!.stripId,
                  })['items']
                  as List;
          expect(levels.single['key'], '1');
        }
        final strips = tools.call('list_terminal_strips')['items'] as List;
        expect(strips.map((r) => r['designation']), unorderedEquals(headers));
        final labels = _csvRows(project, BomReportKind.labels);
        for (final name in headers) {
          expect(labels.singleWhere((row) => row[2] == '$name:1')[1], '1');
        }
      },
    );

    test('strip and tier stay separate in SVG and CSV in $language', () {
      final base = terminalProject(const {'pin': Vec2(400, 300)});
      for (final raw in ['X  1', 'X\u200b 1', 'X\u2060 1', 'Xe\u030c']) {
        final strip = base.terminalStrips.single.copyWith(
          reference: ComponentReference(localDesignation: raw),
        );
        final p = base.copyWith(
          documentLanguage: language,
          terminalStrips: [strip],
        );
        final label = printedText('-$raw');
        final layout = SchematicLayout(ProjectResolver(p), p.pages.single);
        expect(layout.terminals['pin']!.map((t) => t.text), [label, '1']);
        final svg = ProjectExportService().svg(p);
        expect(svg, contains('>$label</text>'));
        expect(svg, contains('>1</text>'));
        final tools = ProjectReadTools(p);
        final strips = tools.call('list_terminal_strips')['items'] as List;
        expect(strips.single['designation'], label);
        final levels = tools.call('list_terminal_levels')['items'] as List;
        expect(levels.single['key'], '1');
        final labels = _csvRows(p, BomReportKind.labels).toList();
        expect(labels.map((r) => r[1]), containsAll([label, '1']));
        expect(labels.singleWhere((r) => r[2] == '$label:1')[1], '1');
      }
    });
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
            contains('>${text.replaceAll("'", '&apos;')}</text>'),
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

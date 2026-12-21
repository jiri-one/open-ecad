// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-core/src/render/tests.rs and
// crates/openecraft-pdf/src/pdf/tests.rs. See THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/export_options.dart';
import 'package:open_ecad/services/mounting_annotations.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_layout.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:pdf/pdf.dart';

import '../packages/ecad_core/test/contact_image_fixture.dart';
import 'function_reference_fixture.dart';
import 'localization_test.dart' show pdfText;
import 'mounting_navigation_test.dart' show navigationProject;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  final exporter = ProjectExportService();

  test(
    'each row and both changeover columns link to the exact PDF occurrence',
    () async {
      for (final form in ContactImageForm.values) {
        final project = contactProject(
          image: ContactImageSettings(
            form: form,
            place: ContactImagePlace.bottom,
          ),
        );
        final sheet = project.pages.first;
        final layout = SchematicLayout(ProjectResolver(project), sheet);
        final image = layout.contactImages['dev_coil']!;
        final pdf = _PdfNavigation(await exporter.pdf(project));
        final bytes = await exporter.pdf(
          project,
          options: const ExportOptions(sheetIds: {'control'}),
        );
        final partial = _PdfNavigation(bytes);
        if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
          final text = await pdfText(bytes, python);
          expect(text, contains('Spare'));
          expect(text.contains('1 3 5'), form == ContactImageForm.mirror);
        }
        final region = _paperRect(sheet, image.bounds);
        final links = pdf.links.where(
          (l) => l.page == 0 && region.contains(l.rect.center),
        );
        expect(
          links.map((l) => l.target),
          unorderedEquals([
            'dev_power',
            'dev_open',
            'dev_closed',
            'dev_change',
            if (form == ContactImageForm.cross) 'dev_change',
          ]),
        );
        expect(partial.links.where((l) => region.overlaps(l.rect)), isEmpty);
        for (final row in image.references) {
          final center = _paperRect(sheet, row.bounds).center;
          final hit = links.singleWhere((link) => link.rect.contains(center));
          expect(hit.target, row.target.device.id);
          _expectDestination(
            pdf,
            hit.target,
            1,
            row.target.sheet,
            row.target.device.position,
          );
        }
      }
    },
  );

  test(
    'hidden references leave no text, reserved space or links in any output',
    () async {
      final seed = relayViews();
      for (final (visible, image, expected) in [
        (false, false, <String>[]),
        (false, true, ['dev_contact', 'other']),
        (true, true, ['copy2', 'copy1', 'dev_contact', 'other']),
      ]) {
        final p = seed.copyWith(
          referenceSettings: ReferenceSettings(
            showReferences: visible,
            automaticContactImages: image,
          ),
        );
        final page = p.pages.first;
        final layout = SchematicLayout(ProjectResolver(p), page);
        const id = 'dev_coil';
        expect(layout.contactImages.containsKey(id), image);
        expect(layout.captionAreas[id] == layout.captions[id], !visible);
        final rows = layout.references[id]!;
        expect(rows.map((r) => r.target.device.id), expected);
        if (!visible) expect(rows.every((r) => r.contactImage), isTrue);
        final svg = exporter.svg(p, sheetId: page.id);
        expect(
          RegExp(
            r'data-cross-reference="([^"]+)"',
          ).allMatches(svg).map((m) => m[1]),
          expected,
        );
        final pdf = _PdfNavigation(await exporter.pdf(p));
        expect(
          pdf.links.where((l) => l.page == 0).map((l) => l.target),
          unorderedEquals(expected),
        );
        expect(
          ProjectQueries(p).referenceRows(id).map((r) => r['deviceId']),
          expected,
        );
      }
      final alone = seed.copyWith(pages: [seed.pages.first]);
      final layout = SchematicLayout(ProjectResolver(alone), alone.pages.first);
      expect(layout.references['dev_coil'], isEmpty);
      expect(layout.captionAreas['dev_coil'], layout.captions['dev_coil']);
      expect(
        exporter.svg(alone, sheetId: 'control'),
        isNot(contains('data-cross-reference')),
      );
      expect(_PdfNavigation(await exporter.pdf(alone)).links, isEmpty);
    },
  );

  test('automatic reference rows at sheet edges stay on the PDF', () async {
    final seed = relayViews();
    final first = seed.pages.first;
    for (final point in const [
      Vec2(460, 750),
      Vec2(1060, 750),
      Vec2(1060, 40),
      Vec2(60, 40),
    ]) {
      final coil = first.devices.single.copyWith(
        position: point,
        labels: const DeviceLabels.automatic(),
      );
      final sheet = first.copyWith(devices: [coil]);
      final project = seed.copyWith(pages: [sheet, ...seed.pages.skip(1)]);
      requireValidProject(project);
      expect(frameAddress(project, sheet, point, clamp: false), isNotNull);
      final layout = SchematicLayout(ProjectResolver(project), sheet);
      final pdf = _PdfNavigation(await exporter.pdf(project));
      final links = pdf.links.where((l) => l.page == 0);
      expect(
        links.map((l) => l.target),
        unorderedEquals(['dev_contact', 'other', 'copy1', 'copy2']),
      );
      final caption = layout.captionAreas[coil.id]!;
      final content = schematicContent(project, sheet).inflate(1e-6);
      expect(content.intersect(caption), caption);
      expect(caption.overlaps(symbolBounds(coil)), isFalse);
      for (final row in layout.references[coil.id]!) {
        final center = _paperRect(sheet, row.bounds).center;
        final hit = links.singleWhere((link) => link.rect.contains(center));
        expect(hit.target, row.target.device.id);
      }
    }
  });

  test(
    'each wrapped function row keeps its own PDF destination across transforms',
    () async {
      for (final angle in [0.0, 90.0, 180.0, 270.0]) {
        for (final mirror in [false, true]) {
          final project = relayViews(
            rotation: angle,
            mirrored: mirror,
            wrap: true,
          );
          final resolver = ProjectResolver(project);
          final pdf = _PdfNavigation(await exporter.pdf(project));
          for (final (index, sheet) in project.pages.indexed) {
            final layout = SchematicLayout(resolver, sheet);
            final links = pdf.links.where((l) => l.page == index);
            final rows = layout.references.values.expand((rows) => rows);
            expect(links.length, rows.length);
            for (final device in sheet.devices) {
              _expectDestination(pdf, device.id, index, sheet, device.position);
            }
            for (final row in rows) {
              final area = _paperRect(sheet, row.bounds);
              expect(
                links
                    .where((l) => l.rect.contains(area.center))
                    .map((l) => l.target),
                [row.target.device.id],
                reason:
                    '$angle, $mirror, ${row.sourceId} to ${row.target.device.id}',
              );
            }
          }
          final coilLinks =
              pdf.links.where((l) => l.page == 0).toList()
                ..sort((a, b) => b.rect.center.dy.compareTo(a.rect.center.dy));
          expect(coilLinks.take(2).map((l) => l.target), [
            'dev_contact',
            'other',
          ]);
          for (final id in ['copy1', 'copy2']) {
            expect(
              coilLinks.where((l) => l.target == id).length,
              greaterThan(1),
            );
          }
        }
      }
    },
  );

  test(
    'omitted function drawings have no active rectangle in a partial PDF',
    () async {
      final project = relayViews();
      final pdf = _PdfNavigation(
        await exporter.pdf(
          project,
          options: const ExportOptions(sheetIds: {'control', 'overview'}),
        ),
      );
      final first = project.pages.first;
      final rows =
          SchematicLayout(
            ProjectResolver(project),
            first,
          ).references['dev_coil']!;
      expect(rows, hasLength(4));
      for (final row in rows) {
        final center = _paperRect(first, row.bounds).center;
        final hits = pdf.links.where(
          (l) => l.page == 0 && l.rect.contains(center),
        );
        if (row.target.sheet.id == 'contacts') {
          expect(hits, isEmpty);
        } else {
          expect(hits.single.target, row.target.device.id);
          _expectDestination(
            pdf,
            hits.single.target,
            1,
            project.pages.last,
            row.target.device.position,
          );
        }
      }
    },
  );

  EcadProject group(int pages, int count, {ContinuationMarker? source}) =>
      EcadProject(
        id: 'drawing',
        name: 'Drawing',
        continuationLinks: const [ContinuationLink(id: 'line', label: 'L1')],
        pages: [
          for (int i = 0; i < pages; i++)
            Sheet(
              id: 's$i',
              number: 'S-$i',
              name: 'Sheet $i',
              continuations: [
                for (int j = 0; j < count; j++)
                  if (i == 0 && j == 0 && source != null)
                    source
                  else
                    ContinuationMarker(
                      id: 'm$i-$j',
                      linkId: 'line',
                      position: Vec2(175 + j % 5 * 180.0, 170 + j ~/ 5 * 240.0),
                    ),
              ],
            ),
        ],
      );
  test('selected PDF pages link only to other included destinations', () async {
    final project = group(4, 1);
    final pdf = _PdfNavigation(
      await exporter.pdf(
        project,
        options: const ExportOptions(sheetIds: {'s3', 's1'}),
      ),
    );
    expect(pdf.pages, hasLength(2));
    expect(pdf.destinations.keys.toSet(), {'m1-0', 'm3-0'});
    expect(pdf.destinations['m1-0']!.page, 0);
    expect(pdf.destinations['m3-0']!.page, 1);
    expect(pdf.links.map((link) => (link.page, link.target)).toSet(), {
      (0, 'm3-0'),
      (1, 'm1-0'),
    });
  });

  test(
    'diagonal references on adjacent lines have disjoint PDF targets',
    () async {
      for (final angle in [45, 135, 225, 315, 20, 78]) {
        final project = group(
          3,
          1,
          source: ContinuationMarker(
            id: 'source',
            linkId: 'line',
            position: const Vec2(530, 360),
            referenceAnchor: const Vec2(0, 100),
            referenceAngle: angle,
            referenceFormat: 'ABCDEFGHIJKLMNOPQRSTUVWXYZ01234567-{page}',
          ),
        );
        final sheet = project.pages.first;
        final layout = SchematicLayout(ProjectResolver(project), sheet);
        final runs = layout.markerLabels['source']!.references;
        expect(runs, hasLength(2));
        final links = _PdfNavigation(
          await exporter.pdf(project),
        ).links.where((link) => link.page == 0);
        for (final run in runs) {
          for (final fraction in [-.42, -.2, 0, .2, .42]) {
            final p =
                run.center +
                Offset.fromDirection(run.radians, run.size.width * fraction);
            final pt = _paperPoint(sheet, Vec2(p.dx, p.dy));
            expect(
              links
                  .where((l) => l.rect.contains(Offset(pt.x, pt.y)))
                  .map((l) => l.target)
                  .toSet(),
              {run.target!.marker.id},
              reason: '$angle $fraction',
            );
          }
        }
        for (final a in links) {
          expect(
            links.where((b) => b.target != a.target && a.rect.overlaps(b.rect)),
            isEmpty,
          );
        }
      }
    },
  );
  test(
    'a requested side outside the page falls back to visible text and PDF links',
    () async {
      final project = group(
        3,
        1,
        source: const ContinuationMarker(
          id: 'source',
          linkId: 'line',
          position: Vec2(530, 8),
          textSide: ContinuationSide.above,
        ),
      );
      final sheet = project.pages.first;
      final label =
          SchematicLayout(
            ProjectResolver(project),
            sheet,
          ).markerLabels['source']!;
      final paper = schematicContent(project, sheet);
      expect(label.referenceBounds.top, greaterThanOrEqualTo(paper.top));
      expect(label.nameBounds.top, greaterThanOrEqualTo(paper.top));
      expect(label.nameBounds.overlaps(label.referenceBounds), isFalse);
      final pdf = _PdfNavigation(await exporter.pdf(project));
      expect(
        pdf.links.where((l) => l.page == 0).map((l) => l.target),
        unorderedEquals(['m1-0', 'm2-0']),
      );
    },
  );
  test(
    'dense references stay on paper and every marker is reachable in both directions',
    () async {
      final project = group(20, 5);
      final resolver = ProjectResolver(project);
      final pdf = _PdfNavigation(await exporter.pdf(project));
      final graph = <String, Set<String>>{};
      for (final (index, sheet) in project.pages.indexed) {
        final paper = schematicContent(project, sheet);
        final layout = SchematicLayout(resolver, sheet);
        final links = pdf.links.where((l) => l.page == index);
        for (final m in sheet.continuations) {
          final runs = layout.markerLabels[m.id]!.references;
          final targets = graph[m.id] = <String>{};
          for (final run in runs) {
            expect(run.bounds.intersect(paper), run.bounds);
            final p = _paperPoint(sheet, Vec2(run.center.dx, run.center.dy));
            final hit = links.singleWhere(
              (l) => l.rect.contains(Offset(p.x, p.y)),
            );
            expect(hit.target, run.target!.marker.id);
            targets.add(hit.target);
          }
        }
      }
      for (final from in graph.keys) {
        final seen = <String>{};
        final queue = [from];
        while (queue.isNotEmpty) {
          final id = queue.removeLast();
          if (seen.add(id)) queue.addAll(graph[id]!);
        }
        expect(seen, hasLength(100));
      }
    },
  );

  test('drawing, SVG and PDF agree on the order of auxiliary links', () async {
    final demo = DemoProject.create();
    final first = demo.pages.first;
    final second = demo.pages[1];
    final devices = [
      second.devices.first.copyWith(isMainFunction: true),
      second.devices.last,
      second.devices.first.copyWith(
        id: 'a_contact',
        position: const Vec2(700, 500),
      ),
    ];
    const expected = ['dev_contact', 'dev_reference', 'a_contact'];
    for (final order in [devices, devices.reversed.toList()]) {
      final project = demo.copyWith(
        pages: [first, second.copyWith(devices: order)],
      );
      final layout = SchematicLayout(ProjectResolver(project), first);
      final links = layout.references['dev_coil']!;
      expect(links.map((r) => r.target.device.id), expected);
      final svg = exporter.svg(project, sheetId: first.id);
      expect(
        RegExp(
          r'data-cross-reference="([^"]+)"',
        ).allMatches(svg).map((m) => m[1]),
        expected,
      );
      final pdf = _PdfNavigation(await exporter.pdf(project));
      final rows =
          pdf.links
              .where((r) => r.page == 0 && expected.contains(r.target))
              .toList()
            ..sort((a, b) => b.rect.center.dy.compareTo(a.rect.center.dy));
      expect(rows.map((r) => r.target), expected);
    }
  });

  test(
    'PDF links resolve across derived pages and mixed paper transforms',
    () async {
      final project = _project();
      final before = jsonEncode(project.toJson());
      final layout = layoutDocument(project);
      expect(layout.pages.length, greaterThan(project.pages.length));
      final bytes = await exporter.pdf(project);
      final pdf = _PdfNavigation(bytes);
      expect(pdf.pages.length, layout.pages.length);
      for (var i = 0; i < layout.pages.length; i++) {
        final sheet = layout.pages[i].sheet;
        for (final device in sheet.devices) {
          _expectDestination(pdf, device.id, i, sheet, device.position);
        }
        for (final marker in sheet.continuations) {
          _expectDestination(pdf, marker.id, i, sheet, marker.position);
        }
      }
      final first = project.pages.first;
      final pair =
          pdf.links.where((l) => l.page == 0 && l.target == 'peer').single;
      final run =
          SchematicLayout(
            ProjectResolver(project),
            first,
          ).markerLabels['pair-source']!.references.single;
      expect(run.target!.marker.id, 'peer');
      _expectRect(pair.rect, _paperRect(first, run.bounds));
      expect(
        pdf.links.where((l) => l.page == 0).map((l) => l.target),
        containsAll(['same-b', 'same-a', 'peer', 'main', 'terminal-2']),
      );
      expect(pdf.links.map((l) => l.target), isNot(contains('orphan')));
      expect(jsonEncode(project.toJson()), before);
      const directory = String.fromEnvironment('EXPORT_QA_DIR');
      if (directory.isNotEmpty) {
        Directory(directory).createSync(recursive: true);
        File('$directory/navigation.pdf').writeAsBytesSync(bytes);
      }
    },
  );

  test(
    'a contact links to the main coil, which also links to its other views',
    () async {
      final project = _project();
      final pdf = _PdfNavigation(await exporter.pdf(project));
      final first = pdf.links.where((l) => l.page == 0).toList();
      expect(first.where((l) => l.target == 'repeat'), isEmpty);
      for (final id in ['main', 'terminal-2']) {
        expect(first.where((l) => l.target == id), isNotEmpty);
      }
      final mainPage = layoutDocument(
        project,
      ).pages.indexWhere((p) => p.sheet.id == 'second');
      expect(
        pdf.links.where((l) => l.page == mainPage && l.target == 'aux'),
        isNotEmpty,
      );
      expect(
        pdf.links.where((l) => l.page == mainPage && l.target == 'repeat'),
        isNotEmpty,
      );
      final source = project.pages.first.devices.first;
      final sourcePoint = _paperPoint(project.pages.first, source.position);
      for (final link in first.where((l) => l.target == 'main')) {
        expect(
          link.rect.contains(Offset(sourcePoint.x, sourcePoint.y)),
          isFalse,
        );
        expect(link.rect.height, lessThan(15));
      }
    },
  );

  test(
    'single-sheet export links every local peer and omits excluded sheets',
    () async {
      final project = _project();
      final pdf = _PdfNavigation(await exporter.pdf(project, sheetId: 'first'));
      expect(pdf.pages, hasLength(1));
      expect(pdf.links.map((l) => l.target).toSet(), {
        'same-a',
        'same-b',
        'terminal-2',
        'terminal-local-copy',
      });
      expect(pdf.destinations.keys, isNot(contains('peer')));
      final first = project.pages.first;
      final ambiguous = project.copyWith(
        pages: [
          first.copyWith(
            continuations: [
              ...first.continuations,
              const ContinuationMarker(
                id: 'same-c',
                linkId: 'local',
                position: Vec2(800, 450),
              ),
            ],
          ),
          ...project.pages.skip(1),
        ],
      );
      final ambiguousPdf = _PdfNavigation(
        await exporter.pdf(ambiguous, sheetId: 'first'),
      );
      expect(ambiguousPdf.links.map((l) => l.target).toSet(), {
        'same-a',
        'same-b',
        'same-c',
        'terminal-2',
        'terminal-local-copy',
      });
      for (final id in ['same-a', 'same-b', 'same-c']) {
        expect(ambiguousPdf.links.where((l) => l.target == id), hasLength(2));
        expect(exporter.svg(ambiguous), contains('data-continuation="$id"'));
      }
    },
  );

  test(
    'multi-target continuation labels retain separate links through wrapping',
    () async {
      final source = _project();
      final project = source.copyWith(
        pages: [
          ...source.pages,
          Sheet(
            id: 'third',
            name: 'Long reference',
            number: '3',
            structure: StructureContext(functionPath: ['LONG_REFERENCE_' * 4]),
            continuations: const [
              ContinuationMarker(
                id: 'third-peer',
                linkId: 'pair',
                position: Vec2(600, 200),
              ),
            ],
          ),
        ],
      );
      final pdf = _PdfNavigation(await exporter.pdf(project));
      final fragments =
          pdf.links
              .where((l) => l.page == 0 && l.target == 'third-peer')
              .toList();
      expect(fragments.length, greaterThanOrEqualTo(2));
      expect(fragments.map((l) => l.rect.top).toSet().length, greaterThan(1));
      for (final (i, piece) in fragments.indexed) {
        expect(
          fragments.skip(i + 1).any((other) => piece.rect.overlaps(other.rect)),
          isFalse,
        );
      }
      expect(
        pdf.links.where((l) => l.page == 0 && l.target == 'peer'),
        hasLength(1),
      );
      expect(pdf.destinations['third-peer']!.page, pdf.pages.length - 1);
    },
  );

  test(
    'rotated and manually placed references link each printed fragment to its marker',
    () async {
      final base = _project();
      final first = base.pages.first;
      for (final manual in [false, true]) {
        final source = first.continuations.first
            .placeTexts(along: true)
            .copyWith(
              referenceAnchor: manual ? const Vec2(100, 50) : null,
              referenceFormat: '{page}.{column}',
            );
        final project = base.copyWith(
          pages: [
            first.copyWith(
              continuations: [source, ...first.continuations.skip(1)],
            ),
            ...base.pages.skip(1),
            for (int i = 3; i <= 5; i++)
              Sheet(
                id: 'extra$i',
                name: 'Extra',
                number: '$i',
                continuations: [
                  ContinuationMarker(
                    id: 'peer$i',
                    linkId: 'pair',
                    position: const Vec2(500, 200),
                  ),
                ],
              ),
          ],
        );
        final pdf = _PdfNavigation(await exporter.pdf(project));
        final links =
            SchematicLayout(
              ProjectResolver(project),
              project.pages.first,
            ).markerLabels[source.id]!.references;
        expect(links.map((r) => r.target!.marker.id), [
          'peer',
          'peer3',
          'peer4',
          'peer5',
        ]);
        final svg = exporter.svg(project, sheetId: first.id);
        for (final run in links) {
          final id = run.target!.marker.id;
          final link = pdf.links.singleWhere(
            (l) => l.page == 0 && l.target == id,
          );
          _expectRect(link.rect, _paperRect(first, run.bounds));
          expect(link.rect.height, greaterThan(link.rect.width));
          expect(
            pdf.destinations[id]!.page,
            layoutDocument(
              project,
            ).pages.indexWhere((p) => p.sheet.id == run.target!.sheet.id),
          );
          expect(svg, contains('rotate(-90)"><text data-continuation="$id"'));
        }
      }
    },
  );

  test('PDF clips clickable labels at the page edge', () async {
    final source = _project();
    final first = source.pages.first;
    final marker = first.continuations.first;
    final width =
        SchematicLayout(
          ProjectResolver(source),
          first,
        ).markerLabels[marker.id]!.referenceBounds.width;
    final project = source.copyWith(
      pages: [
        first.copyWith(
          continuations: [
            marker.copyWith(
              referenceAnchor: marker.labelTransform.toLocal(
                Vec2(1198 + width / 2, 200),
              ),
            ),
            ...first.continuations.skip(1),
          ],
        ),
        ...source.pages.skip(1),
      ],
    );
    final pdf = _PdfNavigation(await exporter.pdf(project));
    final link = pdf.links.singleWhere(
      (l) => l.page == 0 && l.target == 'peer',
    );
    expect(
      link.rect.right,
      closeTo(first.paperSizeMm.width * PdfPageFormat.mm, .001),
    );
    expect(link.rect.width, lessThan(2));
  });

  test(
    'report and mounting PDF targets follow the same draft filter',
    () async {
      final seed = navigationProject();
      for (final explicit in [false, true]) {
        for (final include in [false, true]) {
          final project = seed.copyWith(
            sheetProfiles: const [
              SheetProfile(
                id: 'draft',
                name: 'Draft',
                base: SheetType.multiLine,
                analysed: false,
              ),
            ],
            referenceSettings: ReferenceSettings(includeDrafts: include),
            pages: [
              for (final sheet in seed.pages)
                if (sheet.id == 'auxiliary')
                  sheet.copyWith(
                    profileId: 'draft',
                    devices: [
                      sheet.devices.single.copyWith(
                        mode: OccurrenceMode.wiring,
                        isMainFunction: explicit,
                      ),
                    ],
                  )
                else if (sheet.id == 'schematic')
                  sheet.copyWith(
                    devices: [
                      sheet.devices.single.copyWith(isMainFunction: false),
                    ],
                  )
                else
                  sheet,
            ],
          );
          final expected = include ? 'aux' : 'main';
          final document = layoutDocument(project);
          final pdf = _PdfNavigation(await exporter.pdf(project));
          for (final id in ['mounting', 'report']) {
            final index = document.firstPageFor(id).index;
            final links = pdf.links.where((l) => l.page == index);
            expect(links.map((l) => l.target).where({'main', 'aux'}.contains), [
              expected,
            ]);
          }
        }
      }
    },
  );

  test(
    'mounting and terminal plans link exact labels to designated schematic identities',
    () async {
      final project = _project();
      final resolver = ProjectResolver(project);
      final layout = layoutDocument(project);
      final pdf = _PdfNavigation(await exporter.pdf(project));
      for (final sheet in project.pages.where((p) => p.mountingView != null)) {
        final page = layout.pages.indexWhere((p) => p.sheet.id == sheet.id);
        final links = pdf.links.where((l) => l.page == page).toList();
        expect(links.map((l) => l.target).toSet(), {
          'main',
          'terminal-1',
          'terminal-2',
        });
        final annotations = layoutMountingAnnotations(resolver, sheet);
        expect(annotations.any((a) => a.rotated), isTrue);
        final placements =
            resolver.layouts[sheet.mountingView!.layoutId]!.placements;
        for (final annotation in annotations) {
          final placement = placements.singleWhere(
            (p) => p.id == annotation.placementId,
          );
          final target = resolver.navigationTarget(placement.componentId);
          if (target == null) continue;
          final viewport = sheet.mountingView!.viewport;
          final bounds = annotation.bounds.intersect(
            Rect.fromLTWH(
              viewport.x,
              viewport.y,
              viewport.width,
              viewport.height,
            ),
          );
          _expectRect(
            links.singleWhere((l) => l.target == target.device.id).rect,
            _paperRect(sheet, bounds),
          );
        }
      }
      expect(resolver.navigationTarget('relay')!.device.id, 'main');
      expect(
        resolver.navigationTarget('relay')!.device.mode,
        OccurrenceMode.reference,
      );
      expect(resolver.navigationTarget('ambiguous'), isNull);
      expect(
        _PdfNavigation(await exporter.pdf(project, sheetId: 'mounting')).links,
        isEmpty,
      );
    },
  );

  test(
    'component report fragments use paper coordinates and omit unresolved rows',
    () async {
      final project = _project();
      final resolver = ProjectResolver(project);
      final document = layoutDocument(project);
      final pdf = _PdfNavigation(await exporter.pdf(project));
      final sheet = project.sheetById('bom')!;
      final layout = layoutReport(project, sheet);
      var count = 0;
      for (final report in layout.pages) {
        final page = document.pages.indexWhere(
          (p) => p.sheet.id == sheet.id && p.report!.index == report.index,
        );
        final links = pdf.links.where((l) => l.page == page).toList();
        final expected = layoutReportNavigationLinks(resolver, layout, report);
        expect(links.length, expected.length);
        for (var i = 0; i < expected.length; i++) {
          expect(links[i].target, expected[i].target.device.id);
          final b = expected[i].bounds;
          _expectRect(
            links[i].rect,
            Rect.fromLTRB(
              b.left * PdfPageFormat.mm,
              (sheet.paperSizeMm.height - b.bottom) * PdfPageFormat.mm,
              b.right * PdfPageFormat.mm,
              (sheet.paperSizeMm.height - b.top) * PdfPageFormat.mm,
            ),
          );
          count++;
        }
      }
      expect(count, greaterThanOrEqualTo(3));
      expect(
        _PdfNavigation(await exporter.pdf(project, sheetId: 'bom')).links,
        isEmpty,
      );
    },
  );

  test(
    'missing model references fail validation instead of exporting broken links',
    () async {
      final project = _project();
      await expectLater(
        exporter.pdf(project.copyWith(continuationLinks: const [])),
        throwsA(isA<EcadException>()),
      );
      final source = project.pages.first;
      await expectLater(
        exporter.pdf(
          project.copyWith(
            pages: [
              source.copyWith(
                devices: [source.devices.first.copyWith(componentId: 'absent')],
              ),
              ...project.pages.skip(1),
            ],
          ),
        ),
        throwsA(isA<EcadException>()),
      );
    },
  );
}

EcadProject _project() {
  final relay = createBuiltinComponent(
    componentId: 'relay',
    deviceId: 'aux',
    kind: DeviceKind.coil,
    designation: '-K1',
    position: const Vec2(150, 300),
  );
  final contact = createBuiltinComponent(
    componentId: 'relay',
    deviceId: 'aux',
    kind: DeviceKind.contactNo,
    designation: '-K1',
    position: relay.device.position,
  );
  final terminals = [
    for (var i = 1; i <= 2; i++)
      createTerminalComponent(
        componentId: 'terminal-component-$i',
        deviceId: 'terminal-$i',
        stripId: 'strip',
        number: '$i',
        position: Vec2(500, 170.0 + i * 100),
      ),
  ];
  final ambiguous = Component(
    id: 'ambiguous',
    designation: '-K2',
    mountingSizeOverrideMm: const DimensionsMm(width: 20, height: 30),
    electrical: ElectricalModel(
      terminals: const [],
      functions: [
        ComponentFunction(
          id: 'function-a',
          name: 'Auxiliary A',
          terminalIds: const [],
        ),
        ComponentFunction(
          id: 'function-b',
          name: 'Auxiliary B',
          terminalIds: const [],
        ),
      ],
    ),
  );
  return EcadProject(
    id: 'project',
    name: 'Synthetic PDF navigation',
    components: [
      relay.component.copyWith(
        mountingSizeOverrideMm: const DimensionsMm(width: 50, height: 70),
        electrical: ElectricalModel(
          terminals: [
            ...relay.component.electrical!.terminals,
            ...contact.component.electrical!.terminals,
          ],
          functions: [
            ...relay.component.electrical!.functions,
            ...contact.component.electrical!.functions,
          ],
        ),
      ),
      for (final seed in terminals)
        seed.component.copyWith(
          mountingSizeOverrideMm: const DimensionsMm(width: 5, height: 50),
        ),
      ambiguous,
      const Component(
        id: 'unresolved',
        designation: '-U1',
        mountingSizeOverrideMm: DimensionsMm(width: 20, height: 30),
      ),
      for (var i = 0; i < 110; i++)
        Component(
          id: 'material-$i',
          kind: ComponentKind.material,
          description: 'Synthetic material row $i',
          quantity: const Quantity.pieces(1),
        ),
    ],
    terminalStrips: [
      TerminalStrip(
        id: 'strip',
        reference: ComponentReference(
          context: const StructureContext.empty(),
          localDesignation: 'X1',
        ),
      ),
    ],
    continuationLinks: const [
      ContinuationLink(id: 'pair', label: 'PAIR'),
      ContinuationLink(id: 'local', label: 'LOCAL'),
      ContinuationLink(id: 'dangling', label: 'NO PEER'),
    ],
    mountingLayouts: [
      MountingLayout(
        id: 'surface',
        name: 'Synthetic mounting',
        widthMm: 200,
        heightMm: 150,
        placements: const [
          MountingPlacement(
            id: 'relay-placement',
            componentId: 'relay',
            centerMm: Vec2(70, 75),
            rotation: 90,
          ),
          MountingPlacement(
            id: 'terminal-placement-1',
            componentId: 'terminal-component-1',
            centerMm: Vec2(120, 75),
          ),
          MountingPlacement(
            id: 'terminal-placement-2',
            componentId: 'terminal-component-2',
            centerMm: Vec2(130, 75),
          ),
          MountingPlacement(
            id: 'ambiguous-placement',
            componentId: 'ambiguous',
            centerMm: Vec2(155, 100),
          ),
          MountingPlacement(
            id: 'unresolved-placement',
            componentId: 'unresolved',
            centerMm: Vec2(185, 100),
          ),
        ],
      ),
    ],
    pages: [
      Sheet(
        id: 'first',
        name: 'First',
        number: '1',
        width: 1200,
        height: 600,
        paperSizeMm: const SizeMm(width: 210, height: 297),
        devices: [
          contact.device.copyWith(rotation: 90),
          terminals.first.device.copyWith(
            id: 'terminal-copy',
            mode: OccurrenceMode.reference,
            position: const Vec2(400, 450),
          ),
          terminals.last.device,
          terminals.last.device.copyWith(
            id: 'terminal-local-copy',
            mode: OccurrenceMode.reference,
            position: const Vec2(900, 300),
          ),
        ],
        continuations: const [
          ContinuationMarker(
            id: 'pair-source',
            linkId: 'pair',
            position: Vec2(100, 200),
            direction: PortSide.top,
          ),
          ContinuationMarker(
            id: 'same-a',
            linkId: 'local',
            position: Vec2(100, 400),
          ),
          ContinuationMarker(
            id: 'same-b',
            linkId: 'local',
            position: Vec2(700, 400),
            direction: PortSide.bottom,
          ),
          ContinuationMarker(
            id: 'orphan',
            linkId: 'dangling',
            position: Vec2(100, 500),
          ),
        ],
      ),
      Sheet(
        id: 'bom',
        name: 'Components',
        number: 'B01',
        type: SheetType.billOfMaterials,
        width: 3000,
        height: 500,
        paperSizeMm: const SizeMm(width: 210, height: 297),
        report: const BomTableSpec(kind: BomReportKind.components),
      ),
      Sheet(
        id: 'second',
        name: 'Second',
        number: '2',
        width: 1000,
        height: 1000,
        paperSizeMm: const SizeMm(width: 420, height: 297),
        devices: [
          relay.device.copyWith(
            id: 'repeat',
            position: const Vec2(100, 500),
            mode: OccurrenceMode.reference,
            symbol: PortBlockSpec(
              width: 80,
              height: 70,
              ports: [
                for (var i = 0; i < 2; i++)
                  BlockPort(
                    id: 'pin-$i',
                    terminalId: relay.component.electrical!.terminals[i].id,
                    side: i == 0 ? PortSide.top : PortSide.bottom,
                    fraction: .5,
                  ),
              ],
            ),
          ),
          relay.device.copyWith(
            id: 'main',
            position: const Vec2(300, 200),
            isMainFunction: true,
            mode: OccurrenceMode.reference,
          ),
          terminals.first.device.copyWith(rotation: 270),
          for (final id in ['a', 'b'])
            Device(
              id: 'ambiguous-$id',
              componentId: 'ambiguous',
              functionId: 'function-$id',
              position: Vec2(id == 'a' ? 100 : 300, 750),
              symbol: PortBlockSpec(width: 50, height: 40, ports: const []),
            ),
        ],
        continuations: const [
          ContinuationMarker(
            id: 'peer',
            linkId: 'pair',
            position: Vec2(400, 350),
            direction: PortSide.left,
          ),
        ],
      ),
      for (final detail in [false, true])
        Sheet(
          id: detail ? 'terminal-plan' : 'mounting',
          name: 'Construction',
          number: detail ? 'M02' : 'M01',
          type: SheetType.cabinetLayout,
          width: 1000,
          height: 800,
          paperSizeMm:
              detail
                  ? const SizeMm(width: 297, height: 420)
                  : const SizeMm(width: 420, height: 420),
          mountingView: MountingView(
            layoutId: 'surface',
            originMm: detail ? const Vec2(20, 30) : Vec2.zero,
            viewport: const RectUnits(x: 100, y: 150, width: 800, height: 500),
            scaleDenominator: detail ? 1 : 2,
          ),
        ),
    ],
  );
}

typedef _Destination = ({int page, double x, double y});
typedef _Link = ({int page, String target, Rect rect});

class _PdfNavigation {
  _PdfNavigation(List<int> bytes) {
    final raw = latin1.decode(bytes);
    final objects = {
      for (final m in RegExp(
        r'(\d+) 0 obj\s*([\s\S]*?)\s*endobj',
      ).allMatches(raw))
        int.parse(m[1]!): m[2]!,
    };
    pages.addAll(
      objects.entries
          .where((e) => RegExp(r'/Type\s*/Page\b').hasMatch(e.value))
          .map((e) => e.key),
    );
    for (final m in RegExp(
      r'\(ecad:([^)]*)\)\s*<<\s*/D\[(\d+) 0 R\s*/XYZ\s+([\d.-]+)\s+([\d.-]+)\s+null\]\s*>>',
    ).allMatches(raw)) {
      destinations[m[1]!] = (
        page: pages.indexOf(int.parse(m[2]!)),
        x: double.parse(m[3]!),
        y: double.parse(m[4]!),
      );
    }
    for (final object in objects.entries.where(
      (e) => RegExp(r'/Subtype\s*/Link\b').hasMatch(e.value),
    )) {
      final value = object.value;
      expect(value, contains('/S/GoTo'));
      expect(value, contains('/Border[0 0 0]'));
      final page = pages.indexOf(
        int.parse(RegExp(r'/P\s*(\d+) 0 R').firstMatch(value)![1]!),
      );
      expect(page, isNonNegative);
      expect(
        objects[pages[page]],
        contains(RegExp('/Annots\\[[^\\]]*\\b${object.key} 0 R')),
      );
      final target = RegExp(r'/D\(ecad:([^)]*)\)').firstMatch(value)![1]!;
      expect(destinations, contains(target));
      expect(destinations[target]!.page, isNonNegative);
      final coords =
          RegExp(r'/Rect\[([^\]]+)\]')
              .firstMatch(value)![1]!
              .split(RegExp(r'\s+'))
              .map(double.parse)
              .toList();
      final rect = Rect.fromLTRB(coords[0], coords[1], coords[2], coords[3]);
      expect(rect.isEmpty, isFalse);
      links.add((page: page, target: target, rect: rect));
    }
  }
  final pages = <int>[];
  final destinations = <String, _Destination>{};
  final links = <_Link>[];
}

Vec2 _paperPoint(Sheet sheet, Vec2 p) {
  final scale = math.min(
    sheet.paperSizeMm.width / sheet.width,
    sheet.paperSizeMm.height / sheet.height,
  );
  return Vec2(
    ((sheet.paperSizeMm.width - sheet.width * scale) / 2 + p.x * scale) *
        PdfPageFormat.mm,
    ((sheet.paperSizeMm.height + sheet.height * scale) / 2 - p.y * scale) *
        PdfPageFormat.mm,
  );
}

Rect _paperRect(Sheet sheet, Rect r) {
  final a = _paperPoint(sheet, Vec2(r.left, r.bottom));
  final b = _paperPoint(sheet, Vec2(r.right, r.top));
  return Rect.fromLTRB(a.x, a.y, b.x, b.y);
}

void _expectDestination(
  _PdfNavigation pdf,
  String id,
  int page,
  Sheet sheet,
  Vec2 position,
) {
  final target = pdf.destinations[id]!;
  final point = _paperPoint(sheet, position);
  expect(target.page, page, reason: id);
  expect(target.x, closeTo(point.x, .001), reason: id);
  expect(target.y, closeTo(point.y, .001), reason: id);
}

void _expectRect(Rect actual, Rect expected) {
  expect(actual.left, closeTo(expected.left, .001));
  expect(actual.top, closeTo(expected.top, .001));
  expect(actual.right, closeTo(expected.right, .001));
  expect(actual.bottom, closeTo(expected.bottom, .001));
}

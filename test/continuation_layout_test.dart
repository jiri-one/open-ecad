// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/report_layout.dart';
import 'package:open_ecad/services/schematic_annotations.dart';

const _marker = ContinuationMarker(
  id: 'start',
  linkId: 'line',
  position: Vec2(540, 370),
);

EcadProject _drawing(
  ContinuationMarker marker, {
  String format = defaultContinuationFormat,
  int peers = 2,
}) => EcadProject(
  id: 'project',
  name: 'Synthetic drawing',
  continuationFormat: format,
  continuationLinks: const [ContinuationLink(id: 'line', label: 'L1_OUT')],
  pages: [
    Sheet(id: 'first', name: 'Source', number: '1', continuations: [marker]),
    for (var i = 1; i <= peers; i++)
      Sheet(
        id: 'target$i',
        name: 'Target',
        number: '${i + 1}',
        continuations: [_marker.copyWith(id: 'm$i')],
      ),
  ],
);

ContinuationCrossReference _layout(
  ContinuationMarker marker, {
  String format = defaultContinuationFormat,
  int peers = 2,
}) {
  final project = _drawing(marker, format: format, peers: peers);
  return SchematicLayout(
    ProjectResolver(project),
    project.pages.first,
  ).markerLabels[marker.id]!;
}

Rect _lead(ContinuationMarker marker) {
  final end = marker.position + sideDirection(marker.direction) * 180;
  return Rect.fromPoints(
    Offset(marker.position.x, marker.position.y),
    Offset(end.x, end.y),
  ).inflate(1);
}

class _SvgFile extends ProjectPersistence {
  late String source;
  @override
  Future<String?> saveBytes(
    Uint8List bytes, {
    required String fileName,
    required String mimeType,
    required String extension,
  }) async {
    source = utf8.decode(bytes);
    return fileName;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  test('an interrupted multiline reference keeps partial geometry private', () {
    final p = _drawing(_marker, peers: 12, format: 'Line {page}');
    final resolver = ProjectResolver(p);
    for (final _ in resolver.prepareDrawing()) {}
    final source = p.pages.first;
    final interrupted = SchematicLayout.prepare(resolver, source).iterator;
    for (var i = 0; i < 12; i++) {
      expect(interrupted.moveNext(), isTrue);
      expect(interrupted.current, isNull);
    }
    final fresh = SchematicLayout(resolver, source).markerLabels[_marker.id]!;
    expect(fresh.references.map((run) => run.target!.marker.id), [
      for (var i = 1; i <= 12; i++) 'm$i',
    ]);
    expect(fresh.references.map((run) => run.text), [
      for (var i = 2; i <= 13; i++) 'Line $i',
    ]);
    while (interrupted.moveNext()) {}
    final resumed = SchematicLayout(resolver, source).markerLabels[_marker.id]!;
    expect(
      resumed.references.map((r) => r.bounds),
      fresh.references.map((r) => r.bounds),
    );
  });

  test('a moving peer updates its target within a zone and across columns', () {
    final peer = _marker.copyWith(id: 'peer', position: const Vec2(100, 350));
    final drawing = _drawing(_marker, peers: 0, format: '{column}');
    final sheet = drawing.pages.single.copyWith(continuations: [peer, _marker]);
    final project = drawing.copyWith(pages: [sheet]);
    final preview = ContinuationPreview(ProjectResolver(project), sheet);
    final columns = <String>{};
    for (final x in [320.0, 321.0, 825.0, 826.0, 320.0]) {
      final current = _marker.copyWith(position: Vec2(x, 370));
      final labels = preview.labels({_marker.id: current});
      final run = labels[peer.id]!.references.single;
      final address = frameAddress(project, sheet, current.position)!;
      expect(run.text, address.column.toString());
      expect(run.target!.marker.position, current.position);
      columns.add(run.text);
    }
    expect(columns, hasLength(2));
  });

  test('turning an intermediate chain marker reverses its preview target', () {
    final project = _drawing(_marker).copyWith(
      continuationLinks: const [
        ContinuationLink(
          id: 'line',
          label: 'Line',
          mode: ContinuationMode.chain,
        ),
      ],
    );
    final sheet = project.pages[1];
    final marker = sheet.continuations.single;
    final preview = ContinuationPreview(ProjectResolver(project), sheet);
    for (final (direction, id) in [
      (PortSide.left, 'target2'),
      (PortSide.right, 'first'),
      (PortSide.top, 'target2'),
    ]) {
      final labels = preview.labels({marker.id: marker.facing(direction)});
      expect(labels[marker.id]!.references.single.target!.sheet.id, id);
    }
  });

  test('saving SVG in page steps matches the synchronous export', () async {
    final file = _SvgFile();
    final export = ProjectExportService(persistence: file);
    final project = _drawing(_marker);
    for (final sheetId in [null, 'first']) {
      await export.saveSvg(project, sheetId: sheetId);
      expect(file.source, export.svg(project, sheetId: sheetId));
    }
  });

  test('cold export prepares frames in resumable page steps', () {
    final project = _drawing(_marker, peers: 12);
    final steps = prepareExportLayout(project).toList();
    expect(steps.last!.pages, hasLength(project.pages.length));
    expect(steps.whereType<DocumentLayout>(), hasLength(1));
    expect(steps.length, greaterThan(3 * project.pages.length));
    final warm = prepareExportLayout(project).toList();
    expect(warm.last, same(steps.last));
    expect(warm.length, project.pages.length + 1);
    expect(() => warm.last!.requireExportable(), returnsNormally);
  });

  for (final port in PortSide.values) {
    test(
      'text clears the arrow and its conductor on every side of a ${port.name} port',
      () {
        for (final side in ContinuationSide.values) {
          final marker = _marker.copyWith(direction: port, textSide: side);
          final body = continuationBounds(marker);
          final label = _layout(marker);
          expect(
            label.nameBounds.overlaps(label.referenceBounds),
            isFalse,
            reason: side.name,
          );
          for (final rect in [label.nameBounds, label.referenceBounds]) {
            expect(rect.overlaps(body), isFalse, reason: side.name);
            expect(rect.overlaps(_lead(marker)), isFalse, reason: side.name);
          }
          if (side == ContinuationSide.automatic && !marker.vertical) {
            expect(label.nameBounds.bottom, lessThan(marker.position.y));
            expect(label.referenceBounds.top, greaterThan(marker.position.y));
            for (final rect in [label.nameBounds, label.referenceBounds]) {
              if (port == PortSide.left) {
                expect(rect.right, lessThanOrEqualTo(marker.position.x));
              } else {
                expect(rect.left, greaterThanOrEqualTo(marker.position.x));
              }
            }
          }
        }
      },
    );
  }

  test(
    'parallel conductors, arrow tips and neighbouring labels stay clear',
    () {
      for (final port in [PortSide.left, PortSide.right]) {
        for (final side in ContinuationSide.values) {
          final base = _drawing(_marker);
          final sheet = base.pages.first.copyWith(
            continuations: [
              for (int i = 0; i < 5; i++)
                _marker.copyWith(
                  id: 'source$i',
                  linkId: 'link$i',
                  position: Vec2(500, 200 + i * 42),
                  direction: port,
                  textSide: side,
                ),
            ],
          );
          final project = base.copyWith(
            pages: [sheet],
            continuationLinks: [
              for (int i = 0; i < 5; i++)
                ContinuationLink(id: 'link$i', label: 'L${i + 1}_OUT'),
            ],
          );
          final layout = SchematicLayout(ProjectResolver(project), sheet);
          final occupied = [
            for (final m in sheet.continuations) ...[
              continuationBounds(m),
              _lead(m),
            ],
          ];
          for (final m in sheet.continuations) {
            final texts = layout.markerLabels[m.id]!;
            for (final rect in [texts.nameBounds, texts.referenceBounds]) {
              expect(
                occupied.any(rect.overlaps),
                isFalse,
                reason: '$port $side ${m.id} $rect',
              );
              occupied.add(rect);
            }
          }
        }
      }
    },
  );

  test(
    'name and references use the drawing font metrics and editable areas',
    () {
      final project = _drawing(_marker);
      final sheet = project.pages.first;
      final layout = SchematicLayout(ProjectResolver(project), sheet);
      final label = layout.markerLabels['start']!;
      for (final run in label.names.followedBy(label.references)) {
        final painter = reportTextPainter(run.text, 10);
        expect(run.size, painter.size);
        expect(
          run.baseline,
          closeTo(
            painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
            1e-6,
          ),
        );
        painter.dispose();
        final hit =
            layout.labels
                .query(Rect.fromCircle(center: run.center, radius: 1))
                .single;
        expect(hit.owner, 'start');
        expect(
          hit.part,
          run.target == null ? LabelPart.name : LabelPart.reference,
        );
      }
    },
  );

  test('a manual reference stays at its anchor until a side is chosen', () {
    final manual = _marker.copyWith(referenceAnchor: const Vec2(35, -67));
    final placed = _layout(manual);
    final pt = manual.labelTransform.toWorld(manual.referenceAnchor!);
    expect(placed.referenceBounds.center, Offset(pt.x, pt.y));
    expect(placed.nameBounds, _layout(_marker).nameBounds);
    final reset = manual.placeTexts(side: ContinuationSide.below);
    expect(reset.referenceAnchor, isNull);
    expect(
      _layout(reset).referenceBounds.top,
      greaterThan(continuationBounds(reset).bottom),
    );
    final svg = ProjectExportService().svg(_drawing(manual), sheetId: 'first');
    expect(svg, contains('>L1_OUT</text>'));
    for (final run in placed.references) {
      expect(svg, contains('data-continuation="${run.target!.marker.id}"'));
    }
  });

  test(
    'vertical labels read in either direction and preserve each hit area',
    () {
      for (final port in [PortSide.top, PortSide.bottom]) {
        for (final angle in [90, 270]) {
          final marker = _marker.copyWith(
            direction: port,
            nameAngle: angle,
            referenceAngle: angle,
          );
          final label = _layout(marker, peers: 4);
          expect(
            label.nameBounds.center.dx,
            closeTo(label.referenceBounds.center.dx, .001),
          );
          expect(label.nameBounds.overlaps(label.referenceBounds), isFalse);
          expect(label.nameBounds.height, greaterThan(label.nameBounds.width));
          for (final run in label.references) {
            expect(run.bounds.width, closeTo(run.size.height, .001));
            expect(run.bounds.height, closeTo(run.size.width, .001));
            expect(run.bounds.overlaps(_lead(marker)), isFalse);
            expect(run.bounds.overlaps(continuationBounds(marker)), isFalse);
            expect(
              label.references.where((other) => other.contains(run.center)),
              [run],
            );
          }
          expect(label.references.map((r) => r.target!.marker.id), [
            'm1',
            'm2',
            'm3',
            'm4',
          ]);
        }
      }
    },
  );

  test(
    'project and marker formats reach the rendered references independently',
    () {
      final names = _layout(_marker, format: '{label} {ref}');
      expect(names.references.map((r) => r.text), [
        'L1_OUT 2 · D5',
        'L1_OUT 3 · D5',
      ]);
      final pages = _layout(
        _marker.copyWith(referenceFormat: '{page}'),
        format: '{label} {ref}',
      );
      expect(pages.references.map((r) => r.text), ['2', '3']);
    },
  );
}

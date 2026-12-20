// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/painting.dart';

import '../editor/drawing_graphics.dart';
import 'export_fonts.dart';
import 'frame_layout.dart';
import 'mounting_annotations.dart';
import 'report_layout.dart';
import 'schematic_annotations.dart';

class DocumentPage {
  DocumentPage._({
    required this.sheet,
    required this.index,
    required ({PreparedFrameLayout frame, String? error}) Function()
    prepareFrame,
    this.report,
    required List<String> Function() overlaps,
  }) : _prepareFrame = prepareFrame,
       _overlaps = overlaps;
  final Sheet sheet;
  final int index;
  final ReportPage? report;
  final ({PreparedFrameLayout frame, String? error}) Function() _prepareFrame;
  final List<String> Function() _overlaps;
  late final _prepared = _prepareFrame();
  PreparedFrameLayout get frame => _prepared.frame;
  String? get layoutError => _prepared.error;
  late final List<String> diagnostics = List.unmodifiable([
    if (layoutError case final error?) error,
    if (frame.overflowFieldIds.isNotEmpty)
      l10n.textExceedsTheFrameField(frame.overflowFieldIds.join(', ')),
    ..._overlaps(),
  ]);
  String get number => report?.number ?? fullPageDesignation(sheet);
  SizeMm get sizeMm => sheet.paperSizeMm;
}

class DocumentLayout {
  DocumentLayout(
    this.sourceRevision,
    List<DocumentPage> pages,
    Map<String, ReportLayout> reports,
  ) : pages = List.unmodifiable(pages),
      reports = Map.unmodifiable(reports);
  final int sourceRevision;
  final List<DocumentPage> pages;
  final Map<String, ReportLayout> reports;

  DocumentPage firstPageFor(String sheetId) =>
      pages.firstWhere((p) => p.sheet.id == sheetId);

  void requireExportable() {
    for (final page in pages) {
      if (page.layoutError case final error?) {
        throw FormatException(l10n.sheet(page.number, error));
      }
    }
  }
}

final _cache =
    Expando<({ExportFonts? fonts, String language, DocumentLayout layout})>();

DocumentLayout layoutDocument(EcadProject project) {
  requireValidProject(project);
  return _layoutDocument(project);
}

// Frame dialogs change only frame definitions, choices and document fields.
DocumentLayout previewDocumentFrames(
  EcadProject project, {
  required EcadProject source,
}) {
  validateProjectFrames(project);
  return _layoutDocument(project, reportSource: source);
}

DocumentLayout _layoutDocument(
  EcadProject project, {
  EcadProject? reportSource,
}) {
  final cached = reportSource == null ? _cache[project] : null;
  if (cached != null &&
      cached.language == Languages.current &&
      identical(cached.fonts, ExportFonts.loaded)) {
    return cached.layout;
  }
  final reports = <String, ReportLayout>{};
  final geometries = <String, FrameGeometry>{};
  final drafts = <({Sheet sheet, ReportPage? report, String? error})>[];
  for (final sheet in project.pages) {
    geometries[sheet.id] = layoutFrameGeometry(
      sheet.paperSizeMm,
      resolveSheetFrame(project, sheet),
    );
    if (sheet.report != null) {
      try {
        final report = layoutReport(
          project,
          sheet,
          data:
              reportSource == null ||
                      reportSource.documentLanguage != project.documentLanguage
                  ? null
                  : buildReport(
                    reportSource,
                    reportSource.sheetById(sheet.id)!,
                  ),
        );
        reports[sheet.id] = report;
        drafts.addAll(
          report.pages.map((p) => (sheet: sheet, report: p, error: null)),
        );
      } on FormatException catch (error) {
        drafts.add((sheet: sheet, report: null, error: error.message));
      }
    } else {
      drafts.add((sheet: sheet, report: null, error: null));
    }
  }
  final resolver = ProjectResolver(project);
  final overlaps = <String, List<String>>{};
  final pages = <DocumentPage>[];
  for (final (index, draft) in drafts.indexed) {
    final sheet = draft.sheet, report = draft.report;
    final geometry = geometries[sheet.id]!;
    pages.add(
      DocumentPage._(
        sheet: sheet,
        index: index,
        report: report,
        prepareFrame: () {
          try {
            return (
              frame: prepareFrameLayout(
                bindFrame(
                  geometry,
                  project,
                  sheet,
                  FramePageContext(
                    number: report?.number ?? fullPageDesignation(sheet),
                    documentIndex: index + 1,
                    documentCount: drafts.length,
                    sheetPageIndex: (report?.index ?? 0) + 1,
                    sheetPageCount: reports[sheet.id]?.pages.length ?? 1,
                  ),
                ),
              ),
              error: draft.error,
            );
          } on EcadException catch (failure) {
            return (
              frame: prepareFrameLayout(
                FrameLayout(geometry: geometry, texts: const []),
              ),
              error: l10n.couldNotPrepareFrameTextShortenField(failure.code),
            );
          }
        },
        overlaps:
            () => overlaps.putIfAbsent(
              sheet.id,
              () => _overlapDiagnostics(resolver, sheet, geometry),
            ),
      ),
    );
  }
  final result = DocumentLayout(project.revision, pages, reports);
  if (reportSource == null) {
    _cache[project] = (
      fonts: ExportFonts.loaded,
      language: Languages.current,
      layout: result,
    );
  }
  return result;
}

List<String> _overlapDiagnostics(
  ProjectResolver resolver,
  Sheet sheet,
  FrameGeometry frame,
) {
  if (frame.borderRectMm == null) return const [];
  final area = frameContentUnits(sheet, frame);
  final content = Rect.fromLTWH(area.x, area.y, area.width, area.height);
  final outside = <String>{};
  void check(String id, Rect bounds) {
    if (!content.contains(bounds.topLeft) ||
        !content.contains(bounds.bottomRight)) {
      outside.add(id);
    }
  }

  for (final graphic in sheet.graphics) {
    final visual = DrawingVisual(graphic);
    check(graphic.id, visual.bounds);
    visual.dispose();
  }
  final layout = SchematicLayout(resolver, sheet);
  for (final entry in layout.bodies.entries) {
    for (final area in [...entry.value, ...layout.texts(entry.key)]) {
      check(entry.key, area);
    }
  }
  for (final route in layout.routes.entries) {
    for (final p in route.value) {
      check(route.key.id, Rect.fromLTWH(p.x, p.y, 0, 0));
    }
  }
  if (sheet.mountingView case final view?) {
    final t = MountingTransform(sheet, view);
    final layout = resolver.project.mountingLayoutById(view.layoutId);
    if (layout != null) {
      final p = t.toSheet(Vec2.zero),
          q = t.toSheet(Vec2(layout.widthMm, layout.heightMm));
      check(layout.id, Rect.fromLTRB(p.x, p.y, q.x, q.y));
      for (final annotation in layoutMountingAnnotations(resolver, sheet)) {
        check(annotation.placementId, annotation.bounds);
      }
      if (view.showSurfaceDimensions) {
        final label = reportTextPainter(
          mountingSurfaceCaption(layout, resolver.project.documentLanguage),
          mountingCaptionSize,
        );
        check(
          layout.id,
          Rect.fromLTWH(
            view.viewport.x,
            view.viewport.y + view.viewport.height + mountingCaptionGap,
            label.width,
            label.height,
          ),
        );
        label.dispose();
      }
    }
  }
  return [
    if (outside.isNotEmpty)
      l10n.objectsOutsideTheUsableFrameAreaCheck(outside.length),
  ];
}

// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/painting.dart';

import '../editor/drawing_graphics.dart';
import '../editor/spatial_index.dart';
import 'export_fonts.dart';
import 'frame_layout.dart';
import 'mounting_annotations.dart';
import 'report_layout.dart';
import 'schematic_annotations.dart';

part 'schematic_readability.dart';

class DocumentPage {
  DocumentPage._({
    required this.sheet,
    required this.index,
    required ({PreparedFrameLayout frame, LocalizedText? error}) Function()
    prepareFrame,
    this.report,
    required Iterable<Diagnostic?> Function() glyphWarnings,
    required List<ReadabilityIssue> Function() inspect,
  }) : _prepareFrame = prepareFrame,
       _glyphWarnings = glyphWarnings,
       _inspect = inspect;
  final Sheet sheet;
  final int index;
  final ReportPage? report;
  final ({PreparedFrameLayout frame, LocalizedText? error}) Function()
  _prepareFrame;
  final List<ReadabilityIssue> Function() _inspect;
  final Iterable<Diagnostic?> Function() _glyphWarnings;
  late final readability = _inspect();
  late final _outside =
      readability
          .where((issue) => issue.kind == ReadabilityKind.outside)
          .length;
  late final _prepared = _prepareFrame();
  PreparedFrameLayout get frame => _prepared.frame;
  String? get layoutError => _prepared.error?.call();
  final _diagnostics = <String, List<String>>{};
  List<String> get diagnostics => _diagnostics.putIfAbsent(
    Languages.current,
    () => List.unmodifiable([
      if (layoutError case final error?) error,
      for (final warning in _glyphWarnings().whereType<Diagnostic>())
        warning.message,
      if (frame.overflowFieldIds.isNotEmpty)
        l10n.textExceedsTheFrameField(frame.overflowFieldIds.join(', ')),
      if (_outside > 0) l10n.objectsOutsideTheUsableFrameAreaCheck(_outside),
      for (final issue in readability)
        if (issue.kind != ReadabilityKind.outside) issue.message,
    ]),
  );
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

  void requireExportable({Set<String>? sheetIds}) {
    for (final _ in _prepareFrames(sheetIds)) {}
  }

  Iterable<void> _prepareFrames(Set<String>? sheetIds) sync* {
    for (final page in pages) {
      if (sheetIds != null && !sheetIds.contains(page.sheet.id)) continue;
      if (page._prepared.error case final error?) {
        final number = page.number;
        throw LocalizedFormatException(() => l10n.sheet(number, error()));
      }
      yield null;
    }
  }
}

final _cache = Expando<({ExportFonts? fonts, DocumentLayout layout})>();

DocumentLayout layoutDocument(EcadProject project) {
  requireValidProject(project);
  return _layoutDocument(project).last!;
}

// Frame dialogs change only frame definitions, choices and document fields.
DocumentLayout previewDocumentFrames(
  EcadProject project, {
  required EcadProject source,
}) {
  validateProjectFrames(project);
  return _layoutDocument(project, reportSource: source).last!;
}

Iterable<DocumentLayout?> prepareExportLayout(
  EcadProject project, {
  Set<String>? sheetIds,
}) sync* {
  yield* validateProjectStructure(project).map((_) => null);
  for (final layout in _layoutDocument(project)) {
    if (layout != null) {
      yield* layout._prepareFrames(sheetIds).map((_) => null);
    }
    yield layout;
  }
}

Iterable<DocumentLayout?> _layoutDocument(
  EcadProject project, {
  EcadProject? reportSource,
}) sync* {
  final cached = reportSource == null ? _cache[project] : null;
  if (cached != null && identical(cached.fonts, ExportFonts.loaded)) {
    yield cached.layout;
    return;
  }
  final reports = <String, ReportLayout>{};
  final geometries = <String, FrameGeometry>{};
  final drafts = <({Sheet sheet, ReportPage? report, LocalizedText? error})>[];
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
        drafts.add((sheet: sheet, report: null, error: () => error.message));
      }
    } else {
      drafts.add((sheet: sheet, report: null, error: null));
    }
    yield null;
  }
  final resolver = ProjectResolver(project);
  final checks = <String, List<ReadabilityIssue>>{};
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
              error:
                  () => l10n.couldNotPrepareFrameTextShortenField(failure.code),
            );
          }
        },
        glyphWarnings: () => pdfGlyphWarnings(resolver, sheet),
        inspect:
            () => checks.putIfAbsent(
              sheet.id,
              () => checkReadability(resolver, sheet, geometry),
            ),
      ),
    );
    yield null;
  }
  final result = DocumentLayout(project.revision, pages, reports);
  if (reportSource == null) {
    _cache[project] = (fonts: ExportFonts.loaded, layout: result);
  }
  yield result;
}

void _checkMountingBounds(
  ProjectResolver resolver,
  Sheet sheet,
  void Function(String, Rect) check,
) {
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
}

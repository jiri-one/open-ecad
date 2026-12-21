// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/painting.dart';

import '../editor/drawing_graphics.dart';
import '../editor/spatial_index.dart';
import 'cabinet_guides.dart';
import 'export_fonts.dart';
import 'export_options.dart';
import 'frame_layout.dart';
import 'graphic_text.dart';
import 'mounting_annotations.dart';
import 'report_layout.dart';
import 'schematic_annotations.dart';
import 'wire_strokes.dart';

part 'schematic_readability.dart';
part 'print_ink.dart';

class DocumentPage {
  DocumentPage._({
    required this.sheet,
    required ProjectResolver resolver,
    required this.minimumWidthMm,
    required this.index,
    required ({PreparedFrameLayout frame, LocalizedText? error}) Function()
    prepareFrame,
    this.report,
    required List<ReadabilityIssue> Function() inspect,
  }) : _resolver = resolver,
       _prepareFrame = prepareFrame,
       _inspect = inspect;
  final Sheet sheet;
  final ProjectResolver _resolver;
  final double minimumWidthMm;
  late final schematic = SchematicLayout(
    _resolver,
    sheet,
    minimumWidthMm: minimumWidthMm,
  );
  late final guides =
      sheet.mountingView == null
          ? null
          : CabinetGuides.forSheet(
            _resolver,
            sheet,
            minimumStroke: minimumWidthMm / SheetTransform(sheet).mmPerUnit,
          );
  Iterable<Diagnostic> get warnings sync* {
    yield* schematic.warnings;
    if (guides case final view?) yield* view.warnings;
  }

  final int index;
  final ReportPage? report;
  final ({PreparedFrameLayout frame, LocalizedText? error}) Function()
  _prepareFrame;
  final List<ReadabilityIssue> Function() _inspect;
  late final readability = _inspect();
  late final _outside =
      readability
          .where((issue) => issue.kind == ReadabilityKind.outside)
          .length;
  late final _prepared = _prepareFrame();
  PreparedFrameLayout get frame => _prepared.frame;
  String? get layoutError => _prepared.error?.call();
  Iterable<String> get layoutMessages sync* {
    if (layoutError case final error?) yield error;
    if (frame.overflowFieldIds.isNotEmpty) {
      yield l10n.sheet(
        number,
        l10n.textExceedsTheFrameField(frame.overflowFieldIds.join(', ')),
      );
    }
    if (_outside > 0) {
      yield l10n.objectsOutsideTheUsableFrameAreaCheck(_outside);
    }
    for (final issue in readability) {
      if (issue.kind != ReadabilityKind.outside &&
          issue.kind != ReadabilityKind.omitted) {
        yield l10n.sheet(number, issue.message);
      }
    }
  }

  final _diagnostics = <String, List<String>>{};
  List<String> get diagnostics => _diagnostics.putIfAbsent(
    Languages.current,
    () => List.unmodifiable([
      ...layoutMessages,
      for (final issue in readability)
        if (issue.kind == ReadabilityKind.omitted) issue.message,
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

typedef _CachedLayout =
    ({ExportFonts? fonts, double width, DocumentLayout layout});
final _cache = Expando<_CachedLayout>();
final _printCache = Expando<_CachedLayout>();

DocumentLayout layoutDocument(
  EcadProject project, {
  ExportOptions options = const ExportOptions(),
}) {
  options.resolve(project, null);
  requireValidProject(project);
  return _layoutDocument(project, minimumWidthMm: options.minimumWidthMm).last!;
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
  ExportOptions options = const ExportOptions(),
}) sync* {
  final requested = options.resolve(project, null);
  final ids = sheetIds ?? requested;
  yield* validateProjectStructure(project).map((_) => null);
  for (final layout in _layoutDocument(
    project,
    minimumWidthMm: options.minimumWidthMm,
  )) {
    if (layout != null) {
      yield* layout._prepareFrames(ids).map((_) => null);
    }
    yield layout;
  }
}

Iterable<DocumentLayout?> _layoutDocument(
  EcadProject project, {
  EcadProject? reportSource,
  double minimumWidthMm = 0,
}) sync* {
  final cache = minimumWidthMm == 0 ? _cache : _printCache;
  final cached = reportSource == null ? cache[project] : null;
  if (cached != null &&
      cached.width == minimumWidthMm &&
      identical(cached.fonts, ExportFonts.loaded)) {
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
  final pages = <DocumentPage>[];
  for (final (index, draft) in drafts.indexed) {
    final sheet = draft.sheet, report = draft.report;
    final geometry = geometries[sheet.id]!;
    late final DocumentPage page;
    page = DocumentPage._(
      sheet: sheet,
      resolver: resolver,
      minimumWidthMm: minimumWidthMm,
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
      inspect: () => checkReadability(resolver, sheet, geometry, page: page),
    );
    pages.add(page);
    yield null;
  }
  final result = DocumentLayout(project.revision, pages, reports);
  if (reportSource == null) {
    cache[project] = (
      fonts: ExportFonts.loaded,
      width: minimumWidthMm,
      layout: result,
    );
  }
  yield result;
}

void _checkMountingBounds(
  ProjectResolver resolver,
  Sheet sheet,
  CabinetGuides? guides,
  void Function(String, Rect) check,
) {
  if (sheet.mountingView case final view?) {
    final t = MountingTransform(sheet, view);
    final layout = resolver.project.mountingLayoutById(view.layoutId);
    if (layout != null) {
      final p = t.toSheet(Vec2.zero),
          q = t.toSheet(Vec2(layout.widthMm, layout.heightMm));
      check(layout.id, Rect.fromLTRB(p.x, p.y, q.x, q.y));
      for (final annotation in guides!.annotations) {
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

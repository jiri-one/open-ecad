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
import 'export_images.dart' show printLuma, PrintBitmap;
import 'frame_layout.dart';
import 'print_bitmap_native.dart'
    if (dart.library.js_interop) 'print_bitmap_web.dart';
import 'graphic_text.dart';
import 'mounting_annotations.dart';
import 'report_layout.dart';
import 'schematic_annotations.dart';
import 'wire_strokes.dart';

part 'schematic_readability.dart';
part 'print_ink.dart';
part 'print_composition.dart';
part 'print_drawing.dart';

class DocumentPage {
  DocumentPage._({
    required this.sheet,
    required ProjectResolver resolver,
    required this.minimumWidthMm,
    required this.mode,
    required this.index,
    required ({PreparedFrameLayout frame, LocalizedText? error}) Function()
    prepareFrame,
    this.report,
  }) : _resolver = resolver,
       _prepareFrame = prepareFrame;
  final Sheet sheet;
  final ProjectResolver _resolver;
  final double minimumWidthMm;
  final PrintMode mode;
  late PrintDrawing _drawing;
  PrintDrawing get drawing {
    for (final _ in _prepareReadability()) {}
    return _drawing;
  }

  SchematicLayout? _schematic;
  SchematicLayout get schematic =>
      _schematic ??= SchematicLayout(
        _resolver,
        sheet,
        minimumWidthMm: minimumWidthMm,
      );
  CabinetGuides? _guides;
  CabinetGuides? get guides =>
      sheet.mountingView == null
          ? null
          : _guides ??= CabinetGuides.forSheet(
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
  List<ReadabilityIssue>? _readability;
  List<ReadabilityIssue> get readability {
    if (_readability == null) {
      for (final _ in _prepareReadability()) {}
    }
    return _readability!;
  }

  Iterable<void> _prepareReadability([_ScheduleImage? schedule]) sync* {
    if (_readability != null) return;
    if (_schematic == null) {
      for (final layout in SchematicLayout.prepare(
        _resolver,
        sheet,
        minimumWidthMm: minimumWidthMm,
      )) {
        if (layout != null) _schematic ??= layout;
        if (_schematic != null) break;
        yield null;
      }
    }
    if (sheet.mountingView != null && _guides == null) {
      for (final view in CabinetGuides.prepare(
        _resolver,
        sheet,
        minimumStroke: minimumWidthMm / SheetTransform(sheet).mmPerUnit,
      )) {
        if (view != null) _guides ??= view;
        if (_guides != null) break;
        yield null;
      }
    }
    final composer = _PrintComposer(this);
    yield* composer.compose();
    final list = composer.drawing;
    for (final step in _auditPrint(this, list, schedule)) {
      if (_readability != null) return;
      if (step != null) {
        _drawing = list;
        _readability = step;
      }
      yield null;
    }
  }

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
      if (issue.kind == ReadabilityKind.omitted && issue.removed) {
        yield issue.message;
      } else if (issue.kind != ReadabilityKind.outside &&
          issue.kind != ReadabilityKind.omitted) {
        yield l10n.sheet(number, issue.message);
      }
    }
  }

  final _diagnostics = <String, List<String>>{};
  List<String> get diagnostics {
    for (final _ in _prepareDiagnostics()) {}
    return _diagnostics[Languages.current]!;
  }

  Iterable<void> _prepareDiagnostics([_ScheduleImage? schedule]) sync* {
    final language = Languages.current;
    if (_diagnostics.containsKey(language)) return;
    yield* _prepareReadability(schedule);
    final messages = <String>[];
    for (final message in layoutMessages) {
      messages.add(message);
      yield null;
    }
    for (final issue in readability) {
      if (issue.kind == ReadabilityKind.omitted && !issue.removed) {
        messages.add(issue.message);
      }
      yield null;
    }
    if (language == Languages.current) {
      _diagnostics[language] = List.unmodifiable(messages);
    }
  }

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

final class ExportPreview extends ExportOptions {
  ExportPreview._(
    this._project,
    this.layout,
    ExportOptions options,
    List<String> warnings,
  ) : _fonts = ExportFonts.loaded,
      warnings = List.unmodifiable(warnings),
      super(
        sheetIds: options.sheetIds,
        mode: options.mode,
        minimumWidthMm: options.minimumWidthMm,
      );

  final EcadProject _project;
  final ExportFonts? _fonts;
  final DocumentLayout layout;
  final List<String> warnings;

  static Future<ExportPreview?> prepare(
    EcadProject project,
    ExportOptions options, {
    required bool Function() cancelled,
  }) async {
    await Future<void>.delayed(Duration.zero);
    if (cancelled()) return null;
    final ids = options.resolve(project, null);
    final settings = ExportOptions(
      sheetIds: ids,
      mode: options.mode,
      minimumWidthMm: options.minimumWidthMm,
    );
    final warnings = <String>[];
    late DocumentLayout document;
    Future<void>? pending;
    Iterable<void> steps() sync* {
      for (final layout in prepareExportLayout(project, options: settings)) {
        if (layout != null) document = layout;
        yield null;
      }
      for (final page in document.pages) {
        if (ids != null && !ids.contains(page.sheet.id)) continue;
        yield* page._prepareDiagnostics((task) => pending = task);
        warnings.addAll(page.diagnostics);
        yield null;
      }
    }

    final timer = Stopwatch()..start();
    for (final _ in steps()) {
      if (pending case final task?) {
        await task;
        pending = null;
        if (cancelled()) return null;
      }
      if (timer.elapsedMicroseconds < 3000) continue;
      await Future<void>.delayed(Duration.zero);
      if (cancelled()) return null;
      timer.reset();
    }
    return ExportPreview._(project, document, settings, warnings);
  }
}

DocumentLayout? _previewFor(EcadProject project, ExportOptions options) =>
    options is ExportPreview &&
            identical(options._project, project) &&
            identical(options._fonts, ExportFonts.loaded)
        ? options.layout
        : null;

typedef _CachedLayout =
    ({ExportFonts? fonts, double width, PrintMode mode, DocumentLayout layout});
final _cache = Expando<_CachedLayout>();
final _printCache = Expando<_CachedLayout>();

DocumentLayout layoutDocument(
  EcadProject project, {
  ExportOptions options = const ExportOptions(),
}) {
  options.resolve(project, null);
  for (final _ in validateProjectStructure(project, forPrinting: true)) {}
  return _previewFor(project, options) ??
      _layoutDocument(
        project,
        minimumWidthMm: options.minimumWidthMm,
        mode: options.mode,
      ).last!;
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
  if (_previewFor(project, options) case final preview?) {
    yield* preview._prepareFrames(ids).map((_) => null);
    yield preview;
    return;
  }
  yield* validateProjectStructure(project, forPrinting: true).map((_) => null);
  for (final layout in _layoutDocument(
    project,
    minimumWidthMm: options.minimumWidthMm,
    mode: options.mode,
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
  PrintMode mode = PrintMode.colour,
  double minimumWidthMm = 0,
}) sync* {
  final cache = minimumWidthMm == 0 ? _cache : _printCache;
  final cached = reportSource == null ? cache[project] : null;
  if (cached != null &&
      cached.width == minimumWidthMm &&
      cached.mode == mode &&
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
    final page = DocumentPage._(
      sheet: sheet,
      resolver: resolver,
      minimumWidthMm: minimumWidthMm,
      index: index,
      mode: mode,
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
    );
    pages.add(page);
    yield null;
  }
  final result = DocumentLayout(project.revision, pages, reports);
  if (reportSource == null) {
    cache[project] = (
      fonts: ExportFonts.loaded,
      width: minimumWidthMm,
      mode: mode,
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
      check(layout.id, Rect.fromPoints(Offset(p.x, p.y), Offset(q.x, q.y)));
      for (final annotation in guides!.annotations) {
        check(annotation.placementId, annotation.bounds);
      }
      if (view.showSurfaceDimensions) {
        final label = reportTextPainter(
          mountingSurfaceCaption(
            layout,
            resolver.project.documentLanguage,
            view.projection,
          ),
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

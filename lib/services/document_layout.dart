// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:isolate';
import 'dart:math' as math;

import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart'
    show compute, kIsWeb, visibleForTesting;
import 'package:flutter/painting.dart';

import '../editor/drawing_graphics.dart';
import '../editor/spatial_index.dart';
import 'cabinet_guides.dart';
import 'export_fonts.dart';
import 'export_options.dart';
import 'export_images.dart' show printLuma, PrintBitmap, PrintTone;
import 'frame_layout.dart';
import 'print_bitmap_native.dart'
    if (dart.library.js_interop) 'print_bitmap_web.dart';
import 'graphic_text.dart';
import 'drawing_text.dart' as vectors;
import 'package:ecad_core/print_layout.dart' show PrintedRun;
import 'mounting_annotations.dart';
import 'report_batch_native.dart'
    if (dart.library.js_interop) 'report_batch_browser.dart';
import 'report_layout.dart';
import 'schematic_annotations.dart';
import 'wire_strokes.dart';

part 'schematic_readability.dart';
part 'print_ink.dart';
part 'print_composition.dart';
part 'print_drawing.dart';

class DocumentPage {
  DocumentPage._({
    required this.printed,
    required ProjectResolver resolver,
    required this.minimumWidthMm,
    required this.mode,
    required this.index,
    required ({PreparedFrameLayout frame, LocalizedText? error}) Function()
    prepareFrame,
    this.report,
    this.pending = false,
  }) : _resolver = resolver,
       _prepareFrame = prepareFrame;
  final PrintedSheet printed;
  final bool pending;
  Sheet get sheet => printed.sheet;
  final ProjectResolver _resolver;
  final double minimumWidthMm;
  final PrintMode mode;
  late PrintDrawing _drawing;
  PrintDrawing get drawing {
    for (final _ in _prepareReadability()) {}
    return _drawing;
  }

  Iterable<MapEntry<String, SchematicTextLine>> get printableWireNumbers {
    final missing = drawing._omitted;
    return schematic.wireNumbers.entries.where(
      (entry) => !missing.contains((entry.key, 'wireNumber')),
    );
  }

  SchematicLayout? _schematic;
  SchematicLayout get schematic =>
      _schematic ??= SchematicLayout(
        _resolver,
        sheet,
        printing: true,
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
        printing: true,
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

  String _objectLabel(String id) {
    final device = sheet.deviceById(id);
    final layout = guides?.layout;
    final graphic = device == null ? sheet.graphicById(id) : null;
    final componentId =
        device?.componentId ??
        graphic?.cableId ??
        layout?.placements.where((p) => p.id == id).firstOrNull?.componentId;
    if (_resolver.components[componentId] case final component?) {
      final name = _resolver.fullDesignation(
        component,
        functionId: device?.functionId,
      );
      if (name.isNotEmpty) return name;
    }
    final name =
        _resolver.links[sheet.continuationById(id)?.linkId]?.label ??
        schematic.wireNumbers[id]?.text ??
        (layout?.id == id ? layout?.name : null) ??
        layout?.rails.where((r) => r.id == id).firstOrNull?.name ??
        graphic?.text.trim();
    if (name != null && name.isNotEmpty) return name;
    final wire = schematic.routes.keys.where((w) => w.id == id).firstOrNull;
    if (wire != null) {
      final from = _resolver.addresses.endpoint(wire.from);
      final to = _resolver.addresses.endpoint(wire.to);
      if (from != null && to != null) return '$from → $to';
    }
    return id;
  }

  late final _prepared = _prepareFrame();
  PreparedFrameLayout get frame => _prepared.frame;
  String? get layoutError => _prepared.error?.call();
  Iterable<CoreText> get captionWarnings =>
      sheet.devices.isEmpty ? const [] : schematic.captionWarnings;
  Iterable<String> get layoutMessages sync* {
    for (final warning in captionWarnings) {
      yield warning.render();
    }
    if (layoutError case final error?) yield error;
    if (frame.overflowFieldIds.isNotEmpty) {
      yield l10n.sheet(
        number,
        l10n.textExceedsTheFrameField(frame.overflowFieldIds.join(', ')),
      );
    }
    const limit = 5;
    var outside = 0;
    for (final issue in readability) {
      if (issue.kind != ReadabilityKind.outside) continue;
      if (++outside <= limit) {
        yield l10n.sheet(
          number,
          l10n.outsideUsableFrame(_objectLabel(issue.item)),
        );
      }
    }
    if (outside > limit) {
      yield l10n.sheet(number, l10n.andMore(outside - limit));
    }
    for (final issue in readability) {
      if (issue.kind == ReadabilityKind.omitted && issue.removed ||
          issue.isWireNumber) {
        yield issue.message;
      } else if (issue.kind != ReadabilityKind.outside &&
          issue.kind != ReadabilityKind.omitted) {
        yield l10n.sheet(number, issue.message);
      }
    }
  }

  final _diagnostics = <String, List<String>>{};
  Iterable<void> get diagnosticSteps => _prepareDiagnostics();
  List<String> get diagnostics {
    for (final _ in diagnosticSteps) {}
    return _diagnostics[Languages.current]!;
  }

  Iterable<void> _prepareDiagnostics([_ScheduleImage? schedule]) sync* {
    final language = Languages.current;
    if (_diagnostics.containsKey(language)) return;
    yield* _prepareReadability(schedule);
    final messages = <String>[];
    for (final warning in pdfGlyphWarnings(_resolver, sheet)) {
      if (warning != null) messages.add(warning.message);
      yield null;
    }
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
  if (project.pages.any(
    (sheet) => sheet.type.electrical && (ids == null || ids.contains(sheet.id)),
  )) {
    yield* ProjectResolver(project).prepareDrawing().map((_) => null);
  }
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
  Map<String, ReportData>? data,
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
  final resolver = ProjectResolver(project);
  final document = PrintedDocument(
    project,
    reportSource: reportSource,
    reports: data,
  );
  final pages = <DocumentPage>[];
  for (final sheet in project.pages) {
    final printed = document.sheet(sheet);
    if (sheet.report != null) {
      yield* printed.prepareReportPages().map((_) => null);
      if (printed.reportError == null) {
        for (final report in prepareReportLayout(printed)) {
          if (report != null) reports[sheet.id] = report;
          yield null;
        }
      }
    }
    for (var i = 0; i < printed.physicalCount; i++) {
      final index = i;
      pages.add(
        DocumentPage._(
          printed: printed,
          index: pages.length,
          report: reports[sheet.id]?.pages[index],
          prepareFrame: () {
            final bound = printed.frame(index);
            final error = bound.error;
            return (
              frame: prepareFrameLayout(bound.layout),
              error:
                  error?.code == 'invalid_frame_layout'
                      ? () => error!.message
                      : error != null
                      ? () =>
                          l10n.couldNotPrepareFrameTextShortenField(error.code)
                      : printed.reportError == null
                      ? null
                      : () => printed.reportError!.message,
            );
          },
          resolver: resolver,
          minimumWidthMm: minimumWidthMm,
          mode: mode,
        ),
      );
      if (sheet.harnessId != null && data != null) {
        yield* pages.last._prepareReadability().map((_) => null);
      }
      yield null;
    }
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

DocumentPage _documentPage(
  EcadProject project,
  Sheet sheet,
  FrameGeometry geometry, {
  required int index,
  required int count,
  int sheetCount = 1,
  ReportPage? report,
  LocalizedText? error,
  bool pending = false,
}) => DocumentPage._(
  printed: PrintedDocument(project).sheet(sheet),
  pending: pending,
  resolver: ProjectResolver(project),
  minimumWidthMm: 0,
  mode: PrintMode.colour,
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
              documentCount: count,
              sheetPageIndex: (report?.index ?? 0) + 1,
              sheetPageCount: sheetCount,
              paginationPending: pending,
            ),
          ),
        ),
        error: error,
      );
    } on EcadException catch (failure) {
      return (
        frame: prepareFrameLayout(
          FrameLayout(geometry: geometry, texts: const []),
        ),
        error: () => l10n.couldNotPrepareFrameTextShortenField(failure.code),
      );
    }
  },
);

const _batchMicros = 5000;
const _drawingBatchMicros = 1800;

Future<void>? prepareDrawing(
  EcadProject project,
  Sheet sheet, {
  required bool Function() current,
  Future<void> Function() yieldControl = nextReportBatch,
}) {
  final resolver = ProjectResolver(project);
  final steps = SchematicLayout.prepare(resolver, sheet).iterator;
  final batched = _needsBatches(project);
  bool advance() {
    final clock = Stopwatch()..start();
    while (!batched || clock.elapsedMicroseconds < _drawingBatchMicros) {
      if (!steps.moveNext() || steps.current != null) return true;
    }
    return false;
  }

  final cold =
      batched &&
      !resolver.addressesReady &&
      (sheet.devices.isNotEmpty || sheet.continuations.isNotEmpty);
  if (!cold && advance()) return null;
  Future<void> finish() async {
    do {
      await yieldControl();
    } while (current() && !advance());
  }

  return finish();
}

class _TableCancelled implements Exception {
  const _TableCancelled();
}

Future<T> _inBatches<T extends Object>(
  Iterable<T?> steps, {
  _TableJob? job,
}) async {
  final slice = Stopwatch()..start();
  for (final result in steps) {
    if (result != null) return result;
    if (slice.elapsedMicroseconds < _batchMicros) continue;
    await (job?._batch.wait() ?? nextReportBatch());
    if (job?.cancelled ?? false) throw const _TableCancelled();
    slice.reset();
  }
  throw StateError(Msg.invalidReportKind.render());
}

typedef _Tables = Map<String, ReportData>;

_Tables _reportData((EcadProject, SendPort) input) {
  input.$2.send(Isolate.current);
  return {
    for (final sheet in input.$1.pages)
      if (sheet.report != null) sheet.id: buildReport(input.$1, sheet),
  };
}

final _tables = Expando<_TableJob>();

class _TableJob {
  _TableJob._(this.project);

  static _TableJob acquire(EcadProject project) {
    final job = _tables[project] ??= _TableJob._(project);
    job._readers++;
    return job;
  }

  final EcadProject project;
  final _batch = BatchPause();
  late final Future<_Tables> result = _run();
  Isolate? _worker;
  int _readers = 0;
  bool _finished = false;
  bool cancelled = false;

  void release() {
    if (--_readers > 0 || _finished) return;
    cancelled = true;
    _batch.cancel();
    _tables[project] = null;
    _worker?.kill(priority: Isolate.immediate);
  }

  Future<_Tables> _run() async {
    try {
      if (!project.pages.any((s) => s.report != null)) return {};
      if (!kIsWeb) return await _nativeTables();
      final data = <String, ReportData>{};
      for (final sheet in project.pages) {
        if (sheet.report == null) continue;
        data[sheet.id] = await _inBatches(
          prepareReport(project, sheet),
          job: this,
        );
      }
      return data;
    } catch (error) {
      if (cancelled) throw const _TableCancelled();
      if (identical(_tables[project], this)) _tables[project] = null;
      rethrow;
    } finally {
      _finished = true;
    }
  }

  Future<_Tables> _nativeTables() async {
    final port = ReceivePort();
    port.listen((message) {
      _worker = message as Isolate;
      if (cancelled) _worker!.kill(priority: Isolate.immediate);
    });
    try {
      return await compute(_reportData, (project, port.sendPort));
    } finally {
      port.close();
      _worker = null;
    }
  }
}

Future<_Tables> _prepareTables(EcadProject project) async {
  final job = _TableJob.acquire(project);
  try {
    return await job.result;
  } finally {
    job.release();
  }
}

final _batchReports = Expando<bool>();

bool _needsBatches(EcadProject project, {int extra = 0}) {
  var size = project.components.length + project.pages.length + extra;
  for (final sheet in project.pages) {
    size +=
        sheet.devices.length +
        sheet.wires.length +
        sheet.corners.length +
        sheet.continuations.length;
    if (size >= 128) return true;
  }
  return false;
}

bool needsMountingBatches(EcadProject project) => _needsBatches(
  project,
  extra: project.mountingLayouts.fold(0, (n, layout) => n + layout.itemCount),
);

bool needsReportBatches(EcadProject project) =>
    _batchReports[project] ??=
        project.pages.any((s) => s.report != null || s.harnessId != null) &&
        _needsBatches(project);

ReportData _csvData((EcadProject, String) source) =>
    buildReport(source.$1, source.$1.sheetById(source.$2)!, forCsv: true);

Future<ReportData> prepareCsvData(EcadProject project, Sheet sheet) async {
  if (!needsReportBatches(project)) {
    return buildReport(project, sheet, forCsv: true);
  }
  if (sheet.report?.template != null ||
      BomReportKind.wiringReports.contains(sheet.report?.kind)) {
    return _cache[project]?.layout.reports[sheet.id]?.data ??
        (await _prepareTables(project))[sheet.id]!;
  }
  return kIsWeb
      ? _inBatches(prepareReport(project, sheet, forCsv: true))
      : compute(_csvData, (project, sheet.id));
}

Future<ReportLayout> prepareEditedReport(EcadProject draft, Sheet sheet) async {
  if (!needsReportBatches(draft)) return layoutReport(draft, sheet);
  final tables = await _prepareTables(draft);
  final printed = PrintedDocument(draft, reports: tables).sheet(sheet);
  return _inBatches(prepareReportLayout(printed));
}

class EditorDocument {
  final _batch = BatchPause();
  EcadProject? _project;
  int _generation = 0;
  DocumentPage? _provisional;
  Future<void>? _pending;
  _TableJob? _job;
  @visibleForTesting
  Future<bool>? get tablePreparation => _job?.result.then(
    (_) => true,
    onError: (Object error) {
      if (error is _TableCancelled) return false;
      throw error;
    },
  );
  Object? _failure;

  void _detach({bool closing = false}) {
    _generation++;
    _batch.cancel();
    if (_job case final job?) {
      if (closing) {
        // Flutter may dispose the old view first in the same frame.
        Future<void>.microtask(job.release);
      } else {
        job.release();
      }
    }
    _job = null;
    _pending = null;
  }

  void dispose() {
    _detach(closing: true);
    _project = null;
    _provisional = null;
  }

  DocumentLayout? read(EcadProject project, VoidCallback onReady) {
    final changed = !identical(project, _project);
    if (changed) {
      _detach();
      _project = project;
      _provisional = null;
      _failure = null;
    }
    final cached = _cache[project];
    if (cached != null && identical(cached.fonts, ExportFonts.loaded)) {
      return cached.layout;
    }
    if (!needsReportBatches(project)) {
      return layoutDocument(project);
    }
    if (_failure case final failure?) throw failure;
    _pending ??= _prepare(project, onReady);
    return null;
  }

  DocumentPage page(EcadProject project, Sheet sheet, VoidCallback onReady) {
    final ready = read(project, onReady);
    if (ready != null) return ready.firstPageFor(sheet.id);
    final old = _provisional;
    if (old != null && identical(old.sheet, sheet)) return old;
    final geometry = layoutFrameGeometry(
      sheet.paperSizeMm,
      resolveSheetFrame(project, sheet),
    );
    return _provisional = _documentPage(
      project,
      sheet,
      geometry,
      index: project.pages.indexWhere((s) => s.id == sheet.id),
      count: project.pages.length,
      pending: true,
    );
  }

  Future<void> _prepare(EcadProject project, VoidCallback onReady) async {
    final generation = _generation;
    // Claim a running job before the previous view can release the snapshot.
    final job = _job = _TableJob.acquire(project);
    // Let the provisional frame reach the screen before loading symbols.
    await _batch.wait();
    if (generation != _generation) return;
    try {
      final tables = await job.result;
      if (generation != _generation) return;
      final clock = Stopwatch()..start();
      for (final _ in _layoutDocument(project, data: tables)) {
        if (clock.elapsedMicroseconds < _batchMicros) continue;
        await _batch.wait();
        if (generation != _generation) return;
        clock.reset();
      }
    } catch (failure) {
      if (generation != _generation) return;
      _failure = failure;
    } finally {
      if (generation == _generation) {
        _job?.release();
        _job = null;
      }
    }
    if (generation != _generation) return;
    _pending = null;
    _provisional = null;
    onReady();
  }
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

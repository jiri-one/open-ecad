// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:isolate';
import 'dart:math' as math;

import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart'
    show compute, kIsWeb, visibleForTesting;
import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart' show Matrix4;

import '../editor/drawing_graphics.dart';
import '../editor/spatial_index.dart';
import 'export_fonts.dart';
import 'export_images.dart';
import 'export_options.dart';
import 'drawing_text.dart';
import 'package:ecad_core/print_layout.dart' show PrintedRun;
import 'wire_strokes.dart';
import 'frame_layout.dart';
import 'mounting_annotations.dart';
import 'report_batch_native.dart'
    if (dart.library.js_interop) 'report_batch_browser.dart';
import 'report_layout.dart';
import 'schematic_annotations.dart';

part 'schematic_readability.dart';
part 'schematic_print.dart';
part 'wire_number_print.dart';

class DocumentPage {
  DocumentPage._({
    required this.printed,
    required this.index,
    required ({PreparedFrameLayout frame, LocalizedText? error}) Function()
    prepareFrame,
    this.report,
    required ExportOptions options,
    required Iterable<Diagnostic?> Function() glyphWarnings,
    required List<ReadabilityIssue> Function() inspect,
  }) : _prepareFrame = prepareFrame,
       _glyphWarnings = glyphWarnings,
       _options = options,
       _inspect = inspect;
  final PrintedSheet printed;
  Sheet get sheet => printed.sheet;
  final int index;
  final ReportPage? report;
  final ({PreparedFrameLayout frame, LocalizedText? error}) Function()
  _prepareFrame;
  final ExportOptions _options;
  late final drawing = SchematicReplay._(printed);
  late final _numbers = _printWireNumbers(drawing, frame, _options);
  List<ReadabilityIssue> get wireNumberIssues => _numbers.issues;
  Iterable<MapEntry<String, SchematicTextLine>> get printableWireNumbers =>
      _numbers.lines;
  final List<ReadabilityIssue> Function() _inspect;
  final Iterable<Diagnostic?> Function() _glyphWarnings;
  late final readability = List<ReadabilityIssue>.unmodifiable([
    ..._numbers.issues,
    ..._inspect(),
  ]);
  late final _outside =
      readability
          .where((issue) => issue.kind == ReadabilityKind.outside)
          .length;
  late final _prepared = _prepareFrame();
  PreparedFrameLayout get frame => _prepared.frame;
  String? get layoutError => _prepared.error?.call();
  Iterable<CoreText> get captionWarnings =>
      sheet.devices.isEmpty
          ? const []
          : drawing.layout.captionWarnings;
  final _diagnostics = <String, List<String>>{};
  List<String> get diagnostics => _diagnostics.putIfAbsent(
    Languages.current,
    () => List.unmodifiable([
      if (layoutError case final error?) error,
      for (final warning in captionWarnings) warning.render(),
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

typedef _CachedLayout =
    ({ExportFonts? fonts, PrintMode mode, double width, DocumentLayout layout});
final _cache = Expando<_CachedLayout>();
final _printCache = Expando<_CachedLayout>();

DocumentLayout layoutDocument(
  EcadProject project, {
  ExportOptions options = const ExportOptions(),
}) {
  requireValidProject(project);
  return _layoutDocument(project, options: options).last!;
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
  yield* validateProjectStructure(project).map((_) => null);
  if (project.pages.any(
    (sheet) =>
        sheet.type.electrical &&
        (sheetIds == null || sheetIds.contains(sheet.id)),
  )) {
    yield* ProjectResolver(project).prepareDrawing().map((_) => null);
  }
  for (final layout in _layoutDocument(project, options: options)) {
    if (layout != null) {
      yield* layout._prepareFrames(sheetIds).map((_) => null);
    }
    yield layout;
  }
}

Iterable<DocumentLayout?> _layoutDocument(
  EcadProject project, {
  EcadProject? reportSource,
  Map<String, ReportData>? data,
  ExportOptions options = const ExportOptions(),
}) sync* {
  final cache =
      options.minimumWidthMm == 0 && options.mode == PrintMode.colour
          ? _cache
          : _printCache;
  final cached = reportSource == null ? cache[project] : null;
  if (cached != null &&
      cached.mode == options.mode &&
      cached.width == options.minimumWidthMm &&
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
    late final checks = _checkPrinted(printed, printed.geometry);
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
          glyphWarnings: () => pdfGlyphWarnings(resolver, sheet),
          inspect: () => checks,
          options: options,
        ),
      );
      yield null;
    }
  }
  final result = DocumentLayout(project.revision, pages, reports);
  if (reportSource == null) {
    cache[project] = (
      fonts: ExportFonts.loaded,
      mode: options.mode,
      width: options.minimumWidthMm,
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
  ExportOptions options = const ExportOptions(),
  int sheetCount = 1,
  ReportPage? report,
  LocalizedText? error,
  bool pending = false,
}) => DocumentPage._(
  printed: PrintedDocument(project).sheet(sheet),
  glyphWarnings: () => pdfGlyphWarnings(ProjectResolver(project), sheet),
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
  inspect: () => _checkPrinted(PrintedDocument(project).sheet(sheet), geometry),
  options: options,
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
    await nextReportBatch();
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
  late final Future<_Tables> result = _run();
  Isolate? _worker;
  int _readers = 0;
  bool _finished = false;
  bool cancelled = false;

  void release() {
    if (--_readers > 0 || _finished) return;
    cancelled = true;
    _tables[project] = null;
    _worker?.kill(priority: Isolate.immediate);
  }

  Future<_Tables> _run() async {
    try {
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

bool _needsBatches(EcadProject project) {
  var size = project.components.length + project.pages.length;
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

bool needsReportBatches(EcadProject project) =>
    _batchReports[project] ??=
        project.pages.any((s) => s.report != null) && _needsBatches(project);

ReportData _csvData((EcadProject, String) source) =>
    buildReport(source.$1, source.$1.sheetById(source.$2)!, forCsv: true);

Future<ReportData> prepareCsvData(EcadProject project, Sheet sheet) async {
  if (!needsReportBatches(project)) {
    return buildReport(project, sheet, forCsv: true);
  }
  if (BomReportKind.wiringReports.contains(sheet.report?.kind)) {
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
    await Future<void>.delayed(Duration.zero);
    if (generation != _generation) return;
    try {
      final tables = await job.result;
      if (generation != _generation) return;
      final clock = Stopwatch()..start();
      for (final _ in _layoutDocument(project, data: tables)) {
        if (clock.elapsedMicroseconds < _batchMicros) continue;
        await nextReportBatch();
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
  PrintedSheet printed,
  void Function(String, Rect) check,
) {
  if (printed.sheet.mountingView case final view?) {
    final mounting = printed.mounting;
    final t = mounting.transform;
    final layout = mounting.layout;
    final p = t.toSheet(Vec2.zero),
        q = t.toSheet(Vec2(layout.widthMm, layout.heightMm));
    check(layout.id, Rect.fromLTRB(p.x, p.y, q.x, q.y));
    for (final annotation in prepareMountingAnnotations(mounting)) {
      check(annotation.placementId, annotation.bounds);
    }
    if (mounting.caption case final caption?) {
      final label = reportTextPainter(caption, mountingCaptionSize);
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

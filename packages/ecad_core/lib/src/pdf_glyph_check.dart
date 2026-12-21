// SPDX-License-Identifier: GPL-3.0-or-later
import 'bom.dart';
import 'catalog.dart';
import 'continuation_text.dart';
import 'graphics.dart';
import 'model.dart';
import 'print_text.dart';
import 'printed_sheet.dart';
import 'harness.dart';
import 'resolver.dart';
import 'validation.dart';

enum _Source {
  metadata,
  frame,
  report,
  row,
  graphic,
  placement,
  device,
  marker,
}

final _missingPageGlyphs = Expando<bool>();
final _warnings = Expando<Map<String, List<Diagnostic>>>();

void reuseDrawingChecks(EcadProject before, EcadProject after, String sheetId) {
  final old = before.sheetById(sheetId)!;
  final edited = after.sheetById(sheetId)!;
  if (!old.sameCircuitAndMetadata(edited)) return;
  reuseReportData(before, after, null);
  if (_warnings[before] case final cached?) {
    _warnings[after] = Map.of(cached)..remove(sheetId);
  }
  _missingPageGlyphs[after] = _missingPageGlyphs[before];
}

Iterable<Diagnostic?> pdfGlyphWarnings(
  ProjectResolver resolver,
  Sheet sheet,
) sync* {
  final project = resolver.project;
  final cache = _warnings[project] ??= {};
  if (cache[sheet.id] case final cached?) {
    yield* cached;
    return;
  }
  final number = fullPageDesignation(sheet);
  final page = visibleDrawingText(number);
  final seen = <String>{};
  final warnings = <Diagnostic>[];
  Iterable<Diagnostic?> check(
    _Source source,
    String id,
    String value, {
    String? componentId,
    String? deviceId,
    String? graphicId,
    String? markerId,
    Vec2? position,
  }) sync* {
    for (final result in printIssues(
      value,
      metadata: source == _Source.metadata,
    )) {
      if (result == null) {
        yield null;
        continue;
      }
      final (char, issue) = result;
      final code = char.runes
          .map(
            (rune) =>
                'U+${rune.toRadixString(16).padLeft(4, '0').toUpperCase()}',
          )
          .join(' ');
      final key = '${source.name}/$id/$code';
      if (!seen.add('${issue.name}/$key')) continue;
      warnings.add(
        Diagnostic(
          severity: DiagnosticSeverity.warning,
          code: switch (issue) {
            PrintIssue.omitted => 'pdf_ignored_control',
            PrintIssue.composite => 'pdf_composite_glyph',
            PrintIssue.orphan => 'pdf_orphan_mark',
            PrintIssue.invalid || PrintIssue.missing => 'pdf_missing_glyph',
          },
          text: switch (issue) {
            PrintIssue.omitted => Msg.ignoredPrintControl(page, id, code),
            PrintIssue.invalid => Msg.invalidPrintCharacter(page, id, code),
            PrintIssue.orphan => Msg.orphanPrintMark(page, id, code),
            PrintIssue.missing => Msg.pdfMissingGlyph(page, id, char, code),
            PrintIssue.composite => Msg.compositePrintGlyph(
              page,
              id,
              char,
              code,
            ),
          },
          sourceKey: key,
          sheetId: sheet.id,
          componentId: componentId,
          deviceId: deviceId,
          graphicId: graphicId,
          markerId: markerId,
          position: position,
          orderKey: key,
        ),
      );
    }
  }

  if (sheet.id == project.pages.first.id) {
    yield* check(_Source.metadata, 'project.name', project.name);
    yield* check(_Source.metadata, 'project.description', project.description);
  }
  yield* check(_Source.metadata, 'sheet.name', sheet.name);
  yield* check(_Source.metadata, 'sheet.number', number);
  final template = resolveSheetFrame(project, sheet);
  if (template != null) {
    try {
      final frame = bindFrame(
        layoutFrameGeometry(sheet.paperSizeMm, template),
        project,
        sheet,
        FramePageContext(
          number: number,
          documentIndex: 1,
          documentCount: project.pages.length,
        ),
      );
      for (final field in frame.texts) {
        yield* check(_Source.frame, field.id, field.text);
      }
    } on EcadException {
      // The frame has its own layout error when binding fails.
    }
  }
  if (sheet.harnessId != null) {
    for (final _ in HarnessIndex(project).prepare()) {
      yield null;
    }
    final board = PrintedDocument(project).sheet(sheet).nailboard!;
    for (final text in board.texts) {
      yield* check(_Source.row, text.id, text.run.source);
    }
    for (final (i, source) in board.omitted.indexed) {
      warnings.add(
        Diagnostic(
          severity: DiagnosticSeverity.warning,
          code: 'nailboard_text_omitted',
          text: Msg.nailboardOmission(page, source),
          sheetId: sheet.id,
          sourceKey: '${sheet.id}/board/$i',
        ),
      );
    }
  }
  if (sheet.report case final spec?) {
    yield* check(
      _Source.report,
      sheet.id,
      spec.title.isEmpty ? sheet.name : spec.title,
    );
    yield* check(_Source.report, sheet.id, spec.note);
    late ReportData report;
    for (final step in prepareReport(project, sheet)) {
      if (step == null) {
        yield null;
      } else {
        report = step;
      }
    }
    for (final column in report.columns) {
      yield* check(_Source.report, sheet.id, column);
    }
    for (final row in report.rows) {
      yield null;
      for (final value in row.cells) {
        yield* check(
          _Source.row,
          row.sourceKey,
          value,
          componentId: row.componentIds.singleOrNull,
        );
      }
    }
  } else {
    for (final g in sheet.visibleGraphics(
      printing: true,
      resolveStyles: false,
    )) {
      yield null;
      if (g.opacity == 0) continue;
      final value =
          g.kind == DrawingKind.text
              ? g.text
              : g.dimensionLabel(project.documentLanguage)?.text;
      if (value != null) {
        yield* check(
          _Source.graphic,
          g.id,
          value,
          graphicId: g.id,
          position: g.position,
        );
      }
    }
    if (sheet.mountingView case final view?) {
      final printed = SchematicPrint(resolver, sheet);
      for (final placement in resolver.layouts[view.layoutId]!.placements) {
        yield null;
        final value = printed.mounting(placement)?.text;
        if (value == null || !printWarnings.hasMatch(value)) continue;
        yield* check(
          _Source.placement,
          placement.id,
          value,
          componentId: placement.componentId,
          position: MountingTransform(sheet, view).toSheet(placement.centerMm),
        );
      }
    }
    final checkPageReferences =
        _missingPageGlyphs[project] ??= project.pages.any(
          (s) => printWarnings.hasMatch(fullPageDesignation(s)),
        );
    for (final device in sheet.devices) {
      yield null;
      final part = resolver.components[device.componentId]!;
      Iterable<Diagnostic?> label(String value) => check(
        _Source.device,
        device.id,
        value,
        componentId: part.id,
        deviceId: device.id,
        position: device.position,
      );
      if (device.symbol case TerminalSymbolSpec(:final hideStripLabel)) {
        if (!hideStripLabel) yield* label(resolver.terminalStripLabel(part));
        yield* label(resolver.terminalKey(part, device.functionId));
      } else {
        yield* label(
          resolver.fullDesignation(part, functionId: device.functionId),
        );
        yield* label(part.description);
        yield* label(
          deviceSubtitle(
                device,
                part,
                resolver.articles[part.valueArticleId],
                project.documentLanguage,
              ) ??
              '',
        );
        for (final pin in resolver.pinLabels(device)) {
          yield* label(pin.text);
        }
        if (device.symbol is BuiltinSymbolSpec) {
          for (final item
              in resolver.builtinGraphics(device).whereType<SymbolText>()) {
            yield* label(item.text);
          }
        }
        if (device.labels.contactImage?.form == ContactImageForm.mirror) {
          for (final row in resolver.contactRows(device)) {
            yield* label(row.left);
            yield* label(row.right);
          }
        }
      }
      if (checkPageReferences) {
        for (final target in resolver.otherOccurrences(device)) {
          yield* label(fullPageDesignation(target.sheet));
        }
      }
    }
    for (final marker in sheet.continuations) {
      yield null;
      Iterable<Diagnostic?> label(String value) => check(
        _Source.marker,
        marker.id,
        value,
        markerId: marker.id,
        position: marker.position,
      );
      yield* label(resolver.links[marker.linkId]!.label);
      for (final target in resolver.continuations.drawingTargets(marker)) {
        yield* label(
          ContinuationText(resolver).reference(sheet, marker, target),
        );
      }
    }
  }
  cache[sheet.id] = warnings;
  yield* warnings;
}

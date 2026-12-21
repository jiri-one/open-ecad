// SPDX-License-Identifier: GPL-3.0-or-later
import 'bom.dart';
import 'catalog.dart';
import 'contact_image.dart';
import 'continuation_text.dart';
import 'graphics.dart';
import 'model.dart';
import 'print_text.dart';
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
  reuseReportRows(before, after);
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
  void check(
    _Source source,
    String id,
    String value, {
    String? componentId,
    String? deviceId,
    String? graphicId,
    String? markerId,
    Vec2? position,
  }) {
    for (final (char, issue) in printIssues(
      value,
      metadata: source == _Source.metadata,
    )) {
      final code = char.runes
          .map(
            (rune) =>
                'U+${rune.toRadixString(16).padLeft(4, '0').toUpperCase()}',
          )
          .join(' ');
      final key = '${source.name}/$id/$code';
      if (!seen.add(key)) continue;
      warnings.add(
        Diagnostic(
          severity: DiagnosticSeverity.warning,
          code: switch (issue) {
            PrintIssue.omitted => 'pdf_ignored_control',
            PrintIssue.composite => 'pdf_composite_glyph',
            PrintIssue.invalid || PrintIssue.missing => 'pdf_missing_glyph',
          },
          text: switch (issue) {
            PrintIssue.omitted => Msg.ignoredPrintControl(page, id, code),
            PrintIssue.invalid => Msg.invalidPrintCharacter(page, id, code),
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
    check(_Source.metadata, 'project.name', project.name);
    check(_Source.metadata, 'project.description', project.description);
  }
  check(_Source.metadata, 'sheet.name', sheet.name);
  check(_Source.metadata, 'sheet.number', number);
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
        check(_Source.frame, field.id, field.text);
      }
    } on EcadException {
      // The frame has its own layout error when binding fails.
    }
  }
  if (sheet.report case final spec?) {
    check(
      _Source.report,
      sheet.id,
      spec.title.isEmpty ? sheet.name : spec.title,
    );
    check(_Source.report, sheet.id, spec.note);
    late ReportData report;
    for (final step in prepareReport(project, sheet)) {
      if (step == null) {
        yield null;
      } else {
        report = step;
      }
    }
    for (final row in report.rows) {
      yield null;
      for (final value in row.cells) {
        check(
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
      if (value != null)
        check(
          _Source.graphic,
          g.id,
          value,
          graphicId: g.id,
          position: g.position,
        );
    }
    if (sheet.mountingView case final view?) {
      for (final placement in resolver.layouts[view.layoutId]!.placements) {
        yield null;
        final part = resolver.components[placement.componentId]!;
        final value = resolver.fullDesignation(part);
        if (!printWarnings.hasMatch(value)) continue;
        final box = resolver.mountingBounds(placement);
        if (box == null || !visibleInMountingView(box, sheet)) continue;
        check(
          _Source.placement,
          placement.id,
          value,
          componentId: part.id,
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
      void label(String value) => check(
        _Source.device,
        device.id,
        value,
        componentId: part.id,
        deviceId: device.id,
        position: device.position,
      );
      if (device.symbol case TerminalSymbolSpec(:final hideStripLabel)) {
        if (!hideStripLabel) label(resolver.terminalStripLabel(part));
        label(resolver.terminalKey(part, device.functionId));
      } else {
        label(resolver.fullDesignation(part, functionId: device.functionId));
        label(part.description);
        label(
          deviceSubtitle(
                device,
                part,
                resolver.articles[part.articleId],
                project.documentLanguage,
              ) ??
              '',
        );
        for (final pin in resolver.pinLabels(device)) {
          label(pin.text);
        }
        if (device.symbol is BuiltinSymbolSpec) {
          for (final item
              in resolver.builtinGraphics(device).whereType<SymbolText>()) {
            label(item.text);
          }
        }
        if (device.labels.contactImage?.form == ContactImageForm.mirror) {
          for (final row in resolver.contactRows(device)) {
            label(row.left);
            label(row.right);
          }
        }
      }
      if (checkPageReferences) {
        for (final target in resolver.otherOccurrences(device)) {
          label(fullPageDesignation(target.sheet));
        }
      }
    }
    for (final marker in sheet.continuations) {
      yield null;
      void label(String value) => check(
        _Source.marker,
        marker.id,
        value,
        markerId: marker.id,
        position: marker.position,
      );
      label(resolver.links[marker.linkId]!.label);
      for (final target in resolver.continuations.drawingTargets(marker)) {
        label(ContinuationText(resolver).reference(sheet, marker, target));
      }
    }
  }
  cache[sheet.id] = warnings;
  yield* warnings;
}

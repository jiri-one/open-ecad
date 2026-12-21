// SPDX-License-Identifier: GPL-3.0-or-later
import 'bom.dart';
import 'catalog.dart';
import 'contact_image.dart';
import 'continuation_text.dart';
import 'graphics.dart';
import 'model.dart';
import 'pdf_glyphs.g.dart';
import 'resolver.dart';
import 'validation.dart';

final _missingPageGlyphs = Expando<bool>();
final _warnings = Expando<Map<String, List<Diagnostic>>>();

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
  final page = fullPageDesignation(sheet);
  final seen = <(String, int)>{};
  final warnings = <Diagnostic>[];
  void check(
    String id,
    String value, {
    String? componentId,
    String? deviceId,
    String? graphicId,
    String? markerId,
    Vec2? position,
  }) {
    for (final match in unsupportedPdfGlyph.allMatches(value)) {
      final char = match[0]!;
      final rune = char.runes.first;
      if (!seen.add((id, rune))) continue;
      final code = rune.toRadixString(16).padLeft(4, '0').toUpperCase();
      warnings.add(
        Diagnostic(
          severity: DiagnosticSeverity.warning,
          code: 'pdf_missing_glyph',
          text: Msg.pdfMissingGlyph(page, id, char, 'U+$code'),
          sheetId: sheet.id,
          componentId: componentId,
          deviceId: deviceId,
          graphicId: graphicId,
          markerId: markerId,
          position: position,
          orderKey: '$id/$code',
        ),
      );
    }
  }

  final template = resolveSheetFrame(project, sheet);
  if (template != null) {
    try {
      final frame = bindFrame(
        layoutFrameGeometry(sheet.paperSizeMm, template),
        project,
        sheet,
        FramePageContext(
          number: page,
          documentIndex: 1,
          documentCount: project.pages.length,
        ),
      );
      for (final field in frame.texts) {
        check(field.id, field.text);
      }
    } on EcadException {
      // The frame has its own layout error when binding fails.
    }
  }
  if (sheet.report case final spec?) {
    check(sheet.id, spec.title.isEmpty ? sheet.name : spec.title);
    check(sheet.id, spec.note);
    for (final row in buildReport(project, sheet).rows) {
      yield null;
      for (final value in row.cells) {
        check(row.sourceKey, value, componentId: row.componentIds.singleOrNull);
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
        check(g.id, value, graphicId: g.id, position: g.position);
    }
    if (sheet.mountingView case final view?) {
      for (final placement in resolver.layouts[view.layoutId]!.placements) {
        yield null;
        final part = resolver.components[placement.componentId]!;
        final value = resolver.fullDesignation(part);
        if (!unsupportedPdfGlyph.hasMatch(value)) continue;
        final box = resolver.mountingBounds(placement);
        if (box == null || !visibleInMountingView(box, sheet)) continue;
        check(
          placement.id,
          value,
          componentId: part.id,
          position: MountingTransform(sheet, view).toSheet(placement.centerMm),
        );
      }
    }
    final checkPageReferences =
        _missingPageGlyphs[project] ??= project.pages.any(
          (s) => unsupportedPdfGlyph.hasMatch(fullPageDesignation(s)),
        );
    for (final device in sheet.devices) {
      yield null;
      final part = resolver.components[device.componentId]!;
      void label(String value) => check(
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

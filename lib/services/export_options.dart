// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';

import '../l10n/language.dart';

enum PrintMode { colour, grayscale, monochrome }

class ExportOptions {
  const ExportOptions({
    this.sheetIds,
    this.mode = PrintMode.colour,
    this.minimumWidthMm = 0,
  });

  final Set<String>? sheetIds;
  final PrintMode mode;
  final double minimumWidthMm;

  Set<String>? resolve(EcadProject project, String? sheetId) {
    final ids = sheetIds;
    if (!minimumWidthMm.isFinite || minimumWidthMm < 0) {
      throw LocalizedFormatException(() => l10n.enterValidNumbers);
    }
    if (ids != null &&
        (ids.isEmpty ||
            !project.pages.map((s) => s.id).toSet().containsAll(ids))) {
      throw LocalizedFormatException(() => l10n.sheetToExportDoesNotExist);
    }
    if (sheetId == null) return ids == null ? null : Set.unmodifiable(ids);
    if (project.sheetById(sheetId) == null ||
        ids != null && !ids.contains(sheetId)) {
      throw LocalizedFormatException(() => l10n.sheetToExportDoesNotExist);
    }
    return {sheetId};
  }
}

Set<String> selectExportSheets(List<Sheet> sheets, String expression) {
  if (expression.trim().isEmpty) return {for (final sheet in sheets) sheet.id};
  final indices = <String, Set<int>>{};
  for (final (i, sheet) in sheets.indexed) {
    for (final key in [sheet.number, fullPageDesignation(sheet)]) {
      (indices[referenceKey(key)] ??= {}).add(i);
    }
  }

  final selected = <int>{};
  for (final token in expression.split(RegExp('[,;]'))) {
    final key = referenceKey(token);
    final exact = indices[key];
    if (exact != null) {
      if (exact.length != 1) _ambiguous(token);
      selected.add(exact.single);
      continue;
    }

    // A hyphen can belong to either sheet number or to a product designation.
    (int, int)? range;
    for (final separator in RegExp('[-–]').allMatches(key)) {
      final left = indices[key.substring(0, separator.start).trim()];
      final right = indices[key.substring(separator.end).trim()];
      if (left == null || right == null) continue;
      if (range != null || left.length != 1 || right.length != 1) {
        _ambiguous(token);
      }
      range = (left.single, right.single);
    }
    if (range != null) {
      final (a, b) = range;
      for (var i = math.min(a, b); i <= math.max(a, b); i++) {
        selected.add(i);
      }
      continue;
    }
    final section = _sectionIndices(sheets, key).toList();
    if (section.isEmpty) {
      throw LocalizedFormatException(
        () => l10n.unknownSheetSelection(token.trim()),
      );
    }
    selected.addAll(section);
  }
  return {
    for (final (i, sheet) in sheets.indexed)
      if (selected.contains(i)) sheet.id,
  };
}

Never _ambiguous(String token) =>
    throw LocalizedFormatException(
      () => l10n.ambiguousSheetSelection(token.trim()),
    );

Iterable<int> _sectionIndices(List<Sheet> sheets, String key) sync* {
  final parts = RegExp(r'([=+&-])([^=+&-]+)').allMatches(key).toList();
  if (parts.isEmpty || parts.map((p) => p[0]).join() != key) return;
  final paths = <String, List<String>>{};
  for (final part in parts) {
    (paths[part[1]!] ??= []).add(part[2]!);
  }
  bool matches(String prefix, List<String> actual) {
    final path = paths[prefix];
    return path == null ||
        path.length <= actual.length &&
            path.indexed.every(
              (entry) => entry.$2 == referenceKey(actual[entry.$1]),
            );
  }

  for (final (i, sheet) in sheets.indexed) {
    final structure = sheet.structure;
    if (matches('=', structure.functionPath) &&
        matches('+', structure.locationPath) &&
        matches('-', structure.productPath) &&
        matches('&', [sheet.documentCode])) {
      yield i;
    }
  }
}

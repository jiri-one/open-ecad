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

  static const maximumWidthMm = PrintedMounting.maximumStrokeMm;
  static const minimumWidthsMm = [.25, .35, .50, maximumWidthMm];
  final Set<String>? sheetIds;
  final PrintMode mode;
  final double minimumWidthMm;

  Set<String>? resolve(EcadProject project, String? sheetId) {
    final ids = sheetIds;
    if (!minimumWidthMm.isFinite ||
        minimumWidthMm < 0 ||
        minimumWidthMm > maximumWidthMm) {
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
  final numbers = <String, Set<int>>{};
  final designations = <String, Set<int>>{};
  for (final (i, sheet) in sheets.indexed) {
    (numbers[referenceKey(sheet.number)] ??= {}).add(i);
    (designations[referenceKey(fullPageDesignation(sheet))] ??= {}).add(i);
  }
  Set<int>? lookup(String token) {
    final key = referenceKey(token);
    return designations[key] ?? numbers[key];
  }

  final selected = <int>{};
  final tokens = _selectionTokens(
    expression,
    numbers.keys.followedBy(designations.keys),
  );
  for (final token in tokens) {
    final key = referenceKey(token);
    final exact = lookup(_unquote(key));
    if (exact != null) {
      if (exact.length != 1) _ambiguous(token);
      selected.add(exact.single);
      continue;
    }

    // A hyphen can belong to either sheet number or to a product designation.
    (int, int)? range;
    for (final separator in _delimiters.allMatches(key)) {
      if (separator[0] != '-' && separator[0] != '–') continue;
      final left = lookup(_unquote(key.substring(0, separator.start).trim()));
      final right = lookup(_unquote(key.substring(separator.end).trim()));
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

final _delimiters = RegExp(r'"(?:[^"]|"")*"|[,;–-]');

String _unquote(String value) =>
    value.length >= 2 && value.startsWith('"') && value.endsWith('"')
        ? value.substring(1, value.length - 1).replaceAll('""', '"')
        : value;

Iterable<String> _selectionTokens(
  String expression,
  Iterable<String> names,
) sync* {
  final list = expression.trim();
  final cuts = [
    for (final match in _delimiters.allMatches(list))
      if (match[0]!.length == 1) match.start,
    list.length,
  ];
  // A pasted designation may span several list entries or range endpoints.
  final special =
      names.where((name) => name.contains(',') || name.contains(';')).toSet();
  final longest = special.fold(
    0,
    (int length, n) => math.max(length, n.length),
  );
  var start = 0;
  for (final (i, end) in cuts.indexed) {
    final first = i == 0 ? 0 : cuts[i - 1] + 1;
    final from = end - list.substring(first, end).trimLeft().length;
    for (var j = i + 1; j < cuts.length && cuts[j - 1] - from < longest; j++) {
      final candidate = list.substring(from, cuts[j]).trimRight();
      if (special.contains(referenceKey(candidate))) {
        throw LocalizedFormatException(
          () => l10n.quoteSheetSelection(candidate),
        );
      }
    }
    if (end == list.length || list[end] == ',' || list[end] == ';') {
      yield list.substring(start, end);
      start = end + 1;
    }
  }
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

// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:characters/characters.dart';

import 'commands.dart';
import 'model.dart';
import 'resolver.dart';
import 'printed_text.dart';
import 'search_text.dart';
import 'wire_numbering.dart';

enum DeviceProperty {
  designation,
  description,
  location,
  quantity,
  articleName,
  manufacturer,
  partNumber,
  specification,
  width,
  height,
  depth,
  sheet,
  rotation,
  wireNumber;

  int? get replacementLimit => switch (this) {
    description => ProjectLimits.maxComponentDescription,
    location => ProjectLimits.maxComponentLocation,
    _ => null,
  };
}

enum PropertyUnit { piece, metre, millimetre, degree }

enum PropertyType { text, integer, decimal }

enum PropertySource { component, article, occurrence }

final class DevicePropertyValue {
  const DevicePropertyValue._(
    this.component,
    this.key,
    this.value, {
    this.unit,
    this.article,
    this.occurrence,
    this.endpoint,
    this.endpointSheet,
    this.wire,
    this.unplacedDesignation,
  });

  final Component? component;
  final DeviceProperty key;
  final Object value;
  final PropertyUnit? unit;
  final Article? article;
  final DeviceOccurrence? occurrence;
  final WireEndpoint? endpoint;
  final Sheet? endpointSheet;
  final WireNumberHit? wire;
  final String? unplacedDesignation;

  PropertyType get type => switch (unit) {
    null => PropertyType.text,
    PropertyUnit.piece => PropertyType.integer,
    _ => PropertyType.decimal,
  };

  PropertySource get source =>
      occurrence != null || endpoint != null || wire != null
          ? PropertySource.occurrence
          : article != null
          ? PropertySource.article
          : PropertySource.component;

  String display(String language) {
    if (value is String) return value as String;
    final number = Languages.decimal(
      value.toString().replaceFirst(RegExp(r'\.0$'), ''),
      language,
    );
    return switch (unit!) {
      PropertyUnit.piece =>
        '$number ${(value == 1 ? Msg.pc : Msg.pcs).render(language)}',
      PropertyUnit.metre => '$number m',
      PropertyUnit.millimetre => '$number mm',
      PropertyUnit.degree => '$number°',
    };
  }
}

extension DeviceProperties on ProjectResolver {
  Iterable<DevicePropertyValue> properties({DeviceProperty? key}) sync* {
    bool include(DeviceProperty field) => key == null || key == field;
    if (key != DeviceProperty.sheet && key != DeviceProperty.rotation) {
      for (final c in project.components) {
        final article = articles[c.articleId];
        for (final (field, text, owner) in [
          if (include(DeviceProperty.designation))
            (DeviceProperty.designation, fullDesignation(c), null),
          (DeviceProperty.description, c.description, null),
          (DeviceProperty.location, c.location, null),
          if (article != null) ...[
            (DeviceProperty.articleName, article.name, article),
            (DeviceProperty.manufacturer, article.manufacturer, article),
            (DeviceProperty.partNumber, article.partNumber, article),
            (DeviceProperty.specification, article.specification, article),
          ],
        ]) {
          if (include(field) && text != null && text.isNotEmpty) {
            yield DevicePropertyValue._(c, field, text, article: owner);
          }
        }
        final quantity = c.quantity;
        if (include(DeviceProperty.quantity) && quantity.baseUnits != null) {
          final pieces = quantity.unit == QuantityUnit.piece;
          yield DevicePropertyValue._(
            c,
            DeviceProperty.quantity,
            pieces ? quantity.baseUnits! : quantity.baseUnits! / 1000,
            unit: pieces ? PropertyUnit.piece : PropertyUnit.metre,
          );
        }
        if (!include(DeviceProperty.width) &&
            !include(DeviceProperty.height) &&
            !include(DeviceProperty.depth)) {
          continue;
        }
        final own = c.mountingSizeOverrideMm;
        final size = dimensionsFor(c);
        for (final (field, amount, override) in [
          (DeviceProperty.width, size.width, own?.width),
          (DeviceProperty.height, size.height, own?.height),
          (DeviceProperty.depth, size.depth, own?.depth),
        ]) {
          if (include(field) && amount != null) {
            yield DevicePropertyValue._(
              c,
              field,
              amount,
              unit: PropertyUnit.millimetre,
              article: override == null ? article : null,
            );
          }
        }
      }
    }
    if (!include(DeviceProperty.sheet) && !include(DeviceProperty.rotation))
      return;
    for (final sheet in project.pages) {
      for (final device in sheet.devices) {
        final c = components[device.componentId]!;
        final occurrence = (sheet: sheet, device: device);
        if (include(DeviceProperty.sheet)) {
          yield DevicePropertyValue._(
            c,
            DeviceProperty.sheet,
            fullPageDesignation(sheet),
            occurrence: occurrence,
          );
        }
        if (include(DeviceProperty.rotation)) {
          yield DevicePropertyValue._(
            c,
            DeviceProperty.rotation,
            device.rotation,
            unit: PropertyUnit.degree,
            occurrence: occurrence,
          );
        }
      }
    }
  }
}

final class PropertyMatch {
  const PropertyMatch._(this.property, this.lockedSheet, this.replacement);

  final DevicePropertyValue property;
  final Sheet? lockedSheet;
  bool get locked => lockedSheet != null;
  final String? replacement;
}

final class PropertyPreview {
  PropertyPreview._(this._project, List<PropertyMatch> matches)
    : matches = List.unmodifiable(matches);

  final EcadProject _project;
  final List<PropertyMatch> matches;

  List<UpdateComponent> commandsFor(
    EcadProject current, {
    Set<String> skip = const {},
  }) {
    if (!identical(_project, current)) {
      throw const EcadException(
        Msg.schematicPreviewChanged,
        code: 'stale_preview',
      );
    }
    final commands = <UpdateComponent>[];
    for (final match in matches) {
      final c = match.property.component;
      final next = match.replacement;
      if (next == null || c == null || skip.contains(c.id)) continue;
      commands.add(
        UpdateComponent(
          match.property.key == DeviceProperty.description
              ? c.copyWith(description: next)
              : c.copyWith(location: next),
        ),
      );
    }
    return commands;
  }
}

final class PropertySearch {
  PropertySearch(
    this.text, {
    this.key,
    this.caseSensitive = false,
    this.wholeWord = false,
    this.wireSheetId,
    this.series,
    this.replacement,
  });

  final String text;
  final DeviceProperty? key;
  final bool caseSensitive;
  final bool wholeWord;
  final String? wireSheetId, series;
  final String? replacement;

  PropertyPreview preview(ProjectResolver resolver, String language) =>
      previewSteps(resolver, language).last!;

  Iterable<PropertyPreview?> previewSteps(
    ProjectResolver resolver,
    String language,
  ) sync* {
    final results = <PropertyMatch>[];
    if (text.isEmpty || text.length > ProjectLimits.maxComponentDescription) {
      yield PropertyPreview._(resolver.project, results);
      return;
    }
    final needle = caseSensitive ? text : foldForSearch(text);
    if (needle.isEmpty) {
      yield PropertyPreview._(resolver.project, results);
      return;
    }
    final literal = RegExp.escape(needle);
    const word = r'[\p{L}\p{M}\p{N}_]';
    final pattern = RegExp(
      wholeWord ? '(?<!$word)(?=$literal(?!$word))' : '(?=$literal)',
      unicode: true,
    );
    final limit = key?.replacementLimit;
    final replace = limit == null ? null : replacement;
    final locked = <String, Sheet>{};
    if (replace != null) {
      for (final item in lockedComponents(resolver.project)) {
        locked[item.componentId] = item.sheet;
        yield null;
      }
    }
    if (key == null || key == DeviceProperty.wireNumber) {
      for (final hit in WireNumbering(
        resolver.project,
      ).occurrences(text, sheetId: wireSheetId, series: series)) {
        final number = hit.binding.number;
        if (caseSensitive &&
            number != printedIdentifier(text) &&
            csvCellText(number) != printedIdentifier(text))
          continue;
        final property = DevicePropertyValue._(
          null,
          DeviceProperty.wireNumber,
          number,
          endpointSheet: hit.sheet,
          wire: hit,
        );
        results.add(PropertyMatch._(property, null, null));
        yield null;
      }
      if (key == DeviceProperty.wireNumber) {
        yield PropertyPreview._(resolver.project, results);
        return;
      }
    }
    var matchedAddress = false;
    if (key == null || key == DeviceProperty.designation) {
      for (final _ in resolver.prepareAddresses()) {
        yield null;
      }
      for (final hit in resolver.addresses.search(text)) {
        final (:sheet, :ref, text: name, :componentId, :unplacedDesignation) =
            hit;
        if (caseSensitive && name != printedText(text)) continue;
        final device =
            ref is TerminalRef ? sheet!.deviceById(ref.deviceId) : null;
        matchedAddress = true;
        final property = DevicePropertyValue._(
          resolver.components[device?.componentId ?? componentId],
          DeviceProperty.designation,
          name,
          occurrence: device == null ? null : (sheet: sheet!, device: device),
          endpoint: ref,
          endpointSheet: sheet,
          unplacedDesignation: unplacedDesignation,
        );
        results.add(PropertyMatch._(property, null, null));
        yield null;
      }
    }
    var changes = 0;
    for (final property in resolver.properties(key: key)) {
      yield null;
      if (matchedAddress && property.key == DeviceProperty.designation)
        continue;
      final original = property.display(language);
      final hits = _ranges(original, pattern, needle.length).iterator;
      if (!hits.moveNext()) continue;
      final blocked = locked[property.component?.id];
      String? after;
      if (replace != null && blocked == null) {
        final next = _replace(original, hits, replace, limit!);
        if (next != original) {
          if (++changes > ProjectLimits.maxCommands) {
            throw EcadException(
              Msg.proposalExceedsTheLimitOfChanges(ProjectLimits.maxCommands),
              code: 'limit_exceeded',
            );
          }
          after = next;
        }
      }
      results.add(PropertyMatch._(property, blocked, after));
    }
    yield PropertyPreview._(resolver.project, results);
  }

  static final _nonAscii = RegExp(r'[^\x00-\x7f]');

  Iterable<(int, int)> _ranges(
    String original,
    RegExp pattern,
    int length,
  ) sync* {
    final value = caseSensitive ? original : foldForSearch(original);
    late final needsMapping = !caseSensitive && _nonAscii.hasMatch(original);
    Map<int, int>? offsets;
    var next = 0;
    for (final match in pattern.allMatches(value)) {
      final start = match.start;
      if (start < next) continue;
      final end = start + length;
      if (offsets == null && needsMapping) {
        // Folding can remove a mark or expand ß. Only replace complete graphemes.
        offsets = {0: 0};
        var source = 0, folded = 0;
        for (final cluster in original.characters) {
          source += cluster.length;
          folded += foldForSearch(cluster).length;
          offsets[folded] = source;
        }
      }
      if (offsets == null) {
        yield (start, end);
      } else {
        final from = offsets[start], to = offsets[end];
        if (from == null || to == null) continue;
        yield (from, to);
      }
      next = end;
    }
  }

  String _replace(
    String original,
    Iterator<(int, int)> hits,
    String replacement,
    int limit,
  ) {
    const invalid = EcadException(
      Msg.componentTextIsInvalidOrItsDesignation,
      code: 'invalid_metadata',
    );
    if (replacement.length > limit || replacement.contains('\u0000'))
      throw invalid;
    // Repeated matches could expand a valid input far beyond the field limit.
    final result = StringBuffer();
    var offset = 0;
    do {
      final (start, end) = hits.current;
      result
        ..write(original.substring(offset, start))
        ..write(replacement);
      if (result.length > limit) throw invalid;
      offset = end;
    } while (hits.moveNext());
    result.write(original.substring(offset));
    if (result.length > limit) throw invalid;
    return result.toString();
  }
}

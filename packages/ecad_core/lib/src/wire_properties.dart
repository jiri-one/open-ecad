// SPDX-License-Identifier: GPL-3.0-or-later
import 'continuations.dart';
import 'model.dart';
import 'physical_connections.dart';

enum WireOrigin { local, connected, conflict }

typedef WireSource<T extends Object> =
    ({String sheetId, String wireId, T value});

final class WireValue<T extends Object> {
  const WireValue._(this.origin, this.source, this.conflict);

  final WireOrigin origin;
  final WireSource<T> source;
  final WireSource<T>? conflict;
  T? get value => origin == WireOrigin.conflict ? null : source.value;

  Map<String, Object> toJson() {
    Map<String, Object> encode(WireSource<T> row) => {
      'sheetId': row.sheetId,
      'wireId': row.wireId,
      'value': row.value,
    };
    return {
      'origin': origin.name,
      'source': encode(source),
      if (conflict case final other?) 'conflict': encode(other),
    };
  }
}

final class WireProperties {
  const WireProperties._({
    this.crossSectionMm2,
    this.colorCode,
    this.wireClass,
  });

  final WireValue<double>? crossSectionMm2;
  final WireValue<String>? colorCode;
  final WireValue<String>? wireClass;

  Map<String, Object> toJson() => {
    if (crossSectionMm2?.value case final v?) 'effectiveCrossSectionMm2': v,
    if (colorCode?.value case final v?) 'effectiveColorCode': v,
    if (wireClass?.value case final v?) 'effectiveWireClass': v,
    if (crossSectionMm2 != null || colorCode != null || wireClass != null)
      'propertySources': {
        if (crossSectionMm2 != null)
          'crossSectionMm2': crossSectionMm2!.toJson(),
        if (colorCode != null) 'colorCode': colorCode!.toJson(),
        if (wireClass != null) 'wireClass': wireClass!.toJson(),
      },
  };
}

final class _Candidates<T extends Object> {
  WireSource<T>? first, other;

  // A ring has no preferred start, so witnesses must be independent of traversal order.
  void add(String sheetId, String wireId, T? value) {
    if (value == null) return;
    final next = (sheetId: sheetId, wireId: wireId, value: value);
    final old = first;
    if (old == null || wireId.compareTo(old.wireId) < 0) {
      if (old != null && old.value != value) other = old;
      first = next;
    } else if (old.value != value &&
        (other == null || wireId.compareTo(other!.wireId) < 0)) {
      other = next;
    }
  }

  WireValue<T>? resolve(String sheetId, String wireId, T? local) {
    final source = first;
    if (source == null) return null;
    if (local != null) {
      return WireValue._(WireOrigin.local, (
        sheetId: sheetId,
        wireId: wireId,
        value: local,
      ), source.value == local ? other : source);
    }
    return WireValue._(
      other == null ? WireOrigin.connected : WireOrigin.conflict,
      source,
      other,
    );
  }
}

final class _Values {
  final section = _Candidates<double>();
  final color = _Candidates<String>();
  final category = _Candidates<String>();

  void add(String sheetId, Wire w) {
    section.add(sheetId, w.id, w.crossSectionMm2);
    color.add(sheetId, w.id, w.colorCode);
    category.add(sheetId, w.id, w.wireClass);
  }

  WireProperties resolve(String sheetId, Wire w) => WireProperties._(
    crossSectionMm2: section.resolve(sheetId, w.id, w.crossSectionMm2),
    colorCode: color.resolve(sheetId, w.id, w.colorCode),
    wireClass: category.resolve(sheetId, w.id, w.wireClass),
  );
}

final class WirePropertyIndex {
  factory WirePropertyIndex(EcadProject project) =>
      _cache[project] ??= WirePropertyIndex._(project);
  WirePropertyIndex._(this._project);

  static final _cache = Expando<WirePropertyIndex>();
  final EcadProject _project;
  Map<String, WireProperties>? _byWire;

  WireProperties ofWire(String wireId) {
    if (_byWire == null) {
      for (final _ in prepare()) {}
    }
    return _byWire![wireId] ?? const WireProperties._();
  }

  Iterable<void> prepare() sync* {
    if (_byWire != null) return;
    for (final _ in _build()) {
      yield null;
      if (_byWire != null) return;
    }
  }

  Iterable<void> _build() sync* {
    final result = <String, WireProperties>{};
    final seeds = <(Sheet, Wire)>[];
    var work = 0;
    for (final sheet in _project.pages) {
      final analysed = _project.analyses(sheet);
      for (final w in sheet.wires) {
        if (++work % 128 == 0) yield null;
        if (w.crossSectionMm2 == null &&
            w.colorCode == null &&
            w.wireClass == null)
          continue;
        if (analysed) {
          seeds.add((sheet, w));
        } else {
          result[w.id] = (_Values()..add(sheet.id, w)).resolve(sheet.id, w);
        }
      }
      yield null;
    }
    if (seeds.isEmpty) {
      _byWire = result;
      return;
    }

    final seedSheets = {for (final (sheet, _) in seeds) sheet};
    final links = {
      for (final link in _project.continuationLinks) link.id: link.mode,
    };
    late final references = ContinuationIndex.forAnalysis(_project);
    final ends =
        <(String, String?), List<(ContinuationMarker, PhysicalConnection)>>{};
    final pages = <PhysicalConnection, String>{};
    for (final sheet in _project.pages) {
      if (!_project.analyses(sheet)) continue;
      if (sheet.continuations.isEmpty && !seedSheets.contains(sheet)) continue;
      yield* PhysicalConnections.prepare(sheet);
      final markers = {for (final m in sheet.continuations) m.id: m};
      for (final path in PhysicalConnections(sheet).connections) {
        pages[path] = sheet.id;
        if (++work % 128 == 0) yield null;
        for (final end in [path.from, path.to]) {
          if (end is! ContinuationRef) continue;
          final m = markers[end.markerId]!;
          String? pair;
          if (links[m.linkId] == ContinuationMode.pairs) {
            final peer = references.counterparts(m).singleOrNull?.marker;
            if (peer == null) continue;
            pair = m.id.compareTo(peer.id) < 0 ? m.id : peer.id;
          }
          (ends[(m.linkId, pair)] ??= []).add((m, path));
        }
      }
      yield null;
    }

    final adjacent = <PhysicalConnection, List<PhysicalConnection>>{};
    for (final group in ends.values) {
      if (++work % 128 == 0) yield null;
      // A shared net alone cannot identify the other end of a conductor.
      if (group.length != 2 ||
          group.first.$1.id == group.last.$1.id ||
          group.any((end) => end.$1.glyph != ContinuationGlyph.arrow)) {
        continue;
      }
      final a = group.first.$2, b = group.last.$2;
      (adjacent[a] ??= []).add(b);
      (adjacent[b] ??= []).add(a);
    }
    final visited = <PhysicalConnection>{};
    for (final (sheet, wire) in seeds) {
      if (++work % 128 == 0) yield null;
      final start = PhysicalConnections(sheet).ofWire(wire.id)!;
      if (!visited.add(start)) continue;
      final paths = [start];
      final values = _Values();
      for (var i = 0; i < paths.length; i++) {
        final path = paths[i];
        for (final step in path.steps) {
          values.add(pages[path]!, step.wire);
          if (++work % 128 == 0) yield null;
        }
        for (final next in adjacent[path] ?? const <PhysicalConnection>[]) {
          if (visited.add(next)) paths.add(next);
        }
      }
      for (final path in paths) {
        for (final step in path.steps) {
          final w = step.wire;
          result[w.id] = values.resolve(pages[path]!, w);
          if (++work % 128 == 0) yield null;
        }
      }
    }
    _byWire = result;
  }
}

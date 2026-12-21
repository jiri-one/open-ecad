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

  WireProperties _withConflicts(WireProperties all) {
    WireValue<T>? checked<T extends Object>(
      WireValue<T>? own,
      WireValue<T>? evidence,
    ) {
      if (own == null || own.conflict != null || evidence?.conflict == null)
        return own;
      final other =
          evidence!.source.value == own.source.value
              ? evidence.conflict
              : evidence.source;
      return WireValue._(own.origin, own.source, other);
    }

    return WireProperties._(
      crossSectionMm2: checked(crossSectionMm2, all.crossSectionMm2),
      colorCode: checked(colorCode, all.colorCode),
      wireClass: checked(wireClass, all.wireClass),
    );
  }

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
  WirePropertyIndex._(this._project) : _path = null;
  WirePropertyIndex.forPaths(this._project, this._path);
  final String? Function(String wireId)? _path;

  static final _cache = Expando<WirePropertyIndex>();
  final EcadProject _project;
  final _byWire = <String, WireProperties>{};
  final _prepared = <String>{};
  late final _references = ContinuationIndex.forAnalysis(_project);
  late final _modes = {
    for (final link in _project.continuationLinks) link.id: link.mode,
  };

  bool _ready(String? sheetId) =>
      _prepared.length == _project.pages.length || _prepared.contains(sheetId);

  WireProperties ofWire(String wireId, {String? sheetId}) {
    if (!_ready(sheetId)) {
      for (final _ in prepare(sheetId: sheetId)) {}
    }
    return _byWire[wireId] ?? const WireProperties._();
  }

  Iterable<Sheet> _related(String sheetId) sync* {
    final start = _project.sheetById(sheetId);
    if (start == null) return;
    final pending = [start];
    final seen = {start};
    final links = <String>{};
    while (pending.isNotEmpty) {
      final sheet = pending.removeLast();
      yield sheet;
      if (!_project.analyses(sheet)) continue;
      for (final marker in sheet.continuations) {
        final paired = _modes[marker.linkId] == ContinuationMode.pairs;
        if (!paired && !links.add(marker.linkId)) continue;
        final targets =
            paired
                ? _references.counterparts(marker)
                : _references.occurrences(marker.linkId);
        for (final target in targets) {
          if (seen.add(target.sheet)) pending.add(target.sheet);
        }
      }
    }
  }

  Iterable<void> prepare({String? sheetId}) sync* {
    if (_ready(sheetId)) return;
    final sheets = <Sheet>[];
    for (final sheet in sheetId == null ? _project.pages : _related(sheetId)) {
      if (_prepared.contains(sheet.id)) continue;
      sheets.add(sheet);
      if (sheets.length % 64 == 0) yield null;
    }
    final result = <String, WireProperties>{};
    for (final _ in _build(sheets, result)) {
      yield null;
      if (_ready(sheetId)) return;
    }
    _byWire.addAll(result);
    _prepared.addAll(sheets.map((sheet) => sheet.id));
  }

  Iterable<void> _build(
    List<Sheet> sheets,
    Map<String, WireProperties> result,
  ) sync* {
    final seeds = <(Sheet, Wire)>[];
    var work = 0;
    for (final sheet in sheets) {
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
    if (seeds.isEmpty) return;

    final seedSheets = {for (final (sheet, _) in seeds) sheet};
    final ends =
        <(String, String?), List<(ContinuationMarker, PhysicalConnection)>>{};
    final pages = <PhysicalConnection, String>{};
    for (final sheet in sheets) {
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
          if (_modes[m.linkId] == ContinuationMode.pairs) {
            final peer = _references.counterparts(m).singleOrNull?.marker;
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
      final local = <String?, _Values>{};
      for (var i = 0; i < paths.length; i++) {
        final path = paths[i];
        final group = _path?.call(path.steps.first.wire.id);
        final physical = _path == null ? null : local[group] ??= _Values();
        for (final step in path.steps) {
          values.add(pages[path]!, step.wire);
          physical?.add(pages[path]!, step.wire);
          if (++work % 128 == 0) yield null;
        }
        for (final next in adjacent[path] ?? const <PhysicalConnection>[]) {
          if (visited.add(next)) paths.add(next);
        }
      }
      for (final path in paths) {
        final physical = local[_path?.call(path.steps.first.wire.id)];
        for (final step in path.steps) {
          final w = step.wire;
          final all = values.resolve(pages[path]!, w);
          result[w.id] =
              physical == null || local.length == 1
                  ? all
                  : physical.resolve(pages[path]!, w)._withConflicts(all);
          if (++work % 128 == 0) yield null;
        }
      }
    }
  }
}

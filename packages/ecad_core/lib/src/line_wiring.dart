// SPDX-License-Identifier: GPL-3.0-or-later
import 'autoconnect.dart';
import 'catalog.dart';
import 'model.dart';
import 'physical_connections.dart';
import 'wire_numbering.dart';

final class LineWiring {
  LineWiring._(this._project);

  final EcadProject _project;
  late final numbering = WireNumbering(_project);

  static final _cache = Expando<LineWiring>();
  static final _expanded = Expando<Map<String, List<Wire>>>();
  factory LineWiring(EcadProject project) {
    if (_cache[project] == null) {
      for (final _ in prepare(project)) {}
    }
    return _cache[project]!;
  }

  static Iterable<void> prepare(EcadProject project) sync* {
    if (_cache[project] != null) return;
    final result = LineWiring._(project);
    for (final _ in result._build()) {
      if (_cache[project] != null) return;
      yield null;
    }
    _cache[project] ??= result;
  }

  final _poles = <String, List<Wire>>{};
  final _affected = <Sheet>{};
  final _overlaps = <Wire, Sheet>{};
  final _mismatches = <Wire, Sheet>{};
  bool get hasOverlap => _overlaps.isNotEmpty;
  bool get hasGroups => _poles.isNotEmpty;
  bool get incomplete =>
      _mismatches.isNotEmpty ||
      hasOverlap && _project.wiringPriority == WiringPriority.unset;
  bool changes(Sheet sheet) => _affected.contains(sheet);
  Iterable<MapEntry<Wire, Sheet>> get overlaps => _overlaps.entries;
  Iterable<MapEntry<Wire, Sheet>> get mismatches => _mismatches.entries;

  List<Wire>? poles(String id) => _poles[id];

  Iterable<PhysicalConnection> paths(PhysicalConnection path) sync* {
    final wires = _poles[path.steps.first.wire.id];
    if (wires == null) {
      yield path;
    } else {
      for (final wire in wires) {
        yield path.withWire(wire);
      }
    }
  }

  Iterable<Wire> wires(Sheet sheet) {
    final raw = AutoConnect.wires(sheet);
    if (!changes(sheet)) return raw;
    return raw.expand((wire) => _poles[wire.id] ?? [wire]);
  }

  Iterable<void> _build() sync* {
    final project = _project;
    final bundles =
        <String, List<({Sheet sheet, Wire wire, Set<String> other})>>{};
    final devices = <String, Device>{};
    final components = <String>{};
    String? terminal(WireEndpoint? ref) =>
        ref is TerminalRef
            ? terminalIdFor(devices[ref.deviceId]!, ref.portId)
            : null;

    for (final sheet in project.pages) {
      if (sheet.type != SheetType.singleLine ||
          !project.analyses(sheet) ||
          sheet.wires.isEmpty)
        continue;
      for (final device in sheet.devices) {
        devices[device.id] = device;
      }
      for (final w in sheet.wires) {
        yield null;
        final a = sheet.groupedPins(w.from), b = sheet.groupedPins(w.to);
        if (a == null && b == null ||
            w.from is! TerminalRef ||
            w.to is! TerminalRef)
          continue;
        _affected.add(sheet);
        if (a == null || b == null || a.length != b.length) {
          _poles[w.id] = const [];
          _mismatches[w] = sheet;
          continue;
        }
        // Keep the drawing ID for section properties and the block order for phases.
        final expanded = _expanded[sheet] ??= {};
        _poles[w.id] =
            expanded[w.id] ??= List.unmodifiable([
              for (var i = 0; i < a.length; i++)
                w.copyWith(from: a[i], to: b[i]),
            ]);
        void index(List<TerminalRef> from, List<TerminalRef> to) {
          components.add(devices[from.first.deviceId]!.componentId);
          final other = to.map(terminal).whereType<String>().toSet();
          for (final pin in from) {
            (bundles[terminal(pin)!] ??= []).add((
              sheet: sheet,
              wire: w,
              other: other,
            ));
          }
        }

        index(a, b);
        index(b, a);
      }
    }

    if (bundles.isEmpty) return;
    var compare = false;
    for (final sheet in project.pages) {
      if (sheet.type != SheetType.multiLine || !project.analyses(sheet))
        continue;
      for (final device in sheet.devices) {
        if (device.mode != OccurrenceMode.wiring) continue;
        devices[device.id] = device;
        compare |= components.contains(device.componentId);
      }
      yield null;
    }
    if (!compare) return;

    // A competing physical wire may span corners or a pair of sheet markers.
    yield* numbering.prepare();
    for (final target in numbering.targets) {
      yield null;
      if (target.sheets.any((sheet) => sheet.type != SheetType.multiLine))
        continue;
      final matches = bundles[terminal(target.path.from)];
      if (matches == null) continue;
      final end = terminal(target.path.to);
      for (final entry in matches) {
        if (!entry.other.contains(end)) continue;
        _overlaps[entry.wire] = entry.sheet;
        if (project.wiringPriority != WiringPriority.singleLine) {
          _poles[entry.wire.id] = const [];
        }
        if (project.wiringPriority != WiringPriority.multiLine) {
          _affected.addAll(target.sheets);
          for (final step in target.path.steps) {
            _poles[step.wire.id] = const [];
          }
        }
      }
    }
  }
}

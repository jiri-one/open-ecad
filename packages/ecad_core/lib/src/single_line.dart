// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:collection';

import 'autoconnect.dart';
import 'catalog.dart';
import 'commands.dart';
import 'engine.dart';
import 'graphics.dart';
import 'model.dart';
import 'resolver.dart';
import 'sheet_routing.dart';

part 'single_line_projection.dart';
part 'single_line_comparison.dart';

enum LineViewStatus {
  planned(Msg.singleLineOnly),
  paired(Msg.linePaired),
  multiOnly(Msg.lineMultiOnly),
  mismatch(Msg.lineMismatch);

  const LineViewStatus(this.label);
  final CoreText label;
}

typedef _FunctionKey = (String, String);
_FunctionKey _key(Device d) => (d.componentId, d.functionId);

final class LineView {
  LineView._(this.designation, this.status, this.single, this.multi);
  final String designation;
  final LineViewStatus status;
  final DeviceOccurrence? single, multi;
  Device get device => (single ?? multi!).device;

  Map<String, Object> toJson() => {
    'componentId': device.componentId,
    'functionId': device.functionId,
    'designation': designation,
    'status': status.name,
    if (single case final s?) ...{
      'singleSheetId': s.sheet.id,
      'singleDeviceId': s.device.id,
    },
    if (multi case final m?) ...{
      'multiSheetId': m.sheet.id,
      'multiDeviceId': m.device.id,
    },
  };
}

final class LineViewIssue {
  LineViewIssue._(
    this.code,
    this.text,
    this.sheetId,
    this.deviceId, {
    this.componentId,
    this.functionId,
    this.graphicId,
    this.before,
    this.after,
  });
  final String code;
  final CoreText text;
  final String sheetId, deviceId;
  final String? componentId, functionId, graphicId;
  final LineEnds? before, after;
  Map<String, Object> toJson() => {
    'code': code,
    'message': text.render(),
    'sheetId': sheetId,
    'deviceId': deviceId,
    if (componentId != null) 'componentId': componentId!,
    if (functionId != null) 'functionId': functionId!,
    if (graphicId != null) 'graphicId': graphicId!,
    if (before != null) 'before': before!.toJson(),
    if (after != null) 'after': after!.toJson(),
  };
}

typedef LineConductor = ({ResolvedPort from, ResolvedPort to});

bool _supported(DeviceKind? kind) => switch (kind?.function) {
  SymbolFunction.breaker ||
  SymbolFunction.rcbo ||
  SymbolFunction.rcd ||
  SymbolFunction.disconnector ||
  SymbolFunction.motorProtection ||
  SymbolFunction.fuse ||
  SymbolFunction.overload ||
  SymbolFunction.mainContact => definitionFor(kind!).poles != null,
  _ => kind == DeviceKind.motor || kind == DeviceKind.transformer,
};

DeviceKind? _kind(ProjectResolver resolver, Device device) =>
    device.kind ??
    resolver.components[device.componentId]?.electrical
        ?.functionById(device.functionId)
        ?.symbolKind;

bool _candidate(ProjectResolver resolver, Sheet sheet, Device device) {
  if (_supported(_kind(resolver, device))) return true;
  final symbol = device.symbol;
  return sheet.type == SheetType.singleLine &&
      symbol is PortBlockSpec &&
      symbol.ports.map((p) => p.location).toSet().length < symbol.ports.length;
}

final class SingleLineIndex {
  SingleLineIndex._(this.project) : _resolver = ProjectResolver(project);

  factory SingleLineIndex(EcadProject project) => prepare(project).last!;

  static Iterable<SingleLineIndex?> prepare(EcadProject project) sync* {
    final index = SingleLineIndex._(project);
    for (final _ in index._build()) {
      yield null;
    }
    yield index;
  }

  final EcadProject project;
  final ProjectResolver _resolver;
  final _single = _Circuit(), _multi = _Circuit();
  late final List<LineView> rows;
  late final List<LineViewIssue> differences;
  late final List<LineConductor> conductors;

  Iterable<void> _build() sync* {
    final pages = project.pages.where(project.analyses).toList();
    final selected = <_FunctionKey>{};
    final occurrences =
        <_FunctionKey, Map<SheetType, List<DeviceOccurrence>>>{};
    for (final sheet in pages) {
      for (final d in sheet.devices) {
        final key = _key(d);
        if (_candidate(_resolver, sheet, d)) selected.add(key);
        final byType = occurrences.putIfAbsent(key, () => {});
        (byType[sheet.type] ??= []).add((device: d, sheet: sheet));
        yield null;
      }
    }
    final entries = <LineView>[];
    for (final e in occurrences.entries) {
      if (!selected.contains(e.key)) continue;
      entries.add(
        _view(
          _resolver.fullDesignation(_resolver.components[e.key.$1]!),
          e.value[SheetType.singleLine] ?? [],
          e.value[SheetType.multiLine] ?? [],
        ),
      );
      yield null;
    }
    rows = List.unmodifiable(entries);
    yield* _single.build(
      _resolver,
      pages.where((s) => s.type == SheetType.singleLine),
      selected,
    );
    yield* _multi.build(
      _resolver,
      pages.where((s) => s.type == SheetType.multiLine),
      selected,
    );
    conductors = List.unmodifiable(_single.conductors);
    final issues = [..._single.issues];
    // A reference drawing carries no electrical evidence in either direction.
    Iterable<void> compare(
      _Circuit source,
      _Circuit target,
      bool missingMulti,
    ) sync* {
      final seen = <ElectricalNode, ResolvedPort>{};
      for (final entry in source.pins.entries) {
        yield null;
        if (!target.pins.containsKey(entry.key)) continue;
        final first = seen.putIfAbsent(
          source.nets.root(entry.key),
          () => entry.value,
        );
        if (target.nets.root(first.node) == target.nets.root(entry.key)) {
          continue;
        }
        final a = _name(_resolver, first), b = _name(_resolver, entry.value);
        issues.add(
          LineViewIssue._(
            missingMulti ? 'missing_multi' : 'missing_single',
            missingMulti
                ? Msg.lineMissingMulti(a, b)
                : Msg.lineMissingSingle(a, b),
            source.owners[first.ref.deviceId]!,
            first.ref.deviceId,
          ),
        );
      }
    }

    yield* compare(_single, _multi, true);
    yield* compare(_multi, _single, false);
    differences = List.unmodifiable(issues);
  }

  LineView _view(
    String name,
    List<DeviceOccurrence> single,
    List<DeviceOccurrence> multi,
  ) {
    int order(DeviceOccurrence a, DeviceOccurrence b) {
      if (a.device.mode != b.device.mode) {
        return a.device.mode == OccurrenceMode.wiring ? -1 : 1;
      }
      return a.device.id.compareTo(b.device.id);
    }

    single.sort(order);
    multi.sort(order);
    if (single.isEmpty) {
      return LineView._(name, LineViewStatus.multiOnly, null, multi.first);
    }
    if (multi.isEmpty) {
      return LineView._(name, LineViewStatus.planned, single.first, null);
    }
    // Keep the conflicting pair navigable even when a matching view comes first.
    for (final m in multi) {
      if (!_matches(single.first.device, m.device)) {
        return LineView._(name, LineViewStatus.mismatch, single.first, m);
      }
    }
    for (final s in single.skip(1)) {
      if (!_matches(s.device, multi.first.device)) {
        return LineView._(name, LineViewStatus.mismatch, s, multi.first);
      }
    }
    return LineView._(name, LineViewStatus.paired, single.first, multi.first);
  }

  bool _matches(Device s, Device m) {
    final a = _kind(_resolver, s), b = _kind(_resolver, m);
    if (a != null && b != null && a != b) return false;
    final x = _powerSymbol(_resolver, s), y = _powerSymbol(_resolver, m);
    if (x != null && y != null) {
      return x.bindings.entries.every((e) => y.bindings[e.key] == e.value);
    }
    final left = _resolver.ports(s).map((p) => p.node).toSet();
    final right = _resolver.ports(m).map((p) => p.node).toSet();
    return left.length == right.length && left.containsAll(right);
  }

  SingleLinePreview preview(String sheetId) => previewSteps(sheetId).last!;

  Iterable<SingleLinePreview?> previewSteps(String sheetId) =>
      _projectSheet(this, _resolver.requireSheet(sheetId));

  LineComparison compare(String sheetId) => compareSteps(sheetId).last!;

  Iterable<LineComparison?> compareSteps(String sheetId) {
    final sheet = _resolver.requireSheet(sheetId);
    final source = project.lineSource(sheet);
    return _compareSheet(
      _resolver,
      sheet,
      source,
      source.type == SheetType.multiLine ? _multi : _single,
    );
  }
}

String _name(ProjectResolver resolver, ResolvedPort p) {
  final component = resolver.components[p.node.componentId]!;
  return '${resolver.fullDesignation(component)}:${p.label}';
}

class _Sets<T extends Object> {
  final _parent = <T, T>{};
  T root(T item) {
    var current = item;
    while (_parent.containsKey(current)) {
      final next = _parent[current]!;
      _parent[current] = _parent[next] ?? next;
      current = next;
    }
    return current;
  }

  void join(T a, T b) {
    final left = root(a), right = root(b);
    if (left != right) _parent[right] = left;
  }
}

class _Circuit {
  final nets = _Sets<ElectricalNode>();
  final pins = <ElectricalNode, ResolvedPort>{};
  final owners = <String, String>{};
  final conductors = <LineConductor>[];
  final issues = <LineViewIssue>[];
  final issuesBySheet = <String, List<LineViewIssue>>{};

  int _comparePorts(ResolvedPort x, ResolvedPort y) {
    final left = x.ref, right = y.ref;
    final sheet = owners[left.deviceId]!.compareTo(owners[right.deviceId]!);
    if (sheet != 0) return sheet;
    final device = left.deviceId.compareTo(right.deviceId);
    return device != 0 ? device : left.portId.compareTo(right.portId);
  }

  Iterable<void> build(
    ProjectResolver resolver,
    Iterable<Sheet> sheets,
    Set<_FunctionKey> selected,
  ) sync* {
    final drawing = _Sets<Object>();
    final endpoints = <WireEndpoint, Object>{};
    final points = <Object, List<ResolvedPort>>{};
    for (final sheet in sheets) {
      for (final d in sheet.devices) {
        if (d.mode != OccurrenceMode.wiring) continue;
        owners[d.id] = sheet.id;
        final compare = selected.contains(_key(d));
        for (final p in resolver.ports(d)) {
          final point =
              sheet.type == SheetType.singleLine
                  ? TerminalRef(
                    deviceId: d.id,
                    portId: d.pinLabelId(p.ref.portId),
                  )
                  : p.ref;
          endpoints[p.ref] = point;
          (points[point] ??= []).add(p);
          if (compare) pins[p.node] = p;
        }
        yield null;
      }
      for (final c in sheet.corners) {
        yield null;
        for (final port in c.arms) {
          endpoints[CornerRef(
            cornerId: c.id,
            portId: port,
          )] = ElectricalNode.corner(c.id);
        }
      }
      for (final m in sheet.continuations) {
        yield null;
        endpoints[ContinuationRef(markerId: m.id)] = ElectricalNode.link(
          m.linkId,
        );
      }
      yield* AutoConnect.prepare(sheet);
      for (final w in resolver.wires(sheet)) {
        drawing.join(endpoints[w.from]!, endpoints[w.to]!);
        yield null;
      }
      yield null;
    }
    final groups = <Object, List<List<ResolvedPort>>>{};
    for (final entry in points.entries) {
      (groups[drawing.root(entry.key)] ??= []).add(entry.value);
      yield null;
    }
    final mismatches = SplayTreeMap<ResolvedPort, (LineViewIssue, Set<String>)>(
      _comparePorts,
    );
    for (final group in groups.values) {
      yield null;
      final a = group.first;
      if (group.any((b) => b.length != a.length)) {
        // Sorting the ports themselves would change the phase order.
        final ends = [
          for (final ports in group)
            (
              port: ports.reduce((x, y) => _comparePorts(x, y) <= 0 ? x : y),
              count: ports.length,
            ),
        ]..sort((x, y) => _comparePorts(x.port, y.port));
        final first = ends.first;
        final other = ends.firstWhere((b) => b.count != first.count);
        final issue = LineViewIssue._(
          'pole_count',
          Msg.linePoleCount(
            _name(resolver, first.port),
            first.count,
            _name(resolver, other.port),
            other.count,
          ),
          owners[first.port.ref.deviceId]!,
          first.port.ref.deviceId,
        );
        mismatches[first.port] = (
          issue,
          {for (final p in group) owners[p.first.ref.deviceId]!},
        );
        continue;
      }
      for (final b in group.skip(1)) {
        yield null;
        for (final (i, start) in a.indexed) {
          if (start.node == b[i].node) continue;
          nets.join(start.node, b[i].node);
          conductors.add((from: start, to: b[i]));
        }
      }
    }
    for (final (issue, sheetIds) in mismatches.values) {
      issues.add(issue);
      for (final id in sheetIds) {
        (issuesBySheet[id] ??= []).add(issue);
      }
      yield null;
    }
  }
}

// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'catalog.dart';
import 'commands.dart';
import 'engine.dart';
import 'graphics.dart';
import 'model.dart';
import 'resolver.dart';
import 'sheet_routing.dart';

part 'single_line_projection.dart';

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
  LineViewIssue._(this.code, this.text, this.sheetId, this.deviceId);
  final String code;
  final CoreText text;
  final String sheetId, deviceId;
  Map<String, Object> toJson() => {
    'code': code,
    'message': text.render(),
    'sheetId': sheetId,
    'deviceId': deviceId,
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
  SingleLineIndex(this.project) : _resolver = ProjectResolver(project) {
    final pages = project.pages.where(project.analyses).toList();
    final selected = {
      for (final page in pages)
        for (final d in page.devices)
          if (_candidate(_resolver, page, d)) _key(d),
    };
    final occurrences = <_FunctionKey, Map<SheetType, DeviceOccurrence>>{};
    final represented = <SheetType, Set<ElectricalNode>>{};
    final issues = <LineViewIssue>[];
    for (final sheet in pages) {
      for (final d in sheet.devices) {
        if (!selected.contains(_key(d))) continue;
        final byType = occurrences.putIfAbsent(_key(d), () => {});
        final previous = byType[sheet.type];
        if (previous == null ||
            previous.device.mode == OccurrenceMode.reference &&
                d.mode == OccurrenceMode.wiring) {
          byType[sheet.type] = (device: d, sheet: sheet);
        }
        if (d.mode == OccurrenceMode.wiring) {
          (represented[sheet.type] ??= {}).addAll(
            _resolver.ports(d).map((p) => p.node),
          );
        }
      }
    }

    final entries = <LineView>[];
    for (final e in occurrences.entries) {
      final s = e.value[SheetType.singleLine], m = e.value[SheetType.multiLine];
      final name = _resolver.fullDesignation(_resolver.components[e.key.$1]!);
      final status =
          s == null
              ? LineViewStatus.multiOnly
              : m == null
              ? LineViewStatus.planned
              : _matches(s.device, m.device)
              ? LineViewStatus.paired
              : LineViewStatus.mismatch;
      entries.add(LineView._(name, status, s, m));
    }
    rows = List.unmodifiable(entries);
    final single = _Circuit(
      _resolver,
      pages.where((s) => s.type == SheetType.singleLine),
    );
    final multi = _Circuit(
      _resolver,
      pages.where((s) => s.type == SheetType.multiLine),
    );
    conductors = List.unmodifiable(single.conductors);
    issues.addAll(single.issues);
    final common = (represented[SheetType.multiLine] ?? <ElectricalNode>{})
        .intersection(represented[SheetType.singleLine] ?? {});
    // A reference drawing carries no electrical evidence in either direction.
    void compare(_Circuit source, _Circuit target, bool missingMulti) {
      final seen = <ElectricalNode, ResolvedPort>{};
      for (final entry in source.pins.entries) {
        if (!common.contains(entry.key)) continue;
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

    compare(single, multi, true);
    compare(multi, single, false);
    differences = List.unmodifiable(issues);
  }

  final EcadProject project;
  final ProjectResolver _resolver;
  late final List<LineView> rows;
  late final List<LineViewIssue> differences;
  late final List<LineConductor> conductors;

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

  SingleLinePreview preview(String sheetId) =>
      _projectSheet(this, _resolver.requireSheet(sheetId));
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

  _Circuit(ProjectResolver resolver, Iterable<Sheet> sheets) {
    final drawing = _Sets<Object>();
    final endpoints = <WireEndpoint, Object>{};
    final points = <Object, List<ResolvedPort>>{};
    for (final sheet in sheets) {
      for (final d in sheet.devices) {
        if (d.mode != OccurrenceMode.wiring) continue;
        owners[d.id] = sheet.id;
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
          pins[p.node] = p;
        }
      }
      for (final c in sheet.corners) {
        for (final port in c.arms) {
          endpoints[CornerRef(
            cornerId: c.id,
            portId: port,
          )] = ElectricalNode.corner(c.id);
        }
      }
      for (final m in sheet.continuations) {
        endpoints[ContinuationRef(markerId: m.id)] = ElectricalNode.link(
          m.linkId,
        );
      }
      for (final w in resolver.wires(sheet)) {
        drawing.join(endpoints[w.from]!, endpoints[w.to]!);
      }
    }
    final groups = <Object, List<List<ResolvedPort>>>{};
    for (final entry in points.entries) {
      (groups[drawing.root(entry.key)] ??= []).add(entry.value);
    }
    for (final group in groups.values) {
      final a = group.first;
      final mismatch = group.where((b) => b.length != a.length).firstOrNull;
      if (mismatch != null) {
        issues.add(
          LineViewIssue._(
            'pole_count',
            Msg.linePoleCount(
              _name(resolver, a.first),
              a.length,
              _name(resolver, mismatch.first),
              mismatch.length,
            ),
            owners[a.first.ref.deviceId]!,
            a.first.ref.deviceId,
          ),
        );
        continue;
      }
      for (final b in group.skip(1)) {
        for (final (i, start) in a.indexed) {
          if (start.node == b[i].node) continue;
          nets.join(start.node, b[i].node);
          conductors.add((from: start, to: b[i]));
        }
      }
    }
  }
}

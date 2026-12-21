// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'bom.dart';
import 'model.dart';
import 'physical_connections.dart';
import 'potentials.dart';
import 'resolver.dart';
import 'validation.dart';
import 'wire_numbering.dart';
import 'wire_properties.dart';

typedef WiringAddress =
    ({
      WireEndpoint ref,
      ElectricalNode node,
      String? designation,
      String? label,
      ContinuationLink? link,
    });

typedef WireSection = ({PhysicalStep step, WireProperties properties});

final class WiringConnection {
  WiringConnection._(
    this.target,
    this.netId,
    this.potential,
    this.from,
    this.to,
    WirePropertyIndex properties,
  ) : sections = List.unmodifiable([
        for (final step in target.path.steps)
          (step: step, properties: properties.ofWire(step.wire.id)),
      ]);

  final WireNumberTarget target;
  final String netId;
  final NetPotential? potential;
  final WiringAddress? from, to;
  final List<WireSection> sections;
  String get id => target.firstWireId;
  Sheet get sheet => target.sheet;
  bool get drawn => sections.any((s) => !s.step.wire.isAutomatic);
  bool get automatic => sections.any((s) => s.step.wire.isAutomatic);
  late final List<WiringEnd> ends =
      target.path.closed
          ? const []
          : List.unmodifiable([
            WiringEnd._(this, WireSide.from, from!, to!, sections.first),
            WiringEnd._(this, WireSide.to, to!, from!, sections.last),
          ]);

  // A local override can mask a second value on another section.
  T? _common<T extends Object>(WireValue<T>? Function(WireProperties) read) {
    final first = read(sections.first.properties)?.value;
    if (first == null) return null;
    return sections.every((s) => read(s.properties)?.value == first)
        ? first
        : null;
  }

  late final double? crossSectionMm2 = _common((p) => p.crossSectionMm2);
  late final String? colorCode = _common((p) => p.colorCode);
  late final String? wireClass = _common((p) => p.wireClass);
  late final bool hasPropertyConflict = sections.any(
    (s) =>
        s.properties.crossSectionMm2?.conflict != null ||
        s.properties.colorCode?.conflict != null ||
        s.properties.wireClass?.conflict != null,
  );
}

final class WiringEnd {
  const WiringEnd._(
    this.connection,
    this.side,
    this.point,
    this.opposite,
    this.section,
  );

  final WiringConnection connection;
  final WireSide side;
  final WiringAddress point, opposite;
  final WireSection section;
}

final class WiringNet {
  WiringNet._(List<WiringConnection> rows)
    : connections = List.unmodifiable(rows);

  final List<WiringConnection> connections;
  String get netId => connections.first.netId;
  NetPotential? get potential => connections.first.potential;
  late final List<Sheet> sheets = List.unmodifiable({
    for (final row in connections) row.sheet,
  });
  late final List<WiringAddress> points = List.unmodifiable({
    for (final row in connections)
      for (final end in row.ends) end.point,
  });
}

typedef ContactOccurrence = ({Sheet sheet, Device device, ResolvedPort port});

final class WiringContact {
  WiringContact._(
    this.component,
    this.designation,
    this.netId,
    this.potential,
    List<ContactOccurrence> occurrences,
    Iterable<WiringEnd> ends,
  ) : occurrences = List.unmodifiable(occurrences),
      ends = List.unmodifiable(ends);

  final Component component;
  final String designation;
  final String? netId;
  final NetPotential? potential;
  final List<ContactOccurrence> occurrences;
  final List<WiringEnd> ends;
  ResolvedPort get _port => occurrences.first.port;
  String get terminalId => _port.node.terminalId!;
  String get portId => _port.ref.portId;
  String get label => _port.label;
  String get signal => _port.signal;
}

final class WiringReports {
  factory WiringReports(EcadProject project) =>
      _cache[project] ??= WiringReports._(project);

  WiringReports._(this._project) {
    requireValidProject(_project);
  }

  static final _cache = Expando<WiringReports>();
  final EcadProject _project;
  late final _graph = ConnectivityIndex.build(_project);
  late final _resolver = _graph.resolver;
  late final _potentials = PotentialIndex(_project);
  late final _properties = WirePropertyIndex(_project);
  late final _ports = <TerminalRef, ContactOccurrence>{
    for (final sheet in _project.pages)
      if (_project.analyses(sheet))
        for (final device in sheet.devices)
          if (device.mode == OccurrenceMode.wiring)
            for (final port in _resolver.ports(device))
              port.ref: (sheet: sheet, device: device, port: port),
  };

  String _designation(Device device) => _resolver.fullDesignation(
    _resolver.components[device.componentId]!,
    functionId: device.functionId,
  );

  WiringAddress? _address(WireEndpoint? ref) {
    if (ref == null) return null;
    final node = _graph.portNodes[ref]!;
    final occurrence = _ports[ref];
    return (
      ref: ref,
      node: node,
      designation: occurrence == null ? null : _designation(occurrence.device),
      label: occurrence?.port.label,
      link: _resolver.links[node.linkId],
    );
  }

  WiringConnection _connection(WireNumberTarget target) {
    final path = target.path;
    final netId = _graph.netId(_graph.portNodes[path.steps.first.from])!;
    return WiringConnection._(
      target,
      netId,
      _potentials.forNet(netId),
      _address(path.from),
      _address(path.to),
      _properties,
    );
  }

  late final List<WiringConnection> connections = List.unmodifiable(
    WireNumbering(_project).targets.map(_connection),
  );

  late final List<WiringEnd> ends = List.unmodifiable(
    connections.expand((c) => c.ends),
  );

  late final List<WiringNet> nets = _buildNets();

  List<WiringNet> _buildNets() {
    final grouped = <String, List<WiringConnection>>{};
    for (final row in connections) {
      (grouped[row.netId] ??= []).add(row);
    }
    final rows = grouped.values.map(WiringNet._).toList();
    rows.sort((a, b) {
      final left = a.potential?.name, right = b.potential?.name;
      if (left != null && right == null) return -1;
      if (left == null && right != null) return 1;
      if (left != null && right != null) {
        final name = naturalCompare(left, right);
        if (name != 0) return name;
        final scope = naturalCompare(
          a.potential!.source.scope,
          b.potential!.source.scope,
        );
        if (scope != 0) return scope;
      }
      return a.netId.compareTo(b.netId);
    });
    return List.unmodifiable(rows);
  }

  late final List<WiringContact> contacts = _buildContacts();

  List<WiringContact> _buildContacts() {
    final grouped = <(String, String), List<ContactOccurrence>>{};
    for (final occurrence in _ports.values) {
      final port = occurrence.port;
      final key = (port.node.terminalId!, port.ref.portId);
      (grouped[key] ??= []).add(occurrence);
    }
    final byRef = <WireEndpoint, List<WiringEnd>>{};
    for (final end in ends) {
      (byRef[end.point.ref] ??= []).add(end);
    }
    final rows = <WiringContact>[];
    for (final group in grouped.values) {
      final first = group.first;
      final node = first.port.node;
      rows.add(
        WiringContact._(
          _resolver.components[first.device.componentId]!,
          _designation(first.device),
          _graph.netId(node),
          _potentials.atTerminal(node.terminalId!),
          group,
          [for (final occurrence in group) ...?byRef[occurrence.port.ref]],
        ),
      );
    }
    rows.sort((a, b) {
      final device = naturalCompare(a.designation, b.designation);
      if (device != 0) return device;
      final label = naturalCompare(a.label, b.label);
      if (label != 0) return label;
      final terminal = a.terminalId.compareTo(b.terminalId);
      return terminal != 0 ? terminal : a.portId.compareTo(b.portId);
    });
    return List.unmodifiable(rows);
  }
}

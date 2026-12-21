// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'bom.dart';
import 'link_index.dart';
import 'model.dart';
import 'physical_connections.dart';
import 'potentials.dart';
import 'resolver.dart';
import 'terminal_strips.dart';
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
      int arms,
    });

extension WiringAddressText on WiringAddress {
  String? get text => designation == null ? link?.label : '$designation:$label';
}

enum MarkingKind { device, strip, terminal, wireEnd, cable }

final class MarkingSource {
  const MarkingSource._(
    this.kind,
    this.sourceId,
    this.text, {
    this.source,
    this.tier,
    this.end,
    this.number,
  });

  final MarkingKind kind;
  final String sourceId;
  (MarkingKind, String, WireSide?) get key => (kind, sourceId, end?.side);
  final String? text;
  final ComponentRow? source;
  final TerminalTier? tier;
  final WiringEnd? end;
  final String? number;
}

typedef WireSection =
    ({Sheet sheet, PhysicalStep step, WireProperties properties});

final class RouteProperty<T extends Object> {
  RouteProperty._(Iterable<WireValue<T>?> sources) {
    final distinct = <T>{};
    var complete = true;
    for (final item in sources) {
      if (item == null) {
        complete = false;
        continue;
      }
      distinct.add(item.source.value);
      if (item.conflict case final other?) distinct.add(other.value);
    }
    values = List.unmodifiable(distinct);
    value = complete ? values.singleOrNull : null;
  }

  late final List<T> values;
  late final T? value;
  bool get conflict => values.length > 1;
}

final class WiringConnection {
  WiringConnection._(
    this.target,
    this.netId,
    this.potential,
    this.from,
    this.to,
    WirePropertyIndex properties,
  ) : sections = List.unmodifiable([
        for (final part in target.parts)
          for (final step in part.path.steps)
            (
              sheet: part.sheet,
              step: step,
              properties: properties.ofWire(step.wire.id),
            ),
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

  late final sectionSizes = RouteProperty._(
    sections.map((s) => s.properties.crossSectionMm2),
  );
  late final colours = RouteProperty._(
    sections.map((s) => s.properties.colorCode),
  );
  late final classes = RouteProperty._(
    sections.map((s) => s.properties.wireClass),
  );
  double? get crossSectionMm2 => sectionSizes.value;
  String? get colorCode => colours.value;
  String? get wireClass => classes.value;
  bool get hasPropertyConflict =>
      sectionSizes.conflict || colours.conflict || classes.conflict;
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
  WiringNet._(List<WiringConnection> rows, Iterable<WiringContact> contacts)
    : connections = List.unmodifiable(rows),
      linkedContacts = List.unmodifiable(contacts);

  final List<WiringContact> linkedContacts;

  final List<WiringConnection> connections;
  String get netId => connections.first.netId;
  NetPotential? get potential => connections.first.potential;
  late final List<Sheet> sheets = List.unmodifiable({
    for (final row in connections) ...row.target.sheets,
    for (final contact in linkedContacts)
      for (final o in contact.occurrences) o.sheet,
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
    this.terminal,
    this.portId,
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
  final ComponentTerminal terminal;
  final String portId;
  String get terminalId => terminal.id;
  String get label =>
      component.terminal?.connectionPoints[portId] ?? terminal.designation;
  String get signal => terminal.signal;
  String get address => '$designation:$label';
}

typedef WiringBridge =
    ({
      int chain,
      int position,
      BridgeKind kind,
      BridgeEnd opposite,
      String designation,
    });

typedef TerminalWiring =
    ({
      TerminalStrip strip,
      int position,
      TerminalBody body,
      TerminalTier tier,
      String designation,
      List<WiringContact> contacts,
      List<WiringBridge> bridges,
      NetPotential? potential,
      bool protective,
      bool incompatible,
    });

typedef PinWiring =
    ({
      Connector connector,
      int position,
      ConnectorPin pin,
      Connector? counterpart,
      ConnectorPin? mate,
      List<WiringContact> contacts,
      NetPotential? potential,
      bool protective,
      bool incompatible,
    });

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
  late final _links = LinkIndex(_project);
  late final _checks = ContactChecks(_project);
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

  late final _arms = () {
    final arms = <String, Set<String>>{};
    for (final wire in _graph.wires) {
      for (final ref in [wire.from, wire.to]) {
        if (ref is CornerRef) (arms[ref.cornerId] ??= {}).add(ref.portId);
      }
    }
    return arms;
  }();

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
      arms: ref is CornerRef ? _arms[ref.cornerId]!.length : 0,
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

  late final _bom = buildBom(_project);

  Iterable<MarkingSource> markings({WireNumberPlan? numbering}) sync* {
    final numbers = {
      if (numbering != null)
        for (final row in numbering.rowsFor(_project))
          row.target.firstWireId: row.number,
    };
    for (final row in _bom.components) {
      final c = row.component;
      if (c.kind != ComponentKind.physical ||
          c.terminal != null ||
          c.usage != ComponentUsage.installed ||
          c.auxiliaryOnly)
        continue;
      yield MarkingSource._(
        MarkingKind.device,
        c.id,
        _resolver.fullDesignation(c),
        source: row,
      );
    }
    for (final layout in strips) {
      final strip = layout.strip;
      yield MarkingSource._(MarkingKind.strip, strip.id, strip.reference.full);
      for (final body in layout.bodies) {
        for (final tier in body.levels) {
          yield MarkingSource._(
            MarkingKind.terminal,
            tier.node.id,
            tier.key,
            source: _bom.componentsById[body.id],
            tier: tier,
          );
        }
      }
    }
    for (final end in ends) {
      final id = end.connection.id;
      yield MarkingSource._(
        MarkingKind.wireEnd,
        id,
        end.opposite.text,
        source: _bom.componentsById[end.point.node.componentId],
        end: end,
        number: numbers[id],
      );
    }
    for (final row in _bom.installation.cables) {
      final c = row.source.component;
      yield MarkingSource._(
        MarkingKind.cable,
        c.id,
        _resolver.fullDesignation(c),
        source: row.source,
      );
    }
  }

  late final List<WiringNet> nets = _buildNets();

  List<WiringNet> _buildNets() {
    final graph = _links.contacts;
    final wires = <String, String>{};
    for (final id in graph.terminals) {
      final end = _links.end(id);
      wires[id] =
          _graph.netId(ElectricalNode.terminal(end.componentId, id)) ?? id;
    }
    final roots = graph.groups(wires, graph.terminals);
    final grouped = <String, List<WiringConnection>>{};
    for (final row in connections) {
      (grouped[roots[row.netId] ?? row.netId] ??= []).add(row);
    }
    final extra = <String, List<WiringContact>>{};
    for (final id in graph.terminals) {
      final net = wires[id]!;
      final root = roots[net] ?? net;
      if (!grouped.containsKey(root)) continue;
      for (final contact in _contacts(id)) {
        if (contact.netId == null) (extra[root] ??= []).add(contact);
      }
    }
    final rows = [
      for (final group in grouped.entries)
        WiringNet._(group.value, extra[group.key] ?? const []),
    ];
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
    final grouped = <String, Map<String, List<ContactOccurrence>>>{};
    for (final occurrence in _ports.values) {
      final port = occurrence.port;
      final component = _resolver.components[occurrence.device.componentId]!;
      // Only a feed-through terminal assigns distinct contacts to its sides.
      final key = component.terminal == null ? '' : port.ref.portId;
      final sides = grouped[port.node.terminalId!] ??= {};
      (sides[key] ??= []).add(occurrence);
    }
    final byRef = <WireEndpoint, List<WiringEnd>>{};
    for (final end in ends) {
      (byRef[end.point.ref] ??= []).add(end);
    }
    final rows = <WiringContact>[];
    for (final component in _project.components) {
      final model = component.electrical;
      if (model == null ||
          component.usage != ComponentUsage.installed ||
          component.kind != ComponentKind.physical ||
          component.auxiliaryOnly)
        continue;
      final functions = {
        if (component.terminal != null)
          for (final f in model.functions) f.terminalIds.single: f.id,
      };
      for (final terminal in model.terminals) {
        final node = ElectricalNode.terminal(component.id, terminal.id);
        final designation = _resolver.fullDesignation(
          component,
          functionId: functions[terminal.id],
        );
        final sides = grouped[terminal.id] ?? const {'': <ContactOccurrence>[]};
        for (final entry in sides.entries) {
          rows.add(
            WiringContact._(
              component,
              designation,
              terminal,
              entry.key,
              _graph.netId(node),
              _potentials.atTerminal(terminal.id),
              entry.value,
              [
                for (final occurrence in entry.value)
                  ...?byRef[occurrence.port.ref],
              ],
            ),
          );
        }
      }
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

  late final _contactsByTerminal = _indexContacts();

  Map<String, List<WiringContact>> _indexContacts() {
    final result = <String, List<WiringContact>>{};
    for (final contact in contacts) {
      (result[contact.terminalId] ??= []).add(contact);
    }
    return result;
  }

  List<WiringContact> _contacts(String id) =>
      List.unmodifiable(_contactsByTerminal[id] ?? const <WiringContact>[]);

  late final List<TerminalStripLayout> strips =
      TerminalStripIndex(_project).layouts;
  late final List<TerminalWiring> terminals = List.unmodifiable(_terminals());

  Iterable<TerminalWiring> _terminals() sync* {
    final bridges = <String, List<WiringBridge>>{};
    for (final chain in _links.chains) {
      for (final (i, bridge) in chain.bridges.indexed) {
        void add(BridgeEnd end, BridgeEnd other) {
          (bridges[end.terminalId] ??= []).add((
            chain: chain.number,
            position: i + 1,
            kind: bridge.kind,
            opposite: other,
            designation: _links.address(other),
          ));
        }

        add(bridge.a, bridge.b);
        add(bridge.b, bridge.a);
      }
    }
    for (final layout in strips) {
      for (final (i, body) in layout.bodies.indexed) {
        for (final tier in body.levels) {
          final id = tier.node.id;
          final potential = _potentials.atTerminal(id);
          yield (
            strip: layout.strip,
            position: i + 1,
            body: body,
            tier: tier,
            designation: _resolver.fullDesignation(
              body.component,
              functionId: tier.function.id,
            ),
            contacts: _contacts(id),
            bridges: List<WiringBridge>.unmodifiable(bridges[id] ?? const []),
            potential: potential,
            protective: ContactChecks.declaredProtective(
              tier.function.symbolKind,
              tier.node,
            ),
            incompatible: _checks.incompatible(id),
          );
        }
      }
    }
  }

  late final List<PinWiring> pins = List.unmodifiable(_pins());

  Iterable<PinWiring> _pins() sync* {
    final connectors =
        _links.connectors.values.toList()..sort((a, b) {
          final name = naturalCompare(
            _resolver.fullDesignation(a.component),
            _resolver.fullDesignation(b.component),
          );
          return name != 0 ? name : a.id.compareTo(b.id);
        });
    for (final connector in connectors) {
      final peer = _links.counterpart(connector.id);
      for (final (i, pin) in connector.pins.indexed) {
        final terminal = pin.terminal;
        final potential = _potentials.atTerminal(terminal.id);
        yield (
          connector: connector,
          position: i + 1,
          pin: pin,
          counterpart: peer,
          mate: peer?.pin(terminal.designation),
          contacts: _contacts(terminal.id),
          potential: potential,
          protective: ContactChecks.declaredProtective(
            pin.function.symbolKind,
            terminal,
          ),
          incompatible: _checks.incompatible(terminal.id),
        );
      }
    }
  }
}

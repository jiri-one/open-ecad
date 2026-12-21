// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'bom.dart';
import 'catalog.dart';
import 'link_index.dart';
import 'model.dart';
import 'physical_connections.dart';
import 'potentials.dart';
import 'resolver.dart';
import 'terminal_strips.dart';
import 'validation.dart';
import 'wire_numbering.dart';
import 'wire_properties.dart';

typedef WiringPointId = ({String terminalId, String? sideId});

typedef WiringAddress =
    ({
      WireEndpoint ref,
      ElectricalNode node,
      String? designation,
      String? label,
      WiringPointId? pointId,
      String? address,
      ContinuationLink? link,
      int leads,
    });

extension WiringAddressText on WiringAddress {
  String? get text => address ?? link?.label;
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
  (MarkingKind, String, String?) get key => (kind, sourceId, end?.key);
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
    final evidence = <T>{};
    final effective = <T>{};
    var known = true;
    for (final item in sources) {
      final v = item?.value;
      if (v == null) {
        known = false;
      } else {
        effective.add(v);
      }
      if (item == null) continue;
      evidence.add(item.source.value);
      if (item.conflict case final other?) evidence.add(other.value);
    }
    complete = known;
    values = List.unmodifiable(evidence);
    value = complete ? effective.singleOrNull : null;
  }

  late final bool complete;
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
  late final String id = sections
      .map((s) => s.step.wire.id)
      .reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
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

  String get key {
    final ref = point.ref.orderKey;
    return Uri.encodeComponent(
      point.ref == opposite.ref ? '$ref\u0000${section.step.wire.id}' : ref,
    );
  }
}

final class WiringNet {
  WiringNet._(List<WiringConnection> rows, Iterable<WiringContact> contacts)
    : connections = List.unmodifiable(rows),
      linkedContacts = List.unmodifiable(contacts);

  final List<WiringContact> linkedContacts;

  final List<WiringConnection> connections;
  late final String netId = connections
      .map((c) => c.netId)
      .reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
  NetPotential? get potential => connections.first.potential;
  late final List<Sheet> sheets = List.unmodifiable({
    for (final row in connections) ...row.target.sheets,
    for (final contact in linkedContacts)
      for (final o in contact.placements) o.sheet,
  });
  late final List<WiringAddress> points = List.unmodifiable({
    for (final row in connections)
      for (final end in row.ends) end.point,
  });
}

typedef ContactOccurrence = ({Sheet sheet, Device device, ResolvedPort port});

final class _ContactSide {
  _ContactSide(this.id, this.label, {this.unassigned = false});
  final String id, label;
  final bool unassigned;
  late final String address;
  final occurrences = <ContactOccurrence>[];
}

final class _PhysicalContacts {
  final byTerminal = <String, Map<String, _ContactSide>>{};
  final pinOnly = <String, _ContactSide>{};
  final byRef = <TerminalRef, _ContactSide>{};
  final designations = <String, String>{};
  final pinAddresses = <String, String>{};

  void declare(Component c, ComponentTerminal terminal, DeviceKind? kind) {
    final sides = byTerminal[terminal.id] ??= {};
    if (kind == null || kind == DeviceKind.terminal) return;
    final symbol = definitionFor(kind);
    if (!symbol.isFeedthrough) return;
    for (final (i, port) in symbol.ports.indexed) {
      final label =
          c.terminal?.connectionPoints[port.id] ??
          (kind == DeviceKind.plugPair
              ? '${terminal.designation}.${i + 1}'
              : port.label);
      sides.putIfAbsent(port.id, () => _ContactSide(port.id, label));
    }
  }

  void collect(Component component, ContactOccurrence occurrence) {
    final port = occurrence.port;
    final terminal = component.electrical!.terminalById(port.node.terminalId!)!;
    declare(component, terminal, occurrence.device.kind);
    if (occurrence.device.symbol is TerminalSymbolSpec) {
      final id = port.ref.portId;
      byTerminal[terminal.id]!.putIfAbsent(
        id,
        () => _ContactSide(id, port.label),
      );
    }
  }

  void attach(Component component, ContactOccurrence occurrence) {
    final port = occurrence.port;
    final terminal = component.electrical!.terminalById(port.node.terminalId!)!;
    final sides = byTerminal[terminal.id]!;
    final _ContactSide side;
    if (occurrence.device.symbol is PortBlockSpec &&
        (component.terminal != null || sides.keys.any((id) => id.isNotEmpty))) {
      // A drawing port does not identify a physical side, even when their IDs match.
      side =
          pinOnly[terminal.id] ??= _ContactSide(
            '',
            component.terminal == null ? terminal.designation : '',
            unassigned: true,
          );
    } else {
      side =
          sides[port.ref.portId] ??
          (sides[''] ??= _ContactSide('', terminal.designation));
    }
    side.occurrences.add(occurrence);
    byRef[port.ref] = side;
  }

  Iterable<void> assignAddresses(ProjectResolver resolver) sync* {
    final project = resolver.project;
    final used = <String>{};
    String unique(String address) {
      if (used.add(address)) return address;
      for (var n = 2; ; n++) {
        final next = '$address [$n]';
        if (used.add(next)) return next;
      }
    }

    for (final component in project.components) {
      final model = component.electrical;
      if (model == null) continue;
      final functions = {
        if (component.terminal != null)
          for (final f in model.functions) f.terminalIds.single: f.id,
      };
      for (final terminal in model.terminals) {
        final id = terminal.id;
        final base =
            designations[id] = resolver.fullDesignation(
              component,
              functionId: functions[id],
            );
        final sides = byTerminal[id] ??= {};
        if (sides.isEmpty)
          sides[''] = _ContactSide(
            '',
            component.terminal == null ? terminal.designation : '',
          );
        final ordered =
            sides.length == 1
                ? sides.values
                : (sides.values.toList()..sort((a, b) => a.id.compareTo(b.id)));
        for (final side in ordered) {
          side.address = unique(
            side.label.isEmpty ? base : '$base:${side.label}',
          );
        }
        yield null;
      }
    }
    final language = project.documentLanguage;
    final unknown = Msg.reportUnassignedSide.render(language);
    for (final id in designations.keys) {
      final side = pinOnly[id];
      if (side == null) continue;
      final device = designations[id]!;
      final base = side.label.isEmpty ? device : '$device:${side.label}';
      side.address = unique('$base [$unknown]');
      yield null;
    }
    for (final component in project.components) {
      final connector = Connector.of(component);
      if (connector == null) {
        yield null;
        continue;
      }
      for (final pin in connector.pins) {
        final t = pin.terminal;
        final label = '${designations[t.id]}:${t.designation}';
        pinAddresses[t.id] =
            used.contains(label) && !byTerminal[t.id]!.containsKey('')
                ? unique('$label [${Msg.reportPin.render(language)}]')
                : label;
        yield null;
      }
    }
  }
}

enum WiringContactState { connected, free, undetermined }

final class WiringContact {
  WiringContact._(
    this.component,
    this.designation,
    this.terminal,
    this.portId,
    this.label,
    this.address,
    this.netId,
    this.potential,
    List<ContactOccurrence> occurrences,
    Iterable<WiringEnd> ends,
    this.pinOccurrences,
    this.pinEnds,
  ) : occurrences = List.unmodifiable(occurrences),
      ends = List.unmodifiable(ends);

  final Component component;
  final String designation;
  final String? netId;
  final NetPotential? potential;
  final List<ContactOccurrence> occurrences;
  final List<WiringEnd> ends;
  final List<ContactOccurrence> pinOccurrences;
  final List<WiringEnd> pinEnds;
  Iterable<ContactOccurrence> get placements =>
      occurrences.followedBy(pinOccurrences);
  bool get placed => occurrences.isNotEmpty || pinOccurrences.isNotEmpty;
  WiringContactState get state =>
      ends.isNotEmpty
          ? WiringContactState.connected
          : pinEnds.isNotEmpty
          ? WiringContactState.undetermined
          : WiringContactState.free;
  final ComponentTerminal terminal;
  final String portId;
  String get terminalId => terminal.id;
  final String label;
  String get signal => terminal.signal;
  final String address;
  WiringPointId get pointId => (terminalId: terminal.id, sideId: portId);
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
  late final _numbering = WireNumbering(_project);
  late final _properties = WirePropertyIndex.forPaths(
    _project,
    (id) => _numbering.targetFor(id)?.firstWireId,
  );
  late final _links = LinkIndex(_project);
  late final _checks = ContactChecks(_project);
  _PhysicalContacts? _physical;
  final _leads = <String, int>{};

  Iterable<void> _prepareContacts() sync* {
    if (_physical != null) return;
    final physical = _PhysicalContacts();
    for (final component in _project.components) {
      final model = component.electrical;
      if (model == null) continue;
      for (final f in model.functions) {
        if (f.terminalIds.length != 1) continue;
        physical.declare(
          component,
          model.terminalById(f.terminalIds.single)!,
          f.symbolKind,
        );
      }
      yield null;
    }
    final occurrences = <ContactOccurrence>[];
    final leads = <String, int>{};
    for (final sheet in _project.pages) {
      if (!_project.analyses(sheet)) continue;
      for (final device in sheet.devices) {
        if (device.mode != OccurrenceMode.wiring) continue;
        final component = _resolver.components[device.componentId]!;
        for (final port in _resolver.ports(device)) {
          final occurrence = (sheet: sheet, device: device, port: port);
          physical.collect(component, occurrence);
          occurrences.add(occurrence);
        }
      }
      for (final wire in _resolver.wires(sheet)) {
        for (final end in [wire.from, wire.to]) {
          if (end is CornerRef)
            leads[end.cornerId] = (leads[end.cornerId] ?? 0) + 1;
        }
      }
      yield null;
    }
    for (final occurrence in occurrences) {
      physical.attach(
        _resolver.components[occurrence.device.componentId]!,
        occurrence,
      );
      yield null;
    }
    yield* physical.assignAddresses(_resolver);
    _physical = physical;
    _leads.addAll(leads);
  }

  String pinAddress(ComponentTerminal terminal) {
    for (final _ in _prepareContacts()) {}
    return _physical!.pinAddresses[terminal.id]!;
  }

  WiringAddress? _address(WireEndpoint? ref) {
    if (ref == null) return null;
    final node = _graph.portNodes[ref]!;
    final point = _physical!.byRef[ref];
    return (
      ref: ref,
      node: node,
      designation: _physical!.designations[node.terminalId],
      label: point?.label,
      pointId:
          point == null
              ? null
              : (
                terminalId: node.terminalId!,
                sideId: point.unassigned ? null : point.id,
              ),
      address: point?.address,
      link: _resolver.links[node.linkId],
      leads: ref is CornerRef ? _leads[ref.cornerId]! : 0,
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

  List<WiringConnection>? _connections;

  List<WiringConnection> get connections {
    if (_connections == null) {
      for (final _ in prepareConnections()) {}
    }
    return _connections!;
  }

  Iterable<void> prepareConnections() sync* {
    if (_connections != null) return;
    yield* _numbering.prepare();
    yield* ConnectivityIndex.prepare(_project);
    yield* _prepareContacts();
    yield* _properties.prepare();
    yield* _potentials.prepareConflicts();
    final rows = <WiringConnection>[];
    for (final t in _numbering.targets) {
      rows.add(_connection(t));
      yield null;
    }
    _connections ??= List.unmodifiable(rows);
  }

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
        number: numbers[end.connection.target.firstWireId],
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

  List<WiringNet>? _nets;
  List<WiringNet> get nets {
    if (_nets == null) {
      for (final _ in prepareNets()) {}
    }
    return _nets!;
  }

  Iterable<void> prepareNets() sync* {
    if (_nets != null) return;
    yield* prepareConnections();
    final graph = _links.contacts;
    final wires = <String, String>{};
    final unconnected = <String>[];
    for (final id in graph.terminals) {
      final end = _links.end(id);
      final net = _graph.netId(ElectricalNode.terminal(end.componentId, id));
      if (net == null) unconnected.add(id);
      wires[id] = net ?? id;
      yield null;
    }
    final roots = graph.groups(wires, graph.terminals);
    final grouped = <String, List<WiringConnection>>{};
    for (final row in connections) {
      (grouped[roots[row.netId] ?? row.netId] ??= []).add(row);
      yield null;
    }
    final extra = <String, List<WiringContact>>{};
    for (final id in unconnected) {
      final root = roots[id] ?? id;
      if (!grouped.containsKey(root)) continue;
      final c = _resolver.components[_links.end(id).componentId]!;
      if (!_installed(c)) continue;
      (extra[root] ??= []).addAll(
        _contactsFor(c, c.electrical!.terminalById(id)!, const {}),
      );
      yield null;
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
    _nets ??= List.unmodifiable(rows);
  }

  late final List<WiringContact> contacts = _buildContacts();

  bool _installed(Component c) =>
      c.usage == ComponentUsage.installed &&
      c.kind == ComponentKind.physical &&
      !c.auxiliaryOnly;

  Iterable<WiringContact> _contactsFor(
    Component component,
    ComponentTerminal terminal,
    Map<WireEndpoint, List<WiringEnd>> byRef,
  ) sync* {
    final node = ElectricalNode.terminal(component.id, terminal.id);
    final physical = _physical!;
    final pin = physical.pinOnly[terminal.id];
    final pinOccurrences =
        pin == null
            ? const <ContactOccurrence>[]
            : List<ContactOccurrence>.unmodifiable(pin.occurrences);
    final pinEnds =
        pin == null
            ? const <WiringEnd>[]
            : List<WiringEnd>.unmodifiable([
              for (final occurrence in pinOccurrences)
                ...?byRef[occurrence.port.ref],
            ]);
    for (final side in physical.byTerminal[terminal.id]!.values) {
      yield WiringContact._(
        component,
        physical.designations[terminal.id]!,
        terminal,
        side.id,
        side.label,
        side.address,
        _graph.netId(node),
        _potentials.atTerminal(terminal.id),
        side.occurrences,
        [
          for (final occurrence in side.occurrences)
            ...?byRef[occurrence.port.ref],
        ],
        pinOccurrences,
        pinEnds,
      );
    }
  }

  List<WiringContact> _buildContacts() {
    final byRef = <WireEndpoint, List<WiringEnd>>{};
    for (final end in ends) {
      (byRef[end.point.ref] ??= []).add(end);
    }
    final rows = <WiringContact>[];
    for (final component in _project.components) {
      final model = component.electrical;
      if (model == null || !_installed(component)) continue;
      for (final terminal in model.terminals) {
        rows.addAll(_contactsFor(component, terminal, byRef));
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

// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'batched_sort.dart';
import 'bom.dart';
import 'link_index.dart';
import 'line_wiring.dart';
import 'model.dart';
import 'physical_connections.dart';
import 'potentials.dart';
import 'resolver.dart';
import 'sheet_routing.dart';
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
      WiringPointId? pointId,
      String address,
      ContinuationLink? link,
      int leads,
    });

extension WiringAddressText on WiringAddress {
  String get text => address;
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
    this._drawing,
    this.order,
    this.netId,
    this.potential,
    this.from,
    this.to,
    this.binding,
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
  final WireNumberTarget _drawing;
  bool get expanded => !identical(target, _drawing);
  late final double? diagramLengthMm = _length();

  double? _length() {
    var total = 0.0;
    for (final part in _drawing.parts) {
      final routing = SheetRouting(part.sheet);
      final scale = SheetTransform(part.sheet).mmPerUnit;
      for (final step in part.path.steps) {
        final route = routing.route(step.wire);
        if (route.problem != null ||
            route.selfOverlap != null ||
            route.points.isEmpty)
          return null;
        for (var i = 1; i < route.points.length; i++) {
          total += route.points[i].distanceTo(route.points[i - 1]) * scale;
        }
      }
    }
    return total;
  }

  final int order;
  final WireNumberBinding? binding;
  final String netId;
  final NetPotential? potential;
  final WiringAddress? from, to;
  final List<WireSection> sections;
  static String poleId(String wireId, String from, String to) =>
      Uri.encodeComponent('$wireId\u0000$from\u0000$to');

  late final String id =
      expanded
          ? poleId(_drawing.firstWireId, from!.node.id, to!.node.id)
          : sections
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
    Iterable<ContactOccurrence> occurrences,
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
    for (final _ in validateProjectStructure(_project, forPrinting: true)) {}
  }

  static final _cache = Expando<WiringReports>();
  final EcadProject _project;
  late final _graph = ConnectivityIndex.build(_project);
  late final _lines = LineWiring(_project);
  bool get hasGroupedWires => _lines.hasGroups;
  bool get incompleteWiring => _lines.incomplete;

  Iterable<void> prepareDiagramLengths({Set<String>? skip}) sync* {
    final prepared = <Sheet>{};
    for (final row in connections) {
      if (skip?.contains(row.id) == true) continue;
      for (final sheet in row.target.sheets) {
        if (prepared.add(sheet)) yield* SheetRouting(sheet).prepareRoutes();
      }
      yield null;
    }
  }

  double? get totalDiagramLengthMm {
    if (_lines.incomplete) return null;
    var total = 0.0;
    for (final row in connections) {
      final length = row.diagramLengthMm;
      if (length == null) return null;
      total += length;
    }
    return total;
  }

  late final _resolver = ProjectResolver(_project);
  late final _potentials = PotentialIndex(_project);
  late final _numbering = _lines.numbering;
  late final _properties = WirePropertyIndex.forPaths(
    _project,
    (id) => _numbering.targetFor(id)?.firstWireId,
  );
  late final _links = LinkIndex(_project);
  late final _checks = ContactChecks(_project);
  late final _physical = _resolver.addresses;

  String pinAddress(ComponentTerminal terminal) =>
      _physical.terminal(terminal.id);

  WiringAddress? _address(WireEndpoint? ref) {
    if (ref == null) return null;
    final node = _graph.portNodes[ref]!;
    final point = _physical.point(ref);
    return (
      ref: ref,
      node: node,
      designation:
          node.terminalId == null ? null : _physical.device(node.terminalId!),
      label: point?.label,
      pointId: point?.identity,
      address: _physical.endpoint(ref)!,
      link: _resolver.links[node.linkId],
      leads: ref is CornerRef ? _physical.leads(ref.cornerId) : 0,
    );
  }

  WiringConnection _connection(
    WireNumberTarget source,
    PhysicalConnection path,
    int order,
  ) {
    final target =
        identical(source.path, path) ? source : source.withPath(path);
    final netId = _graph.netId(_graph.portNodes[path.steps.first.from])!;
    return WiringConnection._(
      target,
      source,
      order,
      netId,
      _potentials.forNet(netId),
      _address(path.from),
      _address(path.to),
      _numbering.bindingFor(target.firstWireId),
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
    yield* LineWiring.prepare(_project);
    yield* _numbering.prepare();
    yield* ConnectivityIndex.prepare(_project);
    yield* _resolver.prepareAddresses();
    yield* _properties.prepare();
    yield* _potentials.prepareConflicts();
    final rows = <WiringConnection>[];
    final ends = <WiringEnd>[];
    for (final t in _numbering.targets) {
      for (final path in _lines.paths(t.path)) {
        final row = _connection(t, path, rows.length);
        rows.add(row);
        ends.addAll(row.ends);
        yield null;
      }
    }
    _connections ??= List.unmodifiable(rows);
    _ends ??= List.unmodifiable(ends);
  }

  List<WiringEnd>? _ends;
  List<WiringEnd> get ends {
    if (_ends == null) {
      for (final _ in prepareConnections()) {}
    }
    return _ends!;
  }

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
      yield MarkingSource._(MarkingKind.strip, strip.id, layout.designation);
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
        number:
            numbers[end.connection.target.firstWireId] ??
            end.connection.binding?.number,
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
      final left = a.potential?.printedName(_physical),
          right = b.potential?.printedName(_physical);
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

  List<WiringContact>? _contactsList;
  List<WiringContact> get contacts {
    if (_contactsList == null) {
      for (final _ in prepareContacts()) {}
    }
    return _contactsList!;
  }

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
    final pin = _physical.unassigned(terminal.id);
    List<WiringEnd> endsFor(Iterable<ContactOccurrence> occurrences) {
      final result = [for (final o in occurrences) ...?byRef[o.port.ref]];
      if (result.length > 1) {
        result.sort((a, b) {
          final order = a.connection.order.compareTo(b.connection.order);
          return order != 0 ? order : a.key.compareTo(b.key);
        });
      }
      return result;
    }

    final pinOccurrences =
        pin == null
            ? const <ContactOccurrence>[]
            : List<ContactOccurrence>.unmodifiable(_physical.placements(pin));
    final pinEnds =
        pin == null
            ? const <WiringEnd>[]
            : List<WiringEnd>.unmodifiable(endsFor(pinOccurrences));
    for (final side in _physical.sides(terminal.id)) {
      final placements = _physical.placements(side).toList();
      yield WiringContact._(
        component,
        _physical.device(terminal.id),
        terminal,
        side.identity.sideId!,
        side.label,
        side.address,
        _graph.netId(node),
        _potentials.atTerminal(terminal.id),
        placements,
        endsFor(placements),
        pinOccurrences,
        pinEnds,
      );
    }
  }

  Iterable<void> prepareContacts() sync* {
    if (_contactsList != null) return;
    yield* prepareConnections();
    final byRef = <WireEndpoint, List<WiringEnd>>{};
    for (final end in ends) {
      (byRef[end.point.ref] ??= []).add(end);
      yield null;
    }
    final rows = <WiringContact>[];
    for (final component in _project.components) {
      final model = component.electrical;
      if (model == null || !_installed(component)) continue;
      for (final terminal in model.terminals) {
        rows.addAll(_contactsFor(component, terminal, byRef));
        yield null;
      }
    }
    yield* sortInSteps(rows, (a, b) {
      final device = naturalCompare(a.designation, b.designation);
      if (device != 0) return device;
      final label = naturalCompare(a.label, b.label);
      if (label != 0) return label;
      final terminal = a.terminalId.compareTo(b.terminalId);
      return terminal != 0 ? terminal : a.portId.compareTo(b.portId);
    });

    final result = <String, List<WiringContact>>{};
    for (final contact in rows) {
      (result[contact.terminalId] ??= []).add(contact);
      yield null;
    }
    _contactsByTerminal ??= result;
    _contactsList ??= List.unmodifiable(rows);
  }

  Map<String, List<WiringContact>>? _contactsByTerminal;

  List<WiringContact> _contacts(String id) {
    if (_contactsByTerminal == null) {
      for (final _ in prepareContacts()) {}
    }
    return List.unmodifiable(
      _contactsByTerminal![id] ?? const <WiringContact>[],
    );
  }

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
            designation: _physical.terminal(id),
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

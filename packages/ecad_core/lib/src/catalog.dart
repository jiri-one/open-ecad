// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'dart:math' as math;

import 'model.dart';
import 'terminal_symbol_geometry.dart';

part 'iec_builder.dart';
part 'iec_symbols.dart';
part 'iec_switches.dart';
part 'iec_power.dart';

class PortDefinition {
  const PortDefinition({
    required this.id,
    required this.label,
    required this.position,
    this.direction,
  });
  final String id;
  final String label;

  /// Offset from the symbol's center, before rotation.
  final Vec2 position;
  final Vec2? direction;
}

enum SymbolCategory {
  coils,
  contacts,
  switches,
  sensors,
  protection,
  loads,
  measuring,
  power,
  terminals,
  plugs,
  plc,
  potentials,
  passive,
  semiconductors;

  String labelFor(String language) => symbolLabel('category_$name', language);
  String get label => labelFor(Languages.current);
}

sealed class SymbolPrimitive {
  const SymbolPrimitive();
}

class SymbolPath extends SymbolPrimitive {
  SymbolPath(Iterable<Vec2> points, {this.closed = false, this.filled = false})
    : points = List.unmodifiable(points);
  final List<Vec2> points;
  final bool closed;
  final bool filled;
}

class SymbolCircle extends SymbolPrimitive {
  const SymbolCircle(this.center, this.radius, this.filled);
  final Vec2 center;
  final double radius;
  final bool filled;
}

class SymbolText extends SymbolPrimitive {
  const SymbolText(this.position, this.text, this.size, this.centered);
  final Vec2 position;
  final String text;
  final double size;
  final bool centered;
  double get baseline => position.y + size * .35;
}

class SymbolDefinition extends SymbolGeometry {
  SymbolDefinition({
    required this.kind,
    required this.prefix,
    required this.category,
    required super.width,
    required super.height,
    required super.ports,
    required List<SymbolPrimitive> graphics,
    this.poles,
    this.snapshot,
    this.defaultLabel = '',
  }) : graphics = List.unmodifiable(graphics);

  static const strokeWidth = .9;
  final CustomSymbol? snapshot;
  String get key => snapshot?.key ?? kind.key;
  final DeviceKind kind;
  String labelFor(String language) =>
      snapshot?.name ?? symbolLabel(kind.name, language);
  String get label => labelFor(Languages.current);
  final String prefix;
  final SymbolCategory category;
  final int? poles;
  SymbolFunction get function => kind.function;
  bool get switchedNeutral => poles != null && ports.last.label == "N'";
  int get overcurrentPoles => switch (function) {
    SymbolFunction.breaker ||
    SymbolFunction.rcbo ||
    SymbolFunction.fuse ||
    SymbolFunction.overload ||
    SymbolFunction.motorProtection => poles! - (switchedNeutral ? 1 : 0),
    _ => 0,
  };
  Iterable<(PortDefinition, PortDefinition)> get polePairs sync* {
    if (poles case final n?) {
      for (var i = 0; i < n; i++) {
        yield (ports[i], ports[i + n]);
      }
    }
  }

  final String defaultLabel;
  Iterable<(PortDefinition, PortDefinition)> get potentialPairs =>
      switch (function) {
        SymbolFunction.breaker ||
        SymbolFunction.rcbo ||
        SymbolFunction.rcd ||
        SymbolFunction.fuse ||
        SymbolFunction.overload ||
        SymbolFunction.motorProtection ||
        SymbolFunction.mainContact => polePairs,
        _ => const [],
      };

  final List<SymbolPrimitive> graphics;
  bool get isLogical => category == SymbolCategory.potentials;
  bool get isTerminal => category == SymbolCategory.terminals;
  bool get isFeedthrough => isTerminal || kind == DeviceKind.plugPair;
  ContinuationGlyph get glyph => switch (kind) {
    DeviceKind.earth => ContinuationGlyph.earth,
    DeviceKind.intr => ContinuationGlyph.arrow,
    _ => ContinuationGlyph.potential,
  };
}

extension ContinuationSymbol on ContinuationMarker {
  SymbolTransform get labelTransform =>
      SymbolTransform(origin: position, rotation: rotation);

  SymbolDefinition get definition => definitionFor(switch (glyph) {
    ContinuationGlyph.arrow => DeviceKind.intr,
    ContinuationGlyph.potential => DeviceKind.pot,
    ContinuationGlyph.earth => DeviceKind.earth,
  });

  double get rotation {
    final from = definition.ports.single.direction!;
    final to = sideDirection(direction);
    return (math.atan2(to.y, to.x) - math.atan2(from.y, from.x)) *
        180 /
        math.pi;
  }

  Vec2 get symbolOrigin =>
      position - definition.ports.single.position.rotated(rotation);
}

abstract final class SymbolCatalog {
  static final _loading = _iecSymbols().iterator;
  static List<SymbolDefinition>? _definitions;

  static Iterable<void> prepare() sync* {
    while (_loading.moveNext()) {
      if (_loading.current case final ready?) {
        _definitions = ready;
      } else {
        yield null;
      }
    }
  }

  static final definitions = () {
    for (final _ in prepare()) {}
    return _definitions!;
  }();
  static final _byKind = {for (final d in definitions) d.kind: d};
  static final _byKey = {for (final d in definitions) d.kind.key: d};
  static SymbolDefinition? byKey(String key) => _byKey[key];

  static final _potentials = {
    for (final d in definitions)
      if (d.isLogical && d.glyph == ContinuationGlyph.potential)
        d.defaultLabel: d.kind,
  };
  static final _usage = Expando<Map<DeviceKind, int>>();
  static Map<DeviceKind, int> usage(EcadProject project) =>
      _usage[project] ??= _count(project);

  static Map<DeviceKind, int> _count(EcadProject project) {
    final counts = <DeviceKind, int>{};
    late final labels = {
      for (final link in project.continuationLinks) link.id: link.label,
    };
    void add(DeviceKind kind) =>
        counts.update(kind, (n) => n + 1, ifAbsent: () => 1);
    for (final page in project.pages) {
      for (final device in page.devices) {
        if (device.kind case final kind? when device.snapshot == null)
          add(kind);
      }
      for (final marker in page.continuations) {
        // Potential presets share a glyph and differ only by their net label.
        add(
          marker.glyph == ContinuationGlyph.potential
              ? _potentials[labels[marker.linkId]] ?? DeviceKind.pot
              : marker.definition.kind,
        );
      }
    }
    return Map.unmodifiable(counts);
  }

  static SymbolDefinition definitionFor(DeviceKind kind) => _byKind[kind]!;

  /// Bare and dash-prefixed labels reserve the same generated number.
  static String nextDesignation(
    Iterable<Component> components,
    DeviceKind kind,
  ) {
    final prefix = definitionFor(kind).prefix.toUpperCase();
    final used = {
      for (final c in components) designationKey(c.designation ?? ''),
    };
    var number = 1;
    final key = referenceKey(prefix);
    while (used.contains('$key$number') || used.contains('-$key$number')) {
      number++;
    }
    return '-$prefix$number';
  }

  static Vec2 worldPortPosition(Device device, String portId) {
    final port = geometryFor(device).portById(portId);
    if (port == null) {
      throw EcadException(
        Msg.unknownPortOn(portId, device.id),
        code: 'invalid_port',
      );
    }
    return device.transform.toWorld(port.position);
  }
}

List<SymbolPrimitive> orientSymbol(
  List<SymbolPrimitive> graphics,
  SymbolTransform transform,
) {
  if (!transform.mirrored && transform.rotation == 0) return graphics;
  return [
    for (final shape in graphics)
      switch (shape) {
        SymbolPath() => SymbolPath(
          shape.points.map(transform.vector),
          closed: shape.closed,
          filled: shape.filled,
        ),
        SymbolCircle() => SymbolCircle(
          transform.vector(shape.center),
          shape.radius,
          shape.filled,
        ),
        SymbolText() => SymbolText(
          transform.vector(shape.position),
          shape.text,
          shape.size,
          shape.centered,
        ),
      },
  ];
}

SymbolDefinition definitionFor(DeviceKind kind) =>
    SymbolCatalog.definitionFor(kind);
Vec2 worldPortPosition(Device device, String portId) =>
    SymbolCatalog.worldPortPosition(device, portId);

class SymbolGeometry {
  SymbolGeometry({
    required this.width,
    required this.height,
    required List<PortDefinition> ports,
  }) : ports = List.unmodifiable(ports);
  final double width;
  final double height;
  final List<PortDefinition> ports;
  PortDefinition? portById(String id) => findById(ports, id, (p) => p.id);
}

Vec2 sideDirection(PortSide side) => switch (side) {
  PortSide.left => const Vec2(-1, 0),
  PortSide.right => const Vec2(1, 0),
  PortSide.top => const Vec2(0, -1),
  PortSide.bottom => const Vec2(0, 1),
};

final _blockGeometry = Expando<SymbolGeometry>();

SymbolGeometry geometryFor(Device device) {
  final symbol = device.symbol;
  switch (symbol) {
    case TerminalSymbolSpec(:final sides):
      final geometry = TerminalSymbolGeometry(sides: sides);
      return SymbolGeometry(
        width: geometry.portDistance * 2,
        height: geometry.portDistance * 2,
        ports: [
          for (final port in geometry.ports)
            PortDefinition(
              id: port.key,
              label: '',
              position: port.position,
              direction: port.normal,
            ),
        ],
      );
    case BuiltinSymbolSpec():
      return device.symbolDrawing;
    case PortBlockSpec(:final width, :final height, :final ports):
      return _blockGeometry[symbol] ??= SymbolGeometry(
        width: width,
        height: height,
        ports: [
          for (final port in ports)
            PortDefinition(
              id: port.id,
              label: '',
              direction: sideDirection(port.side),
              position: switch (port.side) {
                PortSide.left => Vec2(
                  -width / 2,
                  height * (port.fraction - .5),
                ),
                PortSide.right => Vec2(
                  width / 2,
                  height * (port.fraction - .5),
                ),
                PortSide.top => Vec2(width * (port.fraction - .5), -height / 2),
                PortSide.bottom => Vec2(
                  width * (port.fraction - .5),
                  height / 2,
                ),
              },
            ),
        ],
      );
  }
}

String? deviceSubtitle(
  Device device,
  Component component,
  Article? article,
  String language,
) {
  if (article != null && article.specification.isNotEmpty) {
    return article.specification;
  }
  final function = component.electrical?.functionById(device.functionId);
  if (function != null) return function.nameFor(language);
  return device.kind == null
      ? null
      : definitionFor(device.kind!).labelFor(language);
}

extension DevicePinLabels on Device {
  // Coincident poles share a designation but keep distinct electrical IDs.
  String pinLabelId(String portId) {
    if (symbol case PortBlockSpec(:final ports)) {
      final pin = findById(ports, portId, (p) => p.id);
      if (pin != null) {
        return ports.firstWhere((p) => p.location == pin.location).id;
      }
    }
    return portId;
  }

  Device editPinLabel(String portId, PinLabel Function(PinLabel) change) {
    final id = pinLabelId(portId);
    final pins = labels.pins;
    return copyWith(
      labels: labels.copyWith(
        pins: {...pins, id: change(pins[id] ?? const PinLabel())},
      ),
    );
  }
}

String? terminalIdFor(Device device, String portId) => switch (device.symbol) {
  TerminalSymbolSpec(:final sides, :final terminalId) =>
    sides.any((s) => s.name == portId) ? terminalId : null,
  BuiltinSymbolSpec(:final bindings) => bindings[portId],
  PortBlockSpec(:final ports) =>
    findById(ports, portId, (p) => p.id)?.terminalId,
};

({Component component, Device device}) createTerminalComponent({
  required String componentId,
  required String deviceId,
  required String stripId,
  required Vec2 position,
  String number = '1',
  DeviceKind kind = DeviceKind.terminal,
  CustomSymbol? snapshot,
  Set<PortSide> sides = const {PortSide.top, PortSide.bottom},
  String? articleId,
  String description = '',
  OccurrenceMode mode = OccurrenceMode.wiring,
}) {
  final definition = snapshot?.definition ?? definitionFor(kind);
  if (!definition.isTerminal) throw ArgumentError.value(kind, 'kind');
  final terminal = ComponentTerminal(
    id: newId('terminal'),
    designation: 'through',
  );
  final function = ComponentFunction.fromSymbol(
    id: newId('function'),
    kind: kind,
    terminalIds: [terminal.id],
  );
  return (
    component: Component(
      id: componentId,
      terminal: TerminalAssignment(stripId: stripId, number: number),
      articleId: articleId,
      description: description,
      electrical: ElectricalModel(terminals: [terminal], functions: [function]),
    ),
    device: Device(
      id: deviceId,
      componentId: componentId,
      functionId: function.id,
      position: position,
      mode: mode,
      symbol:
          kind == DeviceKind.terminal
              ? TerminalSymbolSpec(terminalId: terminal.id, sides: sides)
              : BuiltinSymbolSpec(
                kind: kind,
                snapshot: snapshot,
                bindings: {for (final p in definition.ports) p.id: terminal.id},
              ),
    ),
  );
}

({Component component, Device device}) createBuiltinComponent({
  required String componentId,
  required String deviceId,
  required DeviceKind kind,
  required String designation,
  CustomSymbol? snapshot,
  required Vec2 position,
  String? articleId,
  String description = '',
  OccurrenceMode mode = OccurrenceMode.wiring,
}) {
  final definition = snapshot?.definition ?? definitionFor(kind);
  if (definition.isLogical)
    throw const EcadException(
      Msg.useAContinuationMarkerForALogical,
      code: 'logical_symbol',
    );
  final terminals = [
    for (final port in definition.ports.take(
      definition.isFeedthrough ? 1 : definition.ports.length,
    ))
      ComponentTerminal(id: newId('terminal'), designation: port.label),
  ];
  final function = ComponentFunction.fromSymbol(
    id: newId('function'),
    kind: kind,
    terminalIds: terminals.map((t) => t.id).toList(),
  );
  return (
    component: Component(
      id: componentId,
      designation: designation,
      designationClass:
          DesignationProfile.classes.contains(kind.function)
              ? kind.function
              : null,
      articleId: articleId,
      description: description,
      electrical: ElectricalModel(terminals: terminals, functions: [function]),
    ),
    device: Device(
      id: deviceId,
      componentId: componentId,
      functionId: function.id,
      position: position,
      mode: mode,
      symbol: BuiltinSymbolSpec(
        kind: kind,
        snapshot: snapshot,
        bindings: {
          for (var i = 0; i < definition.ports.length; i++)
            definition.ports[i].id:
                terminals[definition.isFeedthrough ? 0 : i].id,
        },
      ),
    ),
  );
}

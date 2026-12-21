// SPDX-License-Identifier: GPL-3.0-or-later
part of 'document_layout.dart';

class PrintedGraphic {
  PrintedGraphic._(this.element, this.body, this.decoration, this.field);
  final PrintedField? field;
  final DrawingElement element, body;
  final bool decoration;
  late final text = GraphicTextLayout(element);

  static Iterable<PrintedGraphic> _parts(
    DrawingElement element,
    String language, {
    bool decoration = false,
    PrintedField? field,
  }) sync* {
    if (!decoration && element.kind == DrawingKind.text && field == null) {
      return;
    }
    final appearance = element.presentation(language);
    yield PrintedGraphic._(element, appearance.body, decoration, field);
    for (final part in appearance.decorations) {
      yield* _parts(part, language, decoration: true);
    }
  }
}

class PrintedDevice {
  PrintedDevice._(this.source);
  final PrintedSymbol source;
  Device get device => source.device;
  late final symbol = orientSymbol(source.graphics, device.transform);
  late final ports = source.ports.map((port) => port.geometry.point).toSet();
  late final terminal = TerminalSymbolGeometry(
    sides: (device.symbol as TerminalSymbolSpec).sides,
    center: device.position,
    quarterTurns: device.rotation ~/ 90,
    mirrored: device.mirrored,
  );
}

class SchematicReplay {
  SchematicReplay._(this.printed);
  final PrintedSheet printed;
  Sheet get _sheet => printed.sheet;
  late final layout = SchematicLayout.printed(printed, printing: true);
  late final _graphics = [
    for (final g in _sheet.visibleGraphics(printing: true))
      ...PrintedGraphic._parts(g, printed.language, field: printed.graphic(g)),
  ];
  late final _devices = [
    for (final d in printed.symbols.values) PrintedDevice._(d),
  ];
  late final _jumps = WireJumps.forSheet(_sheet);
  late final _wires = [
    for (final entry in layout.routes.entries)
      (
        entry.key.id,
        SheetRouting(_sheet).route(entry.key),
        _jumps[entry.key.id] ?? [entry.value],
      ),
  ];

  void replay({
    required void Function(PrintedGraphic) graphic,
    required void Function(ContinuationMarker, ContinuationCrossReference)
    marker,
    required void Function(PrintedDevice) device,
    required void Function(ConnectionCorner, double) corner,
    required void Function(String, WireRoute, List<List<Vec2>>) wire,
    void Function()? mounting,
  }) {
    _graphics.forEach(graphic);
    if (_sheet.mountingView != null) mounting?.call();
    for (final m in _sheet.continuations) {
      marker(m, layout.markerLabels[m.id]!);
    }
    _devices.forEach(device);
    for (final c in _sheet.corners) {
      corner(c, c.dotRadius(_sheet.teeDot));
    }
    for (final (id, route, paths) in _wires) {
      wire(id, route, paths);
    }
  }
}

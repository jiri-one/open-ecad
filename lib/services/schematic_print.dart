// SPDX-License-Identifier: GPL-3.0-or-later
part of 'document_layout.dart';

class PrintedGraphic {
  PrintedGraphic._(this.element, this.body, this.decoration);
  final DrawingElement element, body;
  final bool decoration;
  late final text = GraphicTextLayout(element);

  static Iterable<PrintedGraphic> _parts(
    DrawingElement element,
    String language, {
    bool decoration = false,
  }) sync* {
    final appearance = element.presentation(language);
    yield PrintedGraphic._(element, appearance.body, decoration);
    for (final part in appearance.decorations) {
      yield* _parts(part, language, decoration: true);
    }
  }
}

class PrintedDevice {
  PrintedDevice._(this.device, this._resolver);
  final Device device;
  final ProjectResolver _resolver;
  late final symbol = orientSymbol(
    _resolver.builtinGraphics(device),
    device.transform,
  );
  late final ports =
      _resolver.ports(device).map((port) => port.geometry.point).toSet();
  late final terminal = TerminalSymbolGeometry(
    sides: (device.symbol as TerminalSymbolSpec).sides,
    center: device.position,
    quarterTurns: device.rotation ~/ 90,
    mirrored: device.mirrored,
  );
}

class SchematicPrint {
  SchematicPrint._(this._resolver, this._sheet);
  final ProjectResolver _resolver;
  final Sheet _sheet;
  late final layout = SchematicLayout(_resolver, _sheet, printing: true);
  late final _graphics = [
    for (final g in _sheet.visibleGraphics(printing: true))
      ...PrintedGraphic._parts(g, _resolver.project.documentLanguage),
  ];
  late final _devices = [
    for (final d in _sheet.devices) PrintedDevice._(d, _resolver),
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

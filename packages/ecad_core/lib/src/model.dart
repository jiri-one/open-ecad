// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'l10n/messages.dart';
import 'printed_text.dart';
export 'l10n/messages.dart';
import 'graphics.dart';
import 'drawing_frames.dart';
import 'domain.dart';
import 'custom_symbol.dart';
import 'block_model.dart';
export 'block_model.dart';
export 'custom_symbol.dart';
import 'structure.dart';
import 'custom_properties.dart';
export 'custom_properties.dart';
export 'property_input.dart';
import 'electrical_links.dart';
export 'electrical_links.dart';
import 'sheet_document.dart';
export 'sheet_document.dart';
export 'device_kind.dart';
export 'domain.dart';
export 'drawing_frames.dart';
export 'structure.dart';

part 'project_size.dart';
part 'harness_model.dart';
part 'wire_number_data.dart';

typedef JsonRecords =
    Object Function<T extends Object>(
      List<T> items,
      Map<String, Object?> Function(T) encode,
    );

List<Map<String, Object?>> encodeRecords<T extends Object>(
  List<T> items,
  Map<String, Object?> Function(T) encode,
) => items.map(encode).toList();

Object? canonicalJson(Object? value) {
  if (value is Map<String, Object?>) {
    final keys = value.keys.toList()..sort();
    return {for (final key in keys) key: canonicalJson(value[key])};
  }
  if (value is List) return value.map(canonicalJson).toList();
  return value;
}

/// Shared format limits. Project files are data, never executable instructions.
abstract final class ProjectLimits {
  static final identifier = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}$');
  static const maxPages = 10000;
  static const maxArticles = 20000;
  static const maxComponents = 20000;
  static const maxComponentDescription = 8192;
  static const maxComponentLocation = 200;
  static const maxTerminals = 100000;
  static const maxTerminalReferences = 1000000;
  static const maxPorts = 100000;

  /// A sheet may come from any page of a much longer source document.
  static const maxSourcePage = 1000000;
  static const maxDevices = 20000;
  static const maxWires = 40000;
  static const maxWireColor = 32;
  static const maxWireClass = 100;
  static const maxWaypoints = 256;
  static const maxGraphics = 500000;
  static const maxPathSegments = 10000;
  static const maxTotalPathSegments = 4000000;
  static const maxDashValues = 64;
  static const maxDrawingText = 65536;
  static const maxImageBytes = 16 * 1024 * 1024;
  static const maxImageBase64Chars = ((maxImageBytes + 2) ~/ 3) * 4;
  static const maxTotalImageBytes = 64 * 1024 * 1024;
  static const maxTotalImageBase64Chars = ((maxTotalImageBytes + 2) ~/ 3) * 4;
  static const maxImageDimension = 16384;
  static const maxImagePixels = 64 * 1024 * 1024;
  static const maxCommands = 1000;
  static const maxCoordinate = 1000000.0;
  static const maxRevision = 9007199254740990;
  static const maxFileBytes = 128 * 1024 * 1024;
}

class EcadException implements Exception {
  const EcadException(this.text, {this.code = 'invalid_project'});
  final CoreText text;
  String get message => text.render();
  Map<String, Object> get parameters => text.parameters;
  Map<String, Object> toJson() => {
    'code': code,
    'messageKey': text.key,
    'parameters': parameters,
    'message': message,
  };
  final String code;

  @override
  String toString() => 'EcadException ($code): $message';
}

EcadException missingSheet(String id) =>
    EcadException(Msg.sheetDoesNotExist(id), code: 'missing_sheet');

EcadException lockedSheetError(Sheet sheet) => EcadException(
  Msg.lockedSheetEdit(fullPageDesignation(sheet)),
  code: 'locked_sheet',
);

class Vec2 {
  const Vec2(this.x, this.y);
  final double x;
  final double y;
  static const zero = Vec2(0, 0);

  Vec2 operator +(Vec2 other) => Vec2(x + other.x, y + other.y);
  Vec2 operator -(Vec2 other) => Vec2(x - other.x, y - other.y);
  Vec2 operator *(double scale) => Vec2(x * scale, y * scale);
  Vec2 operator /(double scale) => Vec2(x / scale, y / scale);
  Vec2 operator -() => Vec2(-x, -y);
  double get lengthSquared => x * x + y * y;
  double get length => math.sqrt(lengthSquared);
  double distanceTo(Vec2 other) => (this - other).length;
  double distanceSquaredTo(Vec2 other) => (this - other).lengthSquared;
  Vec2 snapped(double grid) {
    if (!grid.isFinite || grid <= 0) {
      throw const EcadException(Msg.gridSpacingMustBePositiveAndFinite);
    }
    return Vec2((x / grid).round() * grid, (y / grid).round() * grid);
  }

  Vec2 rotated(double degrees) {
    switch (degrees % 360) {
      case 0:
        return this;
      case 90:
        return Vec2(-y, x);
      case 180:
        return -this;
      case 270:
        return Vec2(y, -x);
    }
    final radians = degrees * math.pi / 180;
    final c = math.cos(radians);
    final s = math.sin(radians);
    return Vec2(x * c - y * s, x * s + y * c);
  }

  Map<String, Object?> toJson() => {'x': x, 'y': y};
  factory Vec2.fromJson(Object? value) {
    final map = jsonObject(value, Msg.schemaPoint, allowed: const {'x', 'y'});
    return Vec2(jsonNumber(map, 'x'), jsonNumber(map, 'y'));
  }

  @override
  bool operator ==(Object other) =>
      other is Vec2 && x == other.x && y == other.y;
  @override
  int get hashCode => Object.hash(x, y);
  @override
  String toString() => 'Vec2($x, $y)';
}

sealed class WireEndpoint {
  const WireEndpoint();
  String get ownerId;

  // NUL cannot occur in an ID, even when the owner or port contains colons.
  String get orderKey {
    final port = switch (this) {
      TerminalRef(:final portId) => 't$portId',
      CornerRef(:final portId) => 'c$portId',
      ContinuationRef() => '',
    };
    return '$ownerId\u0000$port';
  }

  Map<String, Object?> toJson();
  factory WireEndpoint.fromJson(Object? value) {
    final map = jsonObject(value, Msg.schemaEndpoint);
    return switch (jsonString(map, 'kind')) {
      'symbol' => TerminalRef.fromJson(value),
      'continuation' => ContinuationRef.fromJson(value),
      'corner' => CornerRef.fromJson(value),
      _ =>
        throw const EcadException(
          Msg.unknownEndpointKind,
          code: 'invalid_schema',
        ),
    };
  }
}

enum CornerOrientation {
  topLeft('┌', Vec2(1, 0), Vec2(0, 1)),
  topRight('┐', Vec2(0, 1), Vec2(-1, 0)),
  bottomRight('┘', Vec2(-1, 0), Vec2(0, -1)),
  bottomLeft('└', Vec2(0, -1), Vec2(1, 0));

  const CornerOrientation(this.glyph, this.a, this.b);
  final String glyph;
  final Vec2 a;
  final Vec2 b;
  CornerOrientation turned(int quarterTurns) =>
      values[(index + quarterTurns) % values.length];
  CornerOrientation get rotated => turned(1);
}

enum JunctionKind {
  corner(['a', 'b']),
  tee(['inlet', 'outlet', 'branch']),
  cross(['inlet', 'outlet', 'branch', 'opposite']);

  const JunctionKind(this.arms);
  final List<String> arms;

  String glyph(CornerOrientation orientation) => switch (this) {
    corner => orientation.glyph,
    tee => const ['┬', '┤', '┴', '├'][orientation.index],
    cross => const ['┼ ↓', '┼ ←', '┼ ↑', '┼ →'][orientation.index],
  };
}

enum JumpStyle { none, gap, arc, bridge }

enum JumpWire { vertical, horizontal }

enum TeeDot { normal, large, none }

class ConnectionCorner {
  const ConnectionCorner({
    required this.id,
    required this.position,
    this.kind = JunctionKind.corner,
    this.manualPorts = const ManualPorts.none(),
    this.orientation = CornerOrientation.topLeft,
  });
  static const armLength = 10.0;
  final String id;
  final Vec2 position;
  final JunctionKind kind;
  final ManualPorts manualPorts;
  final CornerOrientation orientation;

  List<String> get arms => kind.arms;
  String get glyph => kind.glyph(orientation);

  Vec2? direction(String portId) => switch ((kind, portId)) {
    (JunctionKind.corner, 'a') => orientation.a,
    (JunctionKind.corner, 'b') => orientation.b,
    (JunctionKind.corner, _) => null,
    (_, 'inlet') => -orientation.a,
    (_, 'outlet') => orientation.a,
    (_, 'branch') => orientation.b,
    (JunctionKind.cross, 'opposite') => -orientation.b,
    _ => null,
  };
  Vec2? portPosition(String portId) =>
      direction(portId) == null
          ? null
          : position + direction(portId)! * armLength;

  List<List<Vec2>> get paths => [
    [portPosition(arms[0])!, position, portPosition(arms[1])!],
    if (kind != JunctionKind.corner)
      [
        if (kind == JunctionKind.cross) portPosition('opposite')!,
        position,
        portPosition('branch')!,
      ],
  ];

  double dotRadius(TeeDot style) => switch (kind) {
    JunctionKind.corner => 0,
    JunctionKind.cross => 3.5,
    JunctionKind.tee => switch (style) {
      TeeDot.none => 0,
      TeeDot.normal => 3.5,
      TeeDot.large => 5,
    },
  };

  ConnectionCorner copyWith({
    String? id,
    Vec2? position,
    CornerOrientation? orientation,
    ManualPorts? manualPorts,
  }) => ConnectionCorner(
    manualPorts: manualPorts ?? this.manualPorts,
    id: id ?? this.id,
    kind: kind,
    position: position ?? this.position,
    orientation: orientation ?? this.orientation,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'position': position.toJson(),
    'kind': kind.name,
    'orientation': orientation.name,
    if (manualPorts.ids.isNotEmpty) 'manualPorts': manualPorts.ids.toList(),
  };
  factory ConnectionCorner.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaConnectionCorner,
      allowed: const {'id', 'position', 'orientation', 'kind', 'manualPorts'},
    );
    return ConnectionCorner(
      id: jsonString(map, 'id', max: 128),
      position: Vec2.fromJson(map['position']),
      kind: jsonEnum(map, 'kind', JunctionKind.values),
      manualPorts: ManualPorts.read(map),
      orientation: jsonEnum(map, 'orientation', CornerOrientation.values),
    );
  }
}

class CornerRef extends WireEndpoint {
  const CornerRef({required this.cornerId, required this.portId});
  final String cornerId;
  final String portId;
  @override
  String get ownerId => cornerId;
  @override
  Map<String, Object?> toJson() => {
    'kind': 'corner',
    'cornerId': cornerId,
    'portId': portId,
  };
  factory CornerRef.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaCornerEndpoint,
      allowed: const {'kind', 'cornerId', 'portId'},
    );
    if (map['kind'] != 'corner') {
      throw const EcadException(
        Msg.invalidEndpointKind,
        code: 'invalid_schema',
      );
    }
    return CornerRef(
      cornerId: jsonString(map, 'cornerId', max: 128),
      portId: jsonString(map, 'portId', max: 128),
    );
  }
  @override
  bool operator ==(Object other) =>
      other is CornerRef &&
      cornerId == other.cornerId &&
      portId == other.portId;
  @override
  int get hashCode => Object.hash('corner', cornerId, portId);
}

class ContinuationRef extends WireEndpoint {
  const ContinuationRef({required this.markerId});
  final String markerId;
  @override
  String get ownerId => markerId;
  @override
  Map<String, Object?> toJson() => {
    'kind': 'continuation',
    'markerId': markerId,
  };
  factory ContinuationRef.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaContinuationEndpoint,
      allowed: const {'kind', 'markerId'},
    );
    if (map['kind'] != 'continuation')
      throw const EcadException(
        Msg.invalidEndpointKind,
        code: 'invalid_schema',
      );
    return ContinuationRef(markerId: jsonString(map, 'markerId', max: 128));
  }
  @override
  bool operator ==(Object other) =>
      other is ContinuationRef && markerId == other.markerId;
  @override
  int get hashCode => Object.hash('continuation', markerId);
}

class TerminalRef extends WireEndpoint {
  const TerminalRef({required this.deviceId, required this.portId});
  final String deviceId;
  final String portId;
  @override
  String get ownerId => deviceId;
  @override
  Map<String, Object?> toJson() => {
    'kind': 'symbol',
    'deviceId': deviceId,
    'portId': portId,
  };
  factory TerminalRef.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaTerminal,
      allowed: const {'kind', 'deviceId', 'portId'},
    );
    if (map['kind'] != 'symbol')
      throw const EcadException(
        Msg.invalidEndpointKind,
        code: 'invalid_schema',
      );
    return TerminalRef(
      deviceId: jsonString(map, 'deviceId', max: 128),
      portId: jsonString(map, 'portId', max: 128),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TerminalRef &&
      deviceId == other.deviceId &&
      portId == other.portId;
  @override
  int get hashCode => Object.hash(deviceId, portId);
  @override
  String toString() => '$deviceId:$portId';
}

class Wire {
  Wire({
    required this.id,
    required this.from,
    required this.to,
    List<Vec2> waypoints = const [],
    this.crossSectionMm2,
    this.colorCode,
    this.wireClass,
    this.fromLeadLimit,
    this.toLeadLimit,
  }) : waypoints = List.unmodifiable(waypoints);
  final String id;
  final WireEndpoint from;
  final WireEndpoint to;
  final List<Vec2> waypoints;
  final double? crossSectionMm2;
  final String? colorCode;
  final String? wireClass;
  static final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]');
  static bool validLabel(String? value, int limit) =>
      value == null ||
      value.isNotEmpty &&
          value.length <= limit &&
          value.trim() == value &&
          !_controls.hasMatch(value);

  // A fixed bend can land on the moving lead's axis and look attached after reload.
  final int? fromLeadLimit, toLeadLimit;
  bool get isAutomatic => false;
  bool get validRouteGeometry {
    bool validLimit(int? n) => n == null || n >= 0 && n < waypoints.length;
    return waypoints.length <= ProjectLimits.maxWaypoints &&
        validLimit(fromLeadLimit) &&
        validLimit(toLeadLimit) &&
        waypoints.every(
          (p) =>
              p.x.abs() <= ProjectLimits.maxCoordinate &&
              p.y.abs() <= ProjectLimits.maxCoordinate,
        );
  }

  (WireEndpoint, WireEndpoint) get orderedEnds =>
      from.orderKey.compareTo(to.orderKey) <= 0 ? (from, to) : (to, from);

  bool joins(WireEndpoint a, WireEndpoint b) =>
      (from == a && to == b) || (from == b && to == a);

  Wire copyWith({
    String? id,
    WireEndpoint? from,
    WireEndpoint? to,
    List<Vec2>? waypoints,
    Object? crossSectionMm2 = unchanged,
    Object? colorCode = unchanged,
    Object? wireClass = unchanged,
    int? fromLeadLimit,
    int? toLeadLimit,
  }) => Wire(
    id: id ?? this.id,
    from: from ?? this.from,
    to: to ?? this.to,
    waypoints: waypoints ?? this.waypoints,
    crossSectionMm2:
        identical(crossSectionMm2, unchanged)
            ? this.crossSectionMm2
            : (crossSectionMm2 as num?)?.toDouble(),
    colorCode:
        identical(colorCode, unchanged) ? this.colorCode : colorCode as String?,
    wireClass:
        identical(wireClass, unchanged) ? this.wireClass : wireClass as String?,
    fromLeadLimit:
        fromLeadLimit ?? (waypoints == null ? this.fromLeadLimit : null),
    toLeadLimit: toLeadLimit ?? (waypoints == null ? this.toLeadLimit : null),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'from': from.toJson(),
    'to': to.toJson(),
    'waypoints': waypoints.map((p) => p.toJson()).toList(),
    if (crossSectionMm2 != null) 'crossSectionMm2': crossSectionMm2,
    if (colorCode != null) 'colorCode': colorCode,
    if (wireClass != null) 'wireClass': wireClass,
    if (fromLeadLimit != null) 'fromLeadLimit': fromLeadLimit,
    if (toLeadLimit != null) 'toLeadLimit': toLeadLimit,
  };
  factory Wire.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaWire,
      allowed: const {
        'id',
        'from',
        'to',
        'waypoints',
        'crossSectionMm2',
        'colorCode',
        'wireClass',
        'fromLeadLimit',
        'toLeadLimit',
      },
    );
    final points =
        jsonList(
          map,
          'waypoints',
          max: ProjectLimits.maxWaypoints,
          optional: true,
        ).map(Vec2.fromJson).toList();
    int? limit(String key) =>
        map.containsKey(key)
            ? jsonInteger(map, key, max: points.length - 1)
            : null;
    return Wire(
      id: jsonString(map, 'id', max: 128),
      from: WireEndpoint.fromJson(map['from']),
      to: WireEndpoint.fromJson(map['to']),
      waypoints: points,
      crossSectionMm2:
          map.containsKey('crossSectionMm2')
              ? jsonNumber(map, 'crossSectionMm2')
              : null,
      colorCode:
          map.containsKey('colorCode')
              ? jsonString(map, 'colorCode', max: ProjectLimits.maxWireColor)
              : null,
      wireClass:
          map.containsKey('wireClass')
              ? jsonString(map, 'wireClass', max: ProjectLimits.maxWireClass)
              : null,
      fromLeadLimit: limit('fromLeadLimit'),
      toLeadLimit: limit('toLeadLimit'),
    );
  }
}

enum WiringPriority { unset, singleLine, multiLine }

enum SheetType {
  multiLine(Msg.multiLineSchematic),
  singleLine(Msg.singleLineSchematic),
  cabinetLayout(Msg.cabinetLayout),
  form(Msg.form),
  billOfMaterials(Msg.billOfMaterials),
  nailboard(Msg.nailboard);

  const SheetType(this.title);
  final CoreText title;
  String get label => title.render();
}

/// An absent [key] means "unspecified" and takes [fallback]; null or an
/// unknown name is invalid data and is never silently defaulted.
SheetType jsonSheetType(
  Map<String, Object?> map,
  String key, {
  SheetType? fallback,
}) {
  final name = jsonString(map, key, fallback: fallback?.name, max: 40);
  for (final type in SheetType.values) {
    if (type.name == name) return type;
  }
  throw EcadException(Msg.unknownSheetType(name), code: 'invalid_schema');
}

extension ElectricalSheetType on SheetType {
  bool get electrical =>
      this == SheetType.multiLine || this == SheetType.singleLine;
}

class SheetProfile {
  const SheetProfile({
    required this.id,
    required this.name,
    required this.base,
    required this.analysed,
    this.graphicsOnly = false,
  });
  final String id, name;
  final SheetType base;
  final bool analysed, graphicsOnly;

  factory SheetProfile.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaSheetProfile,
      allowed: const {'id', 'name', 'base', 'analysed', 'graphicsOnly'},
    );
    return SheetProfile(
      id: jsonString(map, 'id', max: 128),
      name: jsonString(map, 'name'),
      base: jsonEnum(map, 'base', SheetType.values),
      analysed: jsonBool(map, 'analysed'),
      graphicsOnly: jsonBool(map, 'graphicsOnly', fallback: false),
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'base': base.name,
    'analysed': analysed,
    if (graphicsOnly) 'graphicsOnly': true,
  };
}

enum SheetNameSource { custom, firstSchematic, sheetType, pdfPage }

String defaultSheetName(SheetType type, [String? language]) => switch (type) {
  SheetType.multiLine => Msg.newSchematic,
  SheetType.singleLine => Msg.newSingleLineSchematic,
  SheetType.cabinetLayout => Msg.newCabinetLayout,
  SheetType.form => Msg.newForm,
  SheetType.nailboard => Msg.nailboard,
  SheetType.billOfMaterials => Msg.billOfMaterials,
}.render(language);

class Sheet {
  Sheet({
    required this.id,
    required this.name,
    this.locked = false,
    this.profileId = '',
    this.sectionId = '',
    this.nameSource = SheetNameSource.custom,
    required this.number,
    this.structure = const StructureContext.empty(),
    List<StructureArea> structureAreas = const [],
    this.documentCode = '',
    this.type = SheetType.multiLine,
    this.width = 1100,
    this.height = 780,
    FrameChoice? frame,
    bool? showFrame,
    Map<String, String> documentFields = const {},
    this.document,
    this.sourcePage,
    this.harnessId,
    this.lineSourceId,
    this.paperSizeMm = SizeMm.a3Landscape,
    this.mountingView,
    this.report,
    this.jumpStyle = JumpStyle.none,
    this.jumpWire = JumpWire.vertical,
    this.teeDot = TeeDot.normal,
    List<BlockInstance> blocks = const [],
    List<ConnectionCorner> corners = const [],
    List<ContinuationMarker> continuations = const [],
    List<Device> devices = const [],
    List<Wire> wires = const [],
    List<DrawingLayer> drawingLayers = const [],
    this.activeLayerId = '',
    List<DrawingElement> graphics = const [],
  }) : structureAreas = List.unmodifiable(structureAreas),
       frame = _sheetFrame(frame, showFrame),
       documentFields = Map.unmodifiable(documentFields),
       blocks = List.unmodifiable(blocks),
       corners = List.unmodifiable(corners),
       continuations = List.unmodifiable(continuations),
       devices = List.unmodifiable(devices),
       wires = List.unmodifiable(wires),
       drawingLayers = List.unmodifiable(drawingLayers),
       graphics = List.unmodifiable(graphics);
  final String id;
  final String name;
  final SheetNameSource nameSource;
  final bool locked;
  final String profileId;
  final String sectionId;

  Sheet _localized(String language) {
    if (nameSource == SheetNameSource.custom) return this;
    final label = switch (nameSource) {
      SheetNameSource.firstSchematic when type == SheetType.multiLine => Msg
          .firstSchematic
          .render(language),
      SheetNameSource.pdfPage when sourcePage != null => Msg.pdfPageName(
        sourcePage!,
      ).render(language),
      _ => defaultSheetName(type, language),
    };
    return name == label ? this : copyWith(name: label, nameSource: nameSource);
  }

  final String number;
  final StructureContext structure;
  final List<StructureArea> structureAreas;
  final String documentCode;
  final SheetType type;
  final double width;
  final double height;
  final FrameChoice frame;
  final Map<String, String> documentFields;
  bool get showFrame => frame.mode != FrameMode.none;
  final SheetDocument? document;
  final int? sourcePage;
  final String? harnessId;
  final String? lineSourceId;
  bool acceptsLineSource(Sheet source) =>
      type.electrical && source.type.electrical && type != source.type;

  final SizeMm paperSizeMm;
  final MountingView? mountingView;
  final BomTableSpec? report;
  final JumpStyle jumpStyle;
  final JumpWire jumpWire;
  final TeeDot teeDot;
  final List<BlockInstance> blocks;
  final List<ConnectionCorner> corners;
  ConnectionCorner? cornerById(String id) => findById(corners, id, (v) => v.id);
  final List<ContinuationMarker> continuations;
  ContinuationMarker? continuationById(String id) =>
      findById(continuations, id, (v) => v.id);
  final List<Device> devices;
  final List<Wire> wires;
  final List<DrawingElement> graphics;
  final List<DrawingLayer> drawingLayers;
  final String activeLayerId;
  late final Map<String, DrawingLayer> _layers = {
    for (final layer in drawingLayers) layer.id: layer,
  };

  DrawingLayer? drawingLayer(String id) => _layers[id];

  bool canEditLayer(String id) => id.isEmpty || _layers[id]?.editable == true;

  late final Set<String> protectedGraphics = Set.unmodifiable({
    for (final g in graphics)
      if (!canEditLayer(g.layerId)) g.id,
  });

  bool printsGraphic(DrawingElement g) {
    final layer = drawingLayer(g.layerId);
    return g.opacity > 0 && (layer == null || layer.visible && layer.printable);
  }

  Iterable<DrawingElement> visibleGraphics({
    bool printing = false,
    bool resolveStyles = true,
  }) sync* {
    final elements = printing ? graphics.where(printsGraphic) : graphics;
    if (drawingLayers.isEmpty) {
      yield* elements;
      return;
    }
    final grouped = <String, List<DrawingElement>>{};
    for (final g in elements) {
      (grouped[g.layerId] ??= []).add(g);
    }
    yield* grouped[''] ?? const [];
    for (final layer in drawingLayers) {
      if (!layer.visible) continue;
      for (final g in grouped[layer.id] ?? const <DrawingElement>[]) {
        yield resolveStyles ? layer.resolve(g) : g;
      }
    }
  }

  late final _poles = _groupedPins();

  Map<TerminalRef, List<TerminalRef>> _groupedPins() {
    if (type != SheetType.singleLine) return const {};
    final result = <TerminalRef, List<TerminalRef>>{};
    for (final d in devices) {
      if (d.mode != OccurrenceMode.wiring) continue;
      if (d.symbol case PortBlockSpec(:final ports)) {
        final groups = <(PortSide, double), List<TerminalRef>>{};
        for (final p in ports) {
          (groups[p.location] ??= []).add(
            TerminalRef(deviceId: d.id, portId: p.id),
          );
        }
        for (final group in groups.values) {
          if (group.length < 2) continue;
          final pins = List<TerminalRef>.unmodifiable(group);
          for (final pin in pins) {
            result[pin] = pins;
          }
        }
      }
    }
    return result;
  }

  List<TerminalRef>? groupedPins(WireEndpoint? pin) => _poles[pin];
  WireEndpoint wiringPoint(WireEndpoint pin) => groupedPins(pin)?.first ?? pin;

  Device? deviceById(String id) {
    for (final device in devices) {
      if (device.id == id) return device;
    }
    return null;
  }

  DrawingElement? graphicById(String id) {
    for (final graphic in graphics) {
      if (graphic.id == id) return graphic;
    }
    return null;
  }

  Sheet copyWith({
    String? id,
    String? name,
    SheetNameSource? nameSource,
    bool? locked,
    String? profileId,
    String? sectionId,
    String? number,
    StructureContext? structure,
    List<StructureArea>? structureAreas,
    String? documentCode,
    SheetType? type,
    double? width,
    double? height,
    bool? showFrame,
    FrameChoice? frame,
    Map<String, String>? documentFields,
    SheetDocument? document,
    Object? sourcePage = _unchangedSourcePage,
    Object? harnessId = unchanged,
    Object? lineSourceId = unchanged,
    SizeMm? paperSizeMm,
    Object? mountingView = unchanged,
    Object? report = unchanged,
    JumpStyle? jumpStyle,
    JumpWire? jumpWire,
    TeeDot? teeDot,
    List<BlockInstance>? blocks,
    List<ConnectionCorner>? corners,
    List<ContinuationMarker>? continuations,
    List<Device>? devices,
    List<Wire>? wires,
    List<DrawingElement>? graphics,
    List<DrawingLayer>? drawingLayers,
    String? activeLayerId,
  }) => Sheet(
    id: id ?? this.id,
    name: name ?? this.name,
    locked: locked ?? this.locked,
    profileId:
        profileId ?? (type == null || type == this.type ? this.profileId : ''),
    sectionId: sectionId ?? this.sectionId,
    nameSource:
        nameSource ?? (name == null ? this.nameSource : SheetNameSource.custom),
    number: number ?? this.number,
    structure: structure ?? this.structure,
    structureAreas: structureAreas ?? this.structureAreas,
    documentCode: documentCode ?? this.documentCode,
    type: type ?? this.type,
    width: width ?? this.width,
    height: height ?? this.height,
    frame:
        frame != null || showFrame == false
            ? _sheetFrame(frame, showFrame)
            : showFrame == true && !this.showFrame
            ? const FrameChoice.inherit()
            : this.frame,
    documentFields: documentFields ?? this.documentFields,
    document: document ?? this.document,
    sourcePage:
        identical(sourcePage, _unchangedSourcePage)
            ? this.sourcePage
            : sourcePage as int?,
    harnessId:
        identical(harnessId, unchanged) ? this.harnessId : harnessId as String?,
    lineSourceId:
        identical(lineSourceId, unchanged)
            ? this.lineSourceId
            : lineSourceId as String?,
    paperSizeMm: paperSizeMm ?? this.paperSizeMm,
    mountingView:
        identical(mountingView, unchanged)
            ? this.mountingView
            : mountingView as MountingView?,
    report:
        identical(report, unchanged) ? this.report : report as BomTableSpec?,
    jumpStyle: jumpStyle ?? this.jumpStyle,
    jumpWire: jumpWire ?? this.jumpWire,
    teeDot: teeDot ?? this.teeDot,
    blocks: blocks ?? this.blocks,
    corners: corners ?? this.corners,
    continuations: continuations ?? this.continuations,
    devices: devices ?? this.devices,
    wires: wires ?? this.wires,
    graphics: graphics ?? this.graphics,
    drawingLayers: drawingLayers ?? this.drawingLayers,
    activeLayerId: activeLayerId ?? this.activeLayerId,
  );

  bool sameContent(Sheet other, {bool includeFrameAndReport = true}) =>
      wires.length == other.wires.length &&
      devices.length == other.devices.length &&
      sameDrawingAndMetadata(
        other,
        includeFrameAndReport: includeFrameAndReport,
      ) &&
      _sameCircuit(other);

  bool sameCircuitAndMetadata(Sheet other) =>
      sameJson(_metadata(), other._metadata()) && _sameCircuit(other);

  bool _sameCircuit(Sheet other) =>
      sameSchematicBodies(other) &&
      _sameItems(wires, other.wires, (w) => w.toJson());

  bool sameSchematicBodies(Sheet other) =>
      _sameItems(devices, other.devices, (d) => d.toJson()) &&
      _sameItems(continuations, other.continuations, (m) => m.toJson()) &&
      _sameItems(corners, other.corners, (c) => c.toJson());

  bool sameDrawingAndMetadata(
    Sheet other, {
    bool allowBlockMotion = false,
    bool includeFrameAndReport = true,
  }) =>
      graphics.length == other.graphics.length &&
      activeLayerId == other.activeLayerId &&
      sameJson(
        _metadata(includeFrameAndReport: includeFrameAndReport),
        other._metadata(includeFrameAndReport: includeFrameAndReport),
      ) &&
      _sameItems(
        structureAreas,
        other.structureAreas,
        (area) => area.toJson(),
      ) &&
      _sameItems(drawingLayers, other.drawingLayers, (l) => l.toJson()) &&
      _sameItems(
        blocks,
        other.blocks,
        (b) => b.toJson(includeTransform: !allowBlockMotion),
      ) &&
      _sameItems(graphics, other.graphics, (g) => g.toJson());

  Map<String, Object?> _metadata({
    bool expand = true,
    bool includeFrameAndReport = true,
  }) => {
    'id': id,
    'name': name,
    if (locked) 'locked': true,
    if (profileId.isNotEmpty) 'profileId': profileId,
    if (sectionId.isNotEmpty) 'sectionId': sectionId,
    if (nameSource != SheetNameSource.custom) 'nameSource': nameSource.name,
    'number': number,
    if (!structure.isEmpty)
      'structure': expand ? structure.toJson() : structure,
    if (documentCode.isNotEmpty) 'documentCode': documentCode,
    'type': type.name,
    'width': width,
    'height': height,
    if (includeFrameAndReport) 'frame': expand ? frame.toJson() : frame,
    if (includeFrameAndReport) 'documentFields': documentFields,
    if (document != null) 'document': expand ? document!.toJson() : document,
    if (sourcePage != null) 'sourcePage': sourcePage,
    if (harnessId != null) 'harnessId': harnessId,
    if (lineSourceId != null) 'lineSourceId': lineSourceId,
    'paperSizeMm': expand ? paperSizeMm.toJson() : paperSizeMm,
    if (mountingView != null)
      'mountingView': expand ? mountingView!.toJson() : mountingView,
    if (includeFrameAndReport && report != null)
      'report': expand ? report!.toJson() : report,
    if (jumpStyle != JumpStyle.none) 'jumpStyle': jumpStyle.name,
    if (jumpWire != JumpWire.vertical) 'jumpWire': jumpWire.name,
    if (teeDot != TeeDot.normal) 'teeDot': teeDot.name,
  };

  Map<String, Object?> toJson({JsonRecords records = encodeRecords}) =>
      _json(records, nested: records);

  Map<String, Object?> _json(
    JsonRecords items, {
    JsonRecords nested = encodeRecords,
    bool expand = true,
  }) => {
    ..._metadata(expand: expand),
    if (structureAreas.isNotEmpty)
      'structureAreas': items(structureAreas, (area) => area.toJson()),
    if (blocks.isNotEmpty) 'blocks': items(blocks, (b) => b.toJson()),
    if (corners.isNotEmpty) 'corners': items(corners, (v) => v.toJson()),
    'continuations': items(continuations, (v) => v.toJson()),
    'devices': items(devices, (d) => d.toJson()),
    'wires': items(wires, (w) => w.toJson()),
    if (drawingLayers.isNotEmpty)
      'drawingLayers': items(drawingLayers, (l) => l.toJson()),
    if (activeLayerId.isNotEmpty) 'activeLayerId': activeLayerId,
    'graphics': items(graphics, (g) => g.toJson(records: nested)),
  };

  factory Sheet.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaSheet,
      allowed: const {
        'id',
        'name',
        'nameSource',
        'locked',
        'profileId',
        'sectionId',
        'number',
        'structure',
        'structureAreas',
        'documentCode',
        'type',
        'width',
        'height',
        'showFrame',
        'frame',
        'documentFields',
        'document',
        'sourcePage',
        'harnessId',
        'lineSourceId',
        'paperSizeMm',
        'mountingView',
        'report',
        'jumpStyle',
        'jumpWire',
        'teeDot',
        'blocks',
        'corners',
        'continuations',
        'devices',
        'wires',
        'graphics',
        'drawingLayers',
        'activeLayerId',
      },
    );
    final width = jsonNumber(map, 'width', fallback: 1100);
    final height = jsonNumber(map, 'height', fallback: 780);
    final sourcePage =
        map['sourcePage'] == null
            ? null
            : jsonInteger(map, 'sourcePage', max: ProjectLimits.maxSourcePage);
    if (width <= 0 || height <= 0) {
      throw const EcadException(
        Msg.sheetWidthAndHeightMustBePositive,
        code: 'invalid_geometry',
      );
    }
    if (sourcePage == 0) {
      throw const EcadException(
        Msg.sourcePageIsNumberedFrom1,
        code: 'invalid_metadata',
      );
    }
    return Sheet(
      id: jsonString(map, 'id', max: 128),
      name: jsonString(map, 'name', max: 200),
      locked: jsonBool(map, 'locked', fallback: false),
      profileId: jsonString(map, 'profileId', fallback: '', max: 128),
      sectionId: jsonString(map, 'sectionId', fallback: '', max: 128),
      nameSource:
          map.containsKey('nameSource')
              ? jsonEnum(map, 'nameSource', SheetNameSource.values)
              : SheetNameSource.custom,
      number: jsonString(map, 'number', max: 32),
      structure: StructureContext.fromJson(map['structure']),
      structureAreas:
          jsonList(
            map,
            'structureAreas',
            max: StructureArea.limit,
            optional: true,
          ).map(StructureArea.fromJson).toList(),
      documentCode: jsonString(map, 'documentCode', max: 64, fallback: ''),
      document:
          map.containsKey('document')
              ? SheetDocument.fromJson(map['document'])
              : null,
      type: jsonSheetType(map, 'type'),
      harnessId:
          map.containsKey('harnessId')
              ? jsonString(map, 'harnessId', max: 128)
              : null,
      lineSourceId:
          map.containsKey('lineSourceId')
              ? jsonString(map, 'lineSourceId', max: 128)
              : null,
      paperSizeMm: SizeMm.fromJson(map['paperSizeMm']),
      mountingView:
          map['mountingView'] == null
              ? null
              : MountingView.fromJson(map['mountingView']),
      report:
          map['report'] == null ? null : BomTableSpec.fromJson(map['report']),
      jumpStyle:
          map.containsKey('jumpStyle')
              ? jsonEnum(map, 'jumpStyle', JumpStyle.values)
              : JumpStyle.none,
      jumpWire:
          map.containsKey('jumpWire')
              ? jsonEnum(map, 'jumpWire', JumpWire.values)
              : JumpWire.vertical,
      teeDot:
          map.containsKey('teeDot')
              ? jsonEnum(map, 'teeDot', TeeDot.values)
              : TeeDot.normal,
      blocks:
          jsonList(
            map,
            'blocks',
            max: ProjectLimits.maxDevices,
            optional: true,
          ).map(BlockInstance.fromJson).toList(),
      corners:
          jsonList(
            map,
            'corners',
            max: ProjectLimits.maxDevices,
            optional: true,
          ).map(ConnectionCorner.fromJson).toList(),
      continuations:
          jsonList(
            map,
            'continuations',
            max: ProjectLimits.maxDevices,
          ).map(ContinuationMarker.fromJson).toList(),
      width: width,
      height: height,
      frame:
          map.containsKey('frame') ? FrameChoice.fromJson(map['frame']) : null,
      showFrame:
          map.containsKey('showFrame')
              ? jsonBool(map, 'showFrame', fallback: true)
              : null,
      documentFields:
          map.containsKey('documentFields')
              ? decodeDocumentFields(map['documentFields'])
              : const {},
      sourcePage: sourcePage,
      devices:
          jsonList(
            map,
            'devices',
            max: ProjectLimits.maxDevices,
          ).map(Device.fromJson).toList(),
      wires:
          jsonList(
            map,
            'wires',
            max: ProjectLimits.maxWires,
          ).map(Wire.fromJson).toList(),
      activeLayerId: jsonString(map, 'activeLayerId', max: 128, fallback: ''),
      drawingLayers:
          jsonList(
            map,
            'drawingLayers',
            max: DrawingLayer.maxLayers,
            optional: true,
          ).map(DrawingLayer.fromJson).toList(),
      graphics:
          jsonList(
            map,
            'graphics',
            max: ProjectLimits.maxGraphics,
            optional: true,
          ).map(DrawingElement.fromJson).toList(),
    );
  }
}

FrameChoice _sheetFrame(FrameChoice? frame, bool? showFrame) {
  if (frame != null && showFrame != null) {
    throw const EcadException(
      Msg.specifyFrameOrShowframeNotBoth,
      code: 'invalid_frame_choice',
    );
  }
  return frame ??
      (showFrame == false
          ? const FrameChoice.none()
          : const FrameChoice.inherit());
}

const _unchangedSourcePage = Object();

// Untouched objects can contain millions of path segments.
bool _sameItems<T>(List<T> a, List<T> b, Object Function(T) fields) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i]) && !sameJson(fields(a[i]), fields(b[i])))
      return false;
  }
  return true;
}

bool sameJson(Object? a, Object? b) {
  if (a == b) return true;
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((key) => b.containsKey(key) && sameJson(a[key], b[key]));
  }
  if (a is List && b is List && a.length == b.length) {
    for (var i = 0; i < a.length; i++) {
      if (!sameJson(a[i], b[i])) return false;
    }
    return true;
  }
  return false;
}

class SheetTemplate {
  SheetTemplate(this.content) {
    if (content.sheetTemplates.isNotEmpty ||
        content.pages.length != 1 ||
        content.pages.single.locked ||
        content.sections.isNotEmpty ||
        content.pages.single.sectionId.isNotEmpty) {
      throw const EcadException(
        Msg.invalidSheetTemplate,
        code: 'invalid_sheet_template',
      );
    }
  }

  final EcadProject content;
  String get id => content.id;
  String get name => content.name;
  Sheet get sheet => content.pages.single;

  factory SheetTemplate.fromJson(Object? value) {
    // Limit nesting before the project decoder descends into another template.
    if (value is Map && value.containsKey('sheetTemplates')) {
      throw const EcadException(
        Msg.invalidSheetTemplate,
        code: 'invalid_sheet_template',
      );
    }
    return SheetTemplate(EcadProject.fromJson(value));
  }

  Map<String, Object?> toJson() => content.toJson();
}

final class _ArticleList extends UnmodifiableListView<Article> {
  _ArticleList(List<Article> source) : super(List.of(source, growable: false));
}

class EcadProject {
  EcadProject({
    required this.id,
    required String name,
    this.automaticName = false,
    this.description = '',
    this.revision = 0,
    String? documentLanguage,
    List<FrameTemplate>? frameTemplates,
    this.defaultFrame = const FrameChoice.template(FrameTemplates.builtinId),
    Map<String, String> documentFields = const {},
    required List<Sheet> pages,
    List<SheetProfile> sheetProfiles = const [],
    List<CustomSymbol> customSymbols = const [],
    List<BlockDefinition> blockDefinitions = const [],
    List<SheetTemplate> sheetTemplates = const [],
    List<SheetSection> sections = const [],
    this.pageSeparator = '.',
    List<Article> articles = const [],
    List<Component> components = const [],
    this.propertyBook = const PropertyBook.empty(),
    this.designationProfile = const DesignationProfile.defaults(),
    this.referenceSettings = const ReferenceSettings(),
    this.wiringPriority = WiringPriority.unset,
    this.continuationFormat = defaultContinuationFormat,
    List<ContinuationLink> continuationLinks = const [],
    this.electricalLinks = const ElectricalLinks.empty(),
    this.wireNumbers,
    List<WireHarness> harnesses = const [],
    List<TerminalStrip> terminalStrips = const [],
    List<MountingLayout> mountingLayouts = const [],
  }) : drawingKey = Object(),
       documentLanguage = documentLanguage ?? Languages.current,
       name =
           automaticName
               ? Msg.newProject.render(
                 Languages.resolve(documentLanguage ?? Languages.current),
               )
               : name,
       frameTemplates = List.unmodifiable(
         frameTemplates ?? [FrameTemplates.builtin],
       ),
       documentFields = Map.unmodifiable(documentFields),
       harnesses = List.unmodifiable(harnesses),
       terminalStrips = List.unmodifiable(terminalStrips),
       articles = articles is _ArticleList ? articles : _ArticleList(articles),
       components = List.unmodifiable(components),
       continuationLinks = List.unmodifiable(continuationLinks),
       mountingLayouts = List.unmodifiable(mountingLayouts),
       sheetProfiles = List.unmodifiable(sheetProfiles),
       customSymbols = List.unmodifiable(customSymbols),
       blockDefinitions = List.unmodifiable(blockDefinitions),
       sheetTemplates = List.unmodifiable(sheetTemplates),
       sections = List.unmodifiable(sections),
       pages = List.unmodifiable(
         _documentPages(
           pages,
           documentLanguage ?? Languages.current,
           continuationFormat,
         ),
       );

  static Iterable<Sheet> _documentPages(
    List<Sheet> pages,
    String language,
    String format, {
    List<Sheet>? previous,
  }) sync* {
    for (final (index, current) in pages.indexed) {
      if (previous != null &&
          index < previous.length &&
          identical(previous[index], current)) {
        yield current;
        continue;
      }
      var page = current;
      if (format.isNotEmpty &&
          page.continuations.any((m) => m.referenceFormat == format)) {
        page = page.copyWith(
          continuations: [
            for (final m in page.continuations)
              m.referenceFormat == format ? m.copyWith(referenceFormat: '') : m,
          ],
        );
      }
      yield Languages.supported.contains(language)
          ? page._localized(language)
          : page;
    }
  }

  EcadProject.sheetRevision(
    EcadProject source,
    this.revision, {
    List<Sheet>? pages,
    Object? wireNumbers = unchanged,
    PropertyBook? propertyBook,
    List<Article>? articles,
    Map<String, String>? documentFields,
    ReferenceSettings? referenceSettings,
    List<Component>? components,
  }) : id = source.id,
       name = source.name,
       automaticName = source.automaticName,
       description = source.description,
       documentLanguage = source.documentLanguage,
       frameTemplates = source.frameTemplates,
       defaultFrame = source.defaultFrame,
       drawingKey =
           pages == null &&
                   referenceSettings == null &&
                   components == null &&
                   propertyBook == null &&
                   articles == null &&
                   (identical(wireNumbers, unchanged) ||
                       identical(wireNumbers, source.wireNumbers))
               ? source.drawingKey
               : Object(),
       documentFields =
           documentFields == null
               ? source.documentFields
               : Map.unmodifiable(documentFields),
       sections = source.sections,
       pageSeparator = source.pageSeparator,
       sheetProfiles = source.sheetProfiles,
       customSymbols = source.customSymbols,
       blockDefinitions = source.blockDefinitions,
       sheetTemplates = source.sheetTemplates,
       articles = articles == null ? source.articles : _ArticleList(articles),
       components =
           components == null
               ? source.components
               : List.unmodifiable(components),
       propertyBook = propertyBook ?? source.propertyBook,
       designationProfile = source.designationProfile,
       referenceSettings = referenceSettings ?? source.referenceSettings,
       wiringPriority = source.wiringPriority,
       continuationFormat = source.continuationFormat,
       continuationLinks = source.continuationLinks,
       electricalLinks = source.electricalLinks,
       wireNumbers =
           identical(wireNumbers, unchanged)
               ? source.wireNumbers
               : wireNumbers as WireNumberBook?,
       harnesses = source.harnesses,
       terminalStrips = source.terminalStrips,
       mountingLayouts = source.mountingLayouts,
       pages =
           pages == null
               ? source.pages
               : List.unmodifiable(
                 _documentPages(
                   pages,
                   source.documentLanguage,
                   source.continuationFormat,
                   previous: source.pages,
                 ),
               );

  // Only a revision or a shared title field can change without invalidating the drawings.
  final Object drawingKey;

  static const format = 'open-ecad';

  static const formatVersion = 6;
  final String id;
  final String name;
  final bool automaticName;
  final String description;
  final int revision;
  final String documentLanguage;
  final List<FrameTemplate> frameTemplates;
  final FrameChoice defaultFrame;
  final Map<String, String> documentFields;
  FrameTemplate? frameTemplateById(String id) =>
      findById(frameTemplates, id, (t) => t.id);
  final List<Sheet> pages;
  final List<SheetProfile> sheetProfiles;
  late final _profiles = {for (final p in sheetProfiles) p.id: p};
  SheetProfile? profileOf(Sheet page) =>
      _profiles[page.profileId.isEmpty ? page.type.name : page.profileId];
  bool analyses(Sheet page) =>
      page.type.electrical && (profileOf(page)?.analysed ?? true);

  Sheet lineSource(Sheet page) {
    final id = page.lineSourceId;
    if (id == null) {
      throw const EcadException(Msg.lineUnlinked, code: 'unlinked_view');
    }
    final source = sheetById(id);
    if (source == null || !page.acceptsLineSource(source)) {
      throw EcadException(
        Msg.lineInvalidSource(id),
        code: 'invalid_line_source',
      );
    }
    if (!analyses(source) || !analyses(page)) {
      throw const EcadException(Msg.lineNotAnalysed, code: 'not_analysed');
    }
    return source;
  }

  String typeLabel(Sheet page) => profileOf(page)?.name ?? page.type.label;

  final List<CustomSymbol> customSymbols;
  final List<BlockDefinition> blockDefinitions;
  final List<SheetTemplate> sheetTemplates;
  final List<SheetSection> sections;
  final String pageSeparator;
  final List<Article> articles;
  final List<Component> components;
  final WiringPriority wiringPriority;
  final String continuationFormat;
  final PropertyBook propertyBook;
  final DesignationProfile designationProfile;
  final ReferenceSettings referenceSettings;
  final List<ContinuationLink> continuationLinks;
  final ElectricalLinks electricalLinks;
  final WireNumberBook? wireNumbers;
  final List<WireHarness> harnesses;
  bool get hasRoutedHarnessMaterials =>
      mountingLayouts.isNotEmpty &&
      harnesses.any(
        (h) => h.branches.any(
          (b) =>
              b.useRoute &&
              b.parts.any((p) => p.kind.unit == QuantityUnit.metre),
        ),
      );
  WireHarness? harnessById(String id) => findById(harnesses, id, (h) => h.id);
  final List<TerminalStrip> terminalStrips;
  TerminalStrip? terminalStripById(String id) =>
      findById(terminalStrips, id, (s) => s.id);
  final List<MountingLayout> mountingLayouts;
  Article? articleById(String id) => findById(articles, id, (v) => v.id);
  Component? componentById(String id) => findById(components, id, (v) => v.id);
  ContinuationLink? continuationLinkById(String id) =>
      findById(continuationLinks, id, (v) => v.id);
  MountingLayout? mountingLayoutById(String id) =>
      findById(mountingLayouts, id, (v) => v.id);

  Sheet? sheetById(String id) {
    for (final page in pages) {
      if (page.id == id) return page;
    }
    return null;
  }

  EcadProject copyWith({
    String? id,
    String? name,
    String? description,
    int? revision,
    String? documentLanguage,
    List<FrameTemplate>? frameTemplates,
    FrameChoice? defaultFrame,
    Map<String, String>? documentFields,
    List<Sheet>? pages,
    List<SheetProfile>? sheetProfiles,
    List<CustomSymbol>? customSymbols,
    List<BlockDefinition>? blockDefinitions,
    List<SheetTemplate>? sheetTemplates,
    List<SheetSection>? sections,
    String? pageSeparator,
    List<Article>? articles,
    List<Component>? components,
    PropertyBook? propertyBook,
    DesignationProfile? designationProfile,
    ReferenceSettings? referenceSettings,
    WiringPriority? wiringPriority,
    String? continuationFormat,
    List<ContinuationLink>? continuationLinks,
    ElectricalLinks? electricalLinks,
    Object? wireNumbers = unchanged,
    List<WireHarness>? harnesses,
    List<TerminalStrip>? terminalStrips,
    List<MountingLayout>? mountingLayouts,
  }) => EcadProject(
    id: id ?? this.id,
    name: name ?? this.name,
    automaticName: name == null && automaticName,
    description: description ?? this.description,
    revision: revision ?? this.revision,
    documentLanguage: documentLanguage ?? this.documentLanguage,
    frameTemplates: frameTemplates ?? this.frameTemplates,
    defaultFrame: defaultFrame ?? this.defaultFrame,
    documentFields: documentFields ?? this.documentFields,
    pages: pages ?? this.pages,
    sheetProfiles: sheetProfiles ?? this.sheetProfiles,
    customSymbols: customSymbols ?? this.customSymbols,
    blockDefinitions: blockDefinitions ?? this.blockDefinitions,
    sheetTemplates: sheetTemplates ?? this.sheetTemplates,
    sections: sections ?? this.sections,
    pageSeparator: pageSeparator ?? this.pageSeparator,
    articles: articles ?? this.articles,
    components: components ?? this.components,
    propertyBook: propertyBook ?? this.propertyBook,
    designationProfile: designationProfile ?? this.designationProfile,
    referenceSettings: referenceSettings ?? this.referenceSettings,
    wiringPriority: wiringPriority ?? this.wiringPriority,
    continuationFormat: continuationFormat ?? this.continuationFormat,
    continuationLinks: continuationLinks ?? this.continuationLinks,
    electricalLinks: electricalLinks ?? this.electricalLinks,
    wireNumbers:
        identical(wireNumbers, unchanged)
            ? this.wireNumbers
            : wireNumbers as WireNumberBook?,
    harnesses: harnesses ?? this.harnesses,
    terminalStrips: terminalStrips ?? this.terminalStrips,
    mountingLayouts: mountingLayouts ?? this.mountingLayouts,
  );

  bool sameContent(EcadProject other) {
    if (identical(this, other)) return true;
    if (pages.length != other.pages.length) return false;
    for (var i = 0; i < pages.length; i++) {
      if (!identical(pages[i], other.pages[i]) &&
          !pages[i].sameContent(other.pages[i]))
        return false;
    }
    return sameJson(_metadata(), other._metadata()) &&
        (identical(wireNumbers, other.wireNumbers) ||
            wireNumbers?._sameContent(other.wireNumbers) == true) &&
        propertyBook.sameAs(other.propertyBook) &&
        pageSeparator == other.pageSeparator &&
        _sameItems(sections, other.sections, (s) => s.toJson()) &&
        _sameItems(sheetProfiles, other.sheetProfiles, (p) => p.toJson()) &&
        _sameItems(customSymbols, other.customSymbols, (v) => v.toJson()) &&
        _sameItems(
          blockDefinitions,
          other.blockDefinitions,
          (v) => v.toJson(),
        ) &&
        _sameItems(sheetTemplates, other.sheetTemplates, (t) => t.toJson()) &&
        _sameItems(frameTemplates, other.frameTemplates, (t) => t.toJson()) &&
        _sameItems(articles, other.articles, (a) => a.toJson()) &&
        _sameItems(components, other.components, (c) => c.toJson()) &&
        _sameItems(
          continuationLinks,
          other.continuationLinks,
          (l) => l.toJson(),
        ) &&
        _sameItems(
          electricalLinks.bridges,
          other.electricalLinks.bridges,
          (b) => b.toJson(),
        ) &&
        _sameItems(
          electricalLinks.pairs,
          other.electricalLinks.pairs,
          (p) => p.toJson(),
        ) &&
        _sameItems(harnesses, other.harnesses, (h) => h.toJson()) &&
        _sameItems(terminalStrips, other.terminalStrips, (s) => s.toJson()) &&
        _sameItems(mountingLayouts, other.mountingLayouts, (l) => l.toJson());
  }

  Map<String, Object?> _metadata() => {
    'format': format,
    'formatVersion': formatVersion,
    'id': id,
    'name': name,
    if (automaticName) 'automaticName': true,
    'description': description,
    'designationProfile': designationProfile.toJson(),
    if (referenceSettings.toJson() case final settings when settings.isNotEmpty)
      'referenceSettings': settings,
    if (wiringPriority != WiringPriority.unset)
      'wiringPriority': wiringPriority.name,
    if (continuationFormat != defaultContinuationFormat)
      'continuationFormat': continuationFormat,
    'documentLanguage': documentLanguage,
    'defaultFrame': defaultFrame.toJson(),
    'documentFields': documentFields,
  };

  Map<String, Object?> toJson({JsonRecords records = encodeRecords}) =>
      _json(records, nested: records);

  Map<String, Object?> _json(
    JsonRecords items, {
    JsonRecords nested = encodeRecords,
  }) => {
    ..._metadata(),
    'revision': revision,
    if (!propertyBook.isEmpty) 'propertyBook': propertyBook.toJson(),
    'frameTemplates': items(frameTemplates, (v) => v.toJson()),
    'articles': items(articles, (v) => v.toJson(records: nested)),
    'components': items(components, (v) => v.toJson()),
    'continuationLinks': items(continuationLinks, (v) => v.toJson()),
    if (!electricalLinks.isEmpty)
      'electricalLinks': electricalLinks.toJson(records: items),
    if (wireNumbers case final book?)
      'wireNumbers': book.toJson(records: items),
    if (harnesses.isNotEmpty) 'harnesses': items(harnesses, (h) => h.toJson()),
    if (terminalStrips.isNotEmpty)
      'terminalStrips': items(terminalStrips, (v) => v.toJson()),
    'mountingLayouts': items(mountingLayouts, (v) => v.toJson(records: nested)),
    if (sheetProfiles.isNotEmpty)
      'sheetProfiles': items(sheetProfiles, (s) => s.toJson()),
    if (customSymbols.isNotEmpty)
      'customSymbols': items(customSymbols, (v) => v.toJson()),
    if (blockDefinitions.isNotEmpty)
      'blockDefinitions': items(blockDefinitions, (v) => v.toJson()),
    if (sheetTemplates.isNotEmpty)
      'sheetTemplates': items(
        sheetTemplates,
        (s) => s.content.toJson(records: nested),
      ),
    if (sections.isNotEmpty) 'sections': items(sections, (s) => s.toJson()),
    if (pageSeparator != '.') 'pageSeparator': pageSeparator,
    'pages': items(pages, (p) => p.toJson(records: nested)),
  };

  /// Use ProjectEngine or requireValidProject to check reference integrity.
  factory EcadProject.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaProject,
      allowed: const {
        'format',
        'formatVersion',
        'id',
        'name',
        'automaticName',
        'description',
        'revision',
        'documentLanguage',
        'frameTemplates',
        'defaultFrame',
        'documentFields',
        'pages',
        'sheetProfiles',
        'customSymbols',
        'blockDefinitions',
        'sheetTemplates',
        'sections',
        'pageSeparator',
        'articles',
        'components',
        'propertyBook',
        'designationProfile',
        'referenceSettings',
        'wiringPriority',
        'continuationFormat',
        'continuationLinks',
        'electricalLinks',
        'wireNumbers',
        'harnesses',
        'terminalStrips',
        'mountingLayouts',
      },
    );
    final version = map['formatVersion'];
    if (map['format'] != format ||
        version is! int ||
        (version != formatVersion && version != 5 && version != 4)) {
      throw const EcadException(
        Msg.unsupportedProjectFormatOrFormatversion,
        code: 'unsupported_format',
      );
    }
    final revision = jsonInteger(
      map,
      'revision',
      fallback: 0,
      max: ProjectLimits.maxRevision,
    );
    final rawArticles = jsonList(
      map,
      'articles',
      max: ProjectLimits.maxArticles,
    );
    final rawComponents = jsonList(
      map,
      'components',
      max: ProjectLimits.maxComponents,
    );
    final rawLinks = jsonList(
      map,
      'continuationLinks',
      max: ProjectLimits.maxDevices,
    );
    final rawLayouts = jsonList(
      map,
      'mountingLayouts',
      max: ProjectLimits.maxPages,
    );
    var terminals = 0;
    var terminalRefs = 0;
    var placements = 0;
    for (final raw in rawComponents) {
      final component = jsonObject(raw, Msg.schemaComponent);
      if (component['electrical'] case final value?) {
        final electrical = jsonObject(value, Msg.schemaElectrical);
        terminals += jsonList(electrical, 'terminals', max: 256).length;
        for (final rawFunction in jsonList(electrical, 'functions', max: 64)) {
          terminalRefs +=
              jsonList(
                jsonObject(rawFunction, Msg.schemaFunction),
                'terminalIds',
                max: 256,
              ).length;
        }
        if (terminals > ProjectLimits.maxTerminals ||
            terminalRefs > ProjectLimits.maxTerminalReferences) {
          throw const EcadException(
            Msg.tooManyElectricalTerminalsOrReferences,
            code: 'limit_exceeded',
          );
        }
      }
    }
    for (final raw in rawLayouts) {
      final layout = jsonObject(raw, Msg.schemaMountingLayout);
      for (final key in [
        'placements',
        'rails',
        'keepoutsMm',
        'openings',
        'busbars',
        'ducts',
        'measures',
      ]) {
        placements +=
            jsonList(
              layout,
              key,
              max: ProjectLimits.maxDevices,
              optional: key != 'placements',
            ).length;
      }
      if (placements > ProjectLimits.maxDevices)
        throw const EcadException(
          Msg.tooManyMountingPlacements,
          code: 'limit_exceeded',
        );
    }
    var portCount = 0;
    var markerCount = 0;
    var cornerCount = 0;
    final rawPages = jsonList(map, 'pages', max: ProjectLimits.maxPages);
    var deviceCount = 0;
    var wireCount = 0;
    var graphicCount = 0;
    var segmentCount = 0;
    var imageChars = 0;
    // Enforce whole-project limits before allocating domain object collections.
    void countDocument(Object? raw) {
      final doc = jsonObject(raw, Msg.schemaSheetDocument);
      if (doc['data'] case final String data) {
        imageChars += data.length;
        if (imageChars > ProjectLimits.maxTotalImageBase64Chars) {
          throw const EcadException(
            Msg.projectExceedsPathOrImageLimits,
            code: 'limit_exceeded',
          );
        }
      }
    }

    for (final raw in rawArticles) {
      final article = jsonObject(raw, Msg.schemaArticle);
      for (final file in jsonList(
        article,
        'attachments',
        max: ArticleAttachments.maxFiles,
        optional: true,
      )) {
        countDocument(file);
      }
    }
    for (final raw in rawPages) {
      final page = jsonObject(raw, Msg.schemaSheet);
      if (page.containsKey('document')) countDocument(page['document']);
      cornerCount +=
          jsonList(
            page,
            'corners',
            max: ProjectLimits.maxDevices,
            optional: true,
          ).length;
      markerCount +=
          jsonList(page, 'continuations', max: ProjectLimits.maxDevices).length;
      for (final rawDevice in jsonList(
        page,
        'devices',
        max: ProjectLimits.maxDevices,
      )) {
        final symbol = jsonObject(
          jsonObject(rawDevice, Msg.schemaDevice)['symbol'],
          Msg.schemaSymbol,
        );
        if (symbol['type'] == 'block') {
          portCount += jsonList(symbol, 'ports', max: 256).length;
        } else if (symbol['type'] == 'terminal') {
          portCount += jsonList(symbol, 'sides', max: 4).length;
        } else {
          final bindings = jsonObject(symbol['bindings'], Msg.schemaBindings);
          if (bindings.length > 256)
            throw const EcadException(
              Msg.tooManySymbolBindings,
              code: 'limit_exceeded',
            );
          portCount += bindings.length;
        }
      }
      if (portCount > ProjectLimits.maxPorts ||
          markerCount > ProjectLimits.maxDevices ||
          cornerCount > ProjectLimits.maxDevices)
        throw const EcadException(
          Msg.tooManySymbolPortsOrContinuationMarkers,
          code: 'limit_exceeded',
        );
      deviceCount +=
          jsonList(page, 'devices', max: ProjectLimits.maxDevices).length;
      wireCount += jsonList(page, 'wires', max: ProjectLimits.maxWires).length;
      final graphics = jsonList(
        page,
        'graphics',
        max: ProjectLimits.maxGraphics,
        optional: true,
      );
      graphicCount += graphics.length;
      if (deviceCount > ProjectLimits.maxDevices ||
          wireCount > ProjectLimits.maxWires ||
          graphicCount > ProjectLimits.maxGraphics) {
        throw const EcadException(
          Msg.projectExceedsTheDeviceWireOrDrawing,
          code: 'limit_exceeded',
        );
      }
      for (final rawGraphic in graphics) {
        final graphic = jsonObject(rawGraphic, Msg.schemaDrawingElement);
        segmentCount +=
            jsonList(
              graphic,
              'path',
              max: ProjectLimits.maxPathSegments,
              optional: true,
            ).length;
        imageChars +=
            jsonString(
              graphic,
              'imageData',
              fallback: '',
              max: ProjectLimits.maxImageBase64Chars,
            ).length;
        if (segmentCount > ProjectLimits.maxTotalPathSegments ||
            imageChars > ProjectLimits.maxTotalImageBase64Chars) {
          throw const EcadException(
            Msg.projectExceedsThePathSegmentOrEmbedded,
            code: 'limit_exceeded',
          );
        }
      }
    }
    return EcadProject(
      id: jsonString(map, 'id', max: 128),
      name: jsonString(map, 'name', max: 200),
      automaticName: jsonBool(map, 'automaticName', fallback: false),
      description: jsonString(map, 'description', fallback: '', max: 8192),
      revision: revision,
      documentLanguage: jsonString(
        map,
        'documentLanguage',
        fallback: 'en',
        max: 8,
      ),
      frameTemplates:
          version < 6 && !map.containsKey('frameTemplates')
              ? null
              : jsonList(
                map,
                'frameTemplates',
                max: FrameLimits.templates,
              ).map(FrameTemplate.fromJson).toList(),
      defaultFrame:
          version < 6 && !map.containsKey('defaultFrame')
              ? const FrameChoice.template(FrameTemplates.builtinId)
              : FrameChoice.fromJson(map['defaultFrame']),
      documentFields:
          map.containsKey('documentFields')
              ? decodeDocumentFields(map['documentFields'])
              : const {},
      pages: rawPages.map(Sheet.fromJson).toList(),
      sheetProfiles:
          jsonList(
            map,
            'sheetProfiles',
            optional: true,
            max: ProjectLimits.maxPages,
          ).map(SheetProfile.fromJson).toList(),
      customSymbols:
          jsonList(
            map,
            'customSymbols',
            max: ProjectLimits.maxDevices,
            optional: true,
          ).map(CustomSymbol.fromJson).toList(),
      blockDefinitions:
          jsonList(
            map,
            'blockDefinitions',
            max: ProjectLimits.maxDevices,
            optional: true,
          ).map(BlockDefinition.fromJson).toList(),
      sheetTemplates:
          jsonList(
            map,
            'sheetTemplates',
            optional: true,
            max: ProjectLimits.maxPages,
          ).map(SheetTemplate.fromJson).toList(),
      sections:
          jsonList(
            map,
            'sections',
            max: ProjectLimits.maxPages,
            optional: true,
          ).map(SheetSection.fromJson).toList(),
      pageSeparator: jsonString(map, 'pageSeparator', max: 1, fallback: '.'),
      articles: rawArticles.map(Article.fromJson).toList(),
      components: rawComponents.map(Component.fromJson).toList(),
      propertyBook:
          map.containsKey('propertyBook')
              ? PropertyBook.fromJson(map['propertyBook'])
              : const PropertyBook.empty(),
      referenceSettings:
          map.containsKey('referenceSettings')
              ? ReferenceSettings.fromJson(map['referenceSettings'])
              : const ReferenceSettings(),
      designationProfile:
          map.containsKey('designationProfile')
              ? DesignationProfile.fromJson(map['designationProfile'])
              : const DesignationProfile.defaults(),
      wiringPriority:
          map.containsKey('wiringPriority')
              ? jsonEnum(map, 'wiringPriority', WiringPriority.values)
              : WiringPriority.unset,
      continuationFormat: jsonString(
        map,
        'continuationFormat',
        fallback: defaultContinuationFormat,
        max: 200,
      ),
      continuationLinks: rawLinks.map(ContinuationLink.fromJson).toList(),
      wireNumbers:
          map.containsKey('wireNumbers')
              ? WireNumberBook.fromJson(map['wireNumbers'])
              : null,
      electricalLinks:
          map.containsKey('electricalLinks')
              ? ElectricalLinks.fromJson(map['electricalLinks'])
              : const ElectricalLinks.empty(),
      harnesses:
          jsonList(
            map,
            'harnesses',
            max: ProjectLimits.maxComponents,
            optional: true,
          ).map(WireHarness.fromJson).toList(),
      terminalStrips:
          jsonList(
            map,
            'terminalStrips',
            max: ProjectLimits.maxComponents,
            optional: true,
          ).map(TerminalStrip.fromJson).toList(),
      mountingLayouts: rawLayouts.map(MountingLayout.fromJson).toList(),
    ).normalizeBlockNumbers();
  }
}

final _random = math.Random.secure();
int _idCounter = 0;

/// An opaque identifier suitable for offline projects; not a security token.
String newId(String prefix) {
  if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]{0,23}$').hasMatch(prefix)) {
    throw const EcadException(Msg.idPrefixMustContain124Simple);
  }
  final time = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final counter = (_idCounter++).toRadixString(36);
  final entropy =
      List.generate(
        3,
        (_) => _random.nextInt(1 << 30).toRadixString(36).padLeft(6, '0'),
      ).join();
  return '${prefix}_${time}_${counter}_$entropy';
}

Map<String, Object?> jsonObject(
  Object? value,
  CoreText context, {
  Set<String>? allowed,
}) {
  if (value is! Map || value.keys.any((Object? key) => key is! String)) {
    throw EcadException(Msg.objectExpected(context), code: 'invalid_schema');
  }
  final map = Map<String, Object?>.from(value);
  if (allowed != null) {
    final unknown = map.keys.where((key) => !allowed.contains(key)).toList();
    if (unknown.isNotEmpty) {
      throw EcadException(
        Msg.unknownFields(context, unknown.join(', ')),
        code: 'invalid_schema',
      );
    }
  }
  return map;
}

String jsonString(
  Map<String, Object?> map,
  String key, {
  String? fallback,
  int max = 200,
}) {
  final value = map.containsKey(key) ? map[key] : fallback;
  if (value is! String || value.length > max || value.contains('\u0000')) {
    throw EcadException(Msg.stringExpected(key, max), code: 'invalid_schema');
  }
  return value;
}

double jsonNumber(Map<String, Object?> map, String key, {double? fallback}) {
  final value = map.containsKey(key) ? map[key] : fallback;
  if (value is! num ||
      !value.isFinite ||
      value.abs() > ProjectLimits.maxCoordinate) {
    throw EcadException(
      Msg.numberExpected(key, ProjectLimits.maxCoordinate.toInt()),
      code: 'invalid_geometry',
    );
  }
  return value.toDouble();
}

bool jsonBool(Map<String, Object?> map, String key, {bool? fallback}) {
  final value = map.containsKey(key) ? map[key] : fallback;
  if (value is! bool) {
    throw EcadException(Msg.booleanExpected(key), code: 'invalid_schema');
  }
  return value;
}

int jsonInteger(
  Map<String, Object?> map,
  String key, {
  int? fallback,
  int max = ProjectLimits.maxRevision,
}) {
  final value = map.containsKey(key) ? map[key] : fallback;
  if (value is! int || value < 0 || value > max) {
    throw EcadException(Msg.integerExpected(key, max), code: 'invalid_schema');
  }
  return value;
}

List<Object?> jsonList(
  Map<String, Object?> map,
  String key, {
  required int max,
  bool optional = false,
}) {
  final value =
      !map.containsKey(key) && optional ? const <Object?>[] : map[key];
  if (value is! List || value.length > max) {
    throw EcadException(Msg.listExpected(key, max), code: 'limit_exceeded');
  }
  return List<Object?>.from(value);
}

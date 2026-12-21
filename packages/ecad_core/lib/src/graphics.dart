// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'model.dart';

part 'drawing_shapes.dart';
part 'drawing_grips.dart';
part 'drawing_arrows.dart';

/// Drawing geometry carries no inferred electrical connectivity.
enum DrawingKind { path, text, image }

enum PathVerb {
  moveTo('M', 1),
  lineTo('L', 1),
  cubicTo('C', 3),
  close('Z', 0);

  const PathVerb(this.code, this.pointCount);
  final String code;
  final int pointCount;
}

class PathSegment {
  PathSegment({required this.verb, List<Vec2> points = const []})
    : points = List.unmodifiable(points);

  final PathVerb verb;
  final List<Vec2> points;

  Map<String, Object?> toJson() => {
    'verb': verb.code,
    if (points.isNotEmpty) 'points': points.map((p) => p.toJson()).toList(),
  };

  factory PathSegment.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaPathSegment,
      allowed: const {'verb', 'points'},
    );
    final code = jsonString(map, 'verb', max: 1);
    final matches = PathVerb.values.where((verb) => verb.code == code);
    if (matches.isEmpty) {
      throw EcadException(Msg.unknownPathVerb(code), code: 'invalid_schema');
    }
    final verb = matches.first;
    final points =
        jsonList(
          map,
          'points',
          max: 3,
          optional: verb == PathVerb.close,
        ).map(Vec2.fromJson).toList();
    if (points.length != verb.pointCount) {
      throw EcadException(
        Msg.pathVerbRequiresPoints(verb.code, verb.pointCount),
        code: 'invalid_geometry',
      );
    }
    return PathSegment(verb: verb, points: points);
  }
}

const _unchanged = Object();

final class LineEnds {
  const LineEnds(this.from, this.to);
  final TerminalRef from, to;

  LineEnds? remap(Map<String, String> devices) {
    final a = devices[from.deviceId], b = devices[to.deviceId];
    if (a == null || b == null) return null;
    return LineEnds(
      TerminalRef(deviceId: a, portId: from.portId),
      TerminalRef(deviceId: b, portId: to.portId),
    );
  }

  Map<String, Object?> toJson() => {'from': from.toJson(), 'to': to.toJson()};

  factory LineEnds.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaLineEnds,
      allowed: const {'from', 'to'},
    );
    return LineEnds(
      TerminalRef.fromJson(map['from']),
      TerminalRef.fromJson(map['to']),
    );
  }
}

/// Native editable geometry in sheet units, with a top-left local origin.
/// Rotation is clockwise on screen around [position], not the bounds center.
/// Images contain raw base64 PNG bytes; references to external files or URLs
/// are deliberately absent from the portable document format.
class DrawingElement {
  DrawingElement({
    required this.id,
    required this.kind,
    required this.position,
    required this.width,
    required this.height,
    this.rotation = 0,
    this.layerId = '',
    this.geometry,
    this.lineEnds,
    this.cableId,
    Map<String, Vec2> cableAnchors = const {},
    List<PathSegment> path = const [],
    this.stroke,
    this.fill,
    this.strokeWidth = 1,
    this.lineCap = 0,
    this.lineJoin = 0,
    this.evenOdd = false,
    this.opacity = 1,
    List<double> dash = const [],
    this.text = '',
    this.fontSize = 12,
    this.bold = false,
    this.imageData = '',
  }) : cableAnchors = Map.unmodifiable(cableAnchors),
       path = geometry?.path ?? List.unmodifiable(path),
       dash = List.unmodifiable(dash);

  final String id;
  final DrawingKind kind;
  final Vec2 position;
  final double width;
  final double height;
  final double rotation;
  final String layerId;
  final DrawingGeometry? geometry;
  final LineEnds? lineEnds;
  final String? cableId;
  final Map<String, Vec2> cableAnchors;
  final List<PathSegment> path;
  final String? stroke;
  final String? fill;
  final double strokeWidth;
  final int lineCap;
  final int lineJoin;
  final bool evenOdd;
  final double opacity;
  final List<double> dash;
  final String text;
  final double fontSize;
  final bool bold;
  final String imageData;

  // Elements and their nested geometry are immutable. Reusing validation
  // avoids scanning every path or decoding embedded images on each edit.
  late final EcadException? _validationError = _drawingValidationError(this);

  // The PNG check reads only the payload, so copies that keep the same payload
  // string share it. Geometry and style of each copy are checked anew.
  _PngCheck? _png;
  _PngCheck get _pngCheck => _png ??= _PngCheck(imageData);

  DrawingElement copyWith({
    String? id,
    DrawingKind? kind,
    Vec2? position,
    double? width,
    double? height,
    double? rotation,
    String? layerId,
    DrawingGeometry? geometry,
    Object? lineEnds = _unchanged,
    Object? cableId = _unchanged,
    Map<String, Vec2>? cableAnchors,
    List<PathSegment>? path,
    Object? stroke = _unchanged,
    Object? fill = _unchanged,
    double? strokeWidth,
    int? lineCap,
    int? lineJoin,
    bool? evenOdd,
    double? opacity,
    List<double>? dash,
    String? text,
    double? fontSize,
    bool? bold,
    String? imageData,
  }) {
    final copy = DrawingElement(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      position: position ?? this.position,
      width: width ?? this.width,
      height: height ?? this.height,
      rotation: rotation ?? this.rotation,
      layerId: layerId ?? this.layerId,
      geometry: geometry ?? (path == null ? this.geometry : null),
      cableAnchors:
          cableAnchors ?? (cableId == null ? const {} : this.cableAnchors),
      cableId:
          identical(cableId, _unchanged) ? this.cableId : cableId as String?,
      lineEnds:
          identical(lineEnds, _unchanged)
              ? this.lineEnds
              : lineEnds as LineEnds?,
      path: path ?? this.path,
      stroke: identical(stroke, _unchanged) ? this.stroke : stroke as String?,
      fill: identical(fill, _unchanged) ? this.fill : fill as String?,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      lineCap: lineCap ?? this.lineCap,
      lineJoin: lineJoin ?? this.lineJoin,
      evenOdd: evenOdd ?? this.evenOdd,
      opacity: opacity ?? this.opacity,
      dash: dash ?? this.dash,
      text: text ?? this.text,
      fontSize: fontSize ?? this.fontSize,
      bold: bold ?? this.bold,
      imageData: imageData ?? this.imageData,
    );
    if (this.imageData.isNotEmpty &&
        identical(copy.imageData, this.imageData)) {
      copy._png = _pngCheck;
    }
    return copy;
  }

  Map<String, Object?> toJson({JsonRecords records = encodeRecords}) => {
    'id': id,
    'kind': kind.name,
    'position': position.toJson(),
    'width': width,
    'height': height,
    if (layerId.isNotEmpty) 'layerId': layerId,
    if (rotation != 0) 'rotation': rotation,
    if (cableAnchors.isNotEmpty)
      'cableAnchors': cableAnchors.map((key, p) => MapEntry(key, p.toJson())),
    if (cableId != null) 'cableId': cableId!,
    if (lineEnds != null) 'lineEnds': lineEnds!.toJson(),
    if (geometry != null)
      'geometry': geometry!.toJson(records: records)
    else if (kind == DrawingKind.path || path.isNotEmpty)
      'path': records(path, (v) => v.toJson()),
    if (stroke != null) 'stroke': stroke,
    if (fill != null) 'fill': fill,
    if (strokeWidth != 1) 'strokeWidth': strokeWidth,
    if (lineCap != 0) 'lineCap': lineCap,
    if (lineJoin != 0) 'lineJoin': lineJoin,
    if (evenOdd) 'evenOdd': evenOdd,
    if (opacity != 1) 'opacity': opacity,
    if (dash.isNotEmpty) 'dash': dash,
    if (kind == DrawingKind.text || text.isNotEmpty) 'text': text,
    if (fontSize != 12) 'fontSize': fontSize,
    if (bold) 'bold': bold,
    if (kind == DrawingKind.image || imageData.isNotEmpty)
      'imageData': imageData,
  };

  factory DrawingElement.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaDrawingElement,
      allowed: const {
        'id',
        'kind',
        'position',
        'width',
        'height',
        'rotation',
        'layerId',
        'geometry',
        'lineEnds',
        'cableId',
        'cableAnchors',
        'path',
        'stroke',
        'fill',
        'strokeWidth',
        'lineCap',
        'lineJoin',
        'evenOdd',
        'opacity',
        'dash',
        'text',
        'fontSize',
        'bold',
        'imageData',
      },
    );
    final kindName = jsonString(map, 'kind');
    final matches = DrawingKind.values.where((kind) => kind.name == kindName);
    if (matches.isEmpty) {
      throw EcadException(
        Msg.unknownDrawingKind(kindName),
        code: 'invalid_schema',
      );
    }
    String? color(String key) =>
        map[key] == null ? null : jsonString(map, key, max: 7);
    if (map.containsKey('geometry') && map.containsKey('path')) {
      throw const EcadException(
        Msg.drawingPayloadDoesNotMatchItsKind,
        code: 'invalid_schema',
      );
    }
    final element = DrawingElement(
      cableAnchors:
          map.containsKey('cableAnchors')
              ? jsonObject(
                map['cableAnchors'],
                Msg.cableCore,
              ).map((key, p) => MapEntry(key, Vec2.fromJson(p)))
              : const {},
      cableId:
          map.containsKey('cableId')
              ? jsonString(map, 'cableId', max: 128)
              : null,
      lineEnds:
          map.containsKey('lineEnds')
              ? LineEnds.fromJson(map['lineEnds'])
              : null,
      geometry:
          map['geometry'] == null
              ? null
              : DrawingGeometry.fromJson(map['geometry']),
      id: jsonString(map, 'id', max: 128),
      kind: matches.first,
      position: Vec2.fromJson(map['position']),
      width: jsonNumber(map, 'width'),
      height: jsonNumber(map, 'height'),
      rotation: jsonNumber(map, 'rotation', fallback: 0),
      layerId: jsonString(map, 'layerId', max: 128, fallback: ''),
      path:
          jsonList(
            map,
            'path',
            max: ProjectLimits.maxPathSegments,
            optional: true,
          ).map(PathSegment.fromJson).toList(),
      stroke: color('stroke'),
      fill: color('fill'),
      strokeWidth: jsonNumber(map, 'strokeWidth', fallback: 1),
      lineCap: jsonInteger(map, 'lineCap', fallback: 0, max: 2),
      lineJoin: jsonInteger(map, 'lineJoin', fallback: 0, max: 2),
      evenOdd: jsonBool(map, 'evenOdd', fallback: false),
      opacity: jsonNumber(map, 'opacity', fallback: 1),
      dash:
          jsonList(
            map,
            'dash',
            max: ProjectLimits.maxDashValues,
            optional: true,
          ).map((n) => jsonNumber({'dash': n}, 'dash')).toList(),
      text: jsonString(
        map,
        'text',
        fallback: '',
        max: ProjectLimits.maxDrawingText,
      ),
      fontSize: jsonNumber(map, 'fontSize', fallback: 12),
      bold: jsonBool(map, 'bold', fallback: false),
      imageData: jsonString(
        map,
        'imageData',
        fallback: '',
        max: ProjectLimits.maxImageBase64Chars,
      ),
    );
    requireValidDrawingElement(element);
    return element;
  }
}

/// Validates direct Dart construction as strictly as decoded drawing elements.
void requireValidDrawingElement(DrawingElement element) {
  final error = element._validationError;
  if (error != null) throw error;
}

final _colorPattern = RegExp(r'^#[0-9a-fA-F]{6}$');

EcadException? _drawingValidationError(DrawingElement element) {
  EcadException error(CoreText message, [String code = 'invalid_geometry']) =>
      EcadException(message, code: code);
  bool bounded(double n) =>
      n.isFinite && n.abs() <= ProjectLimits.maxCoordinate;
  bool point(Vec2 p) => bounded(p.x) && bounded(p.y);
  if (element.cableAnchors.isNotEmpty &&
      (element.cableId == null ||
          element.cableAnchors.length > CableSpec.maxCores + 1 ||
          element.cableAnchors.entries.any(
            (e) => !point(e.value) || !ProjectLimits.identifier.hasMatch(e.key),
          ))) {
    return error(Msg.cableLineInvalid, 'invalid_cable_line');
  }
  if (element.cableId != null &&
      (element.geometry?.shape != DrawingShape.line ||
          element.kind != DrawingKind.path ||
          element.lineEnds != null)) {
    return error(Msg.cableLineInvalid, 'invalid_cable_line');
  }
  if (element.lineEnds case final ends?) {
    if (element.kind != DrawingKind.path ||
        ends.from == ends.to ||
        [ends.from, ends.to].any(
          (end) =>
              !ProjectLimits.identifier.hasMatch(end.deviceId) ||
              !ProjectLimits.identifier.hasMatch(end.portId),
        )) {
      return error(Msg.invalidLineEnds, 'invalid_line_ends');
    }
  }
  if (!point(element.position) ||
      !bounded(element.rotation) ||
      !bounded(element.width) ||
      !bounded(element.height) ||
      element.width < 0 ||
      element.height < 0 ||
      (element.kind != DrawingKind.path &&
          (element.width == 0 || element.height == 0))) {
    return error(Msg.drawingPositionRotationOrBoundsAreInvalid);
  }
  if (!bounded(element.strokeWidth) ||
      element.strokeWidth < 0 ||
      !element.opacity.isFinite ||
      element.opacity < 0 ||
      element.opacity > 1 ||
      !bounded(element.fontSize) ||
      element.fontSize <= 0) {
    return error(Msg.drawingStrokeWidthOpacityOrFontSize);
  }
  if (element.lineCap < 0 ||
      element.lineCap > 2 ||
      element.lineJoin < 0 ||
      element.lineJoin > 2) {
    return error(Msg.drawingLineCapAndJoinMustBe, 'invalid_schema');
  }
  if ((element.stroke != null && !_colorPattern.hasMatch(element.stroke!)) ||
      (element.fill != null && !_colorPattern.hasMatch(element.fill!))) {
    return error(Msg.drawingColorsMustBeRrggbbOrNull, 'invalid_schema');
  }
  if (element.dash.length > ProjectLimits.maxDashValues ||
      element.dash.any((n) => !bounded(n) || n < 0) ||
      (element.dash.isNotEmpty && !element.dash.any((n) => n > 0))) {
    return error(Msg.drawingDashPatternMustContainBoundedNonnegative);
  }
  if (element.text.length > ProjectLimits.maxDrawingText ||
      element.text.contains('\u0000')) {
    return error(Msg.drawingTextExceedsTheFormatLimits, 'invalid_schema');
  }
  if (element.path.length > ProjectLimits.maxPathSegments) {
    return error(Msg.drawingPathExceedsTheSegmentLimit, 'limit_exceeded');
  }
  if (element.kind != DrawingKind.path && element.path.isNotEmpty ||
      element.kind != DrawingKind.text && element.text.isNotEmpty ||
      element.kind != DrawingKind.image && element.imageData.isNotEmpty) {
    return error(Msg.drawingPayloadDoesNotMatchItsKind, 'invalid_schema');
  }
  if (element.kind == DrawingKind.path) {
    if (element.path.isEmpty) return error(Msg.drawingPathMustNotBeEmpty);
    var hasSubpath = false;
    for (final segment in element.path) {
      if (segment.points.length != segment.verb.pointCount ||
          segment.points.any((p) => !point(p))) {
        return error(Msg.drawingPathContainsInvalidPointsOrVerb);
      }
      if (segment.verb == PathVerb.moveTo) {
        hasSubpath = true;
      } else if (!hasSubpath) {
        return error(Msg.drawingPathMustBeginEachSubpathWith);
      }
    }
  }
  if (element.kind == DrawingKind.image) return element._pngCheck.error;
  return null;
}

class _PngCheck {
  _PngCheck(this._data);
  final String _data;
  late final EcadException? error = _pngValidationError(_data);
}

EcadException? _pngValidationError(String data) {
  try {
    validatedPngBytes(data);
    return null;
  } on EcadException catch (error) {
    return error;
  }
}

Uint8List validatedPngBytes(String data) {
  const invalid = EcadException(
    Msg.imageDataMustBeRawBase64Containing,
    code: 'invalid_image',
  );
  if (data.length > ProjectLimits.maxImageBase64Chars) {
    throw const EcadException(
      Msg.embeddedImageExceedsTheByteLimit,
      code: 'limit_exceeded',
    );
  }
  // Reject data URLs, URL-safe encoding and whitespace. Portable files contain
  // canonical base64 only, so no renderer can interpret a remote reference.
  if (data.isEmpty ||
      data.length % 4 != 0 ||
      !RegExp(r'^[A-Za-z0-9+/]*={0,2}$').hasMatch(data)) {
    throw invalid;
  }
  Uint8List bytes;
  try {
    bytes = base64Decode(data);
  } on FormatException {
    throw invalid;
  }
  if (bytes.length > ProjectLimits.maxImageBytes) {
    throw const EcadException(
      Msg.embeddedImageExceedsTheByteLimit,
      code: 'limit_exceeded',
    );
  }
  const signature = [137, 80, 78, 71, 13, 10, 26, 10];
  if (bytes.length < 33) throw invalid;
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) throw invalid;
  }
  final header = ByteData.sublistView(bytes);
  if (header.getUint32(8) != 13 ||
      bytes[12] != 73 ||
      bytes[13] != 72 ||
      bytes[14] != 68 ||
      bytes[15] != 82) {
    throw invalid;
  }
  final width = header.getUint32(16);
  final height = header.getUint32(20);
  if (width == 0 ||
      height == 0 ||
      width > ProjectLimits.maxImageDimension ||
      height > ProjectLimits.maxImageDimension ||
      width * height > ProjectLimits.maxImagePixels) {
    throw invalid;
  }
  return bytes;
}

class DrawingLayer {
  const DrawingLayer({
    required this.id,
    required this.name,
    this.visible = true,
    this.locked = false,
    this.printable = true,
    this.colour,
    this.lineWidth,
    this.pattern,
    this.bold = false,
  });

  static const maxLayers = 256;
  final String id, name;
  final bool visible, locked, printable, bold;
  final String? colour;
  final double? lineWidth;
  final StrokePattern? pattern;

  bool get editable => visible && !locked;
  bool get valid =>
      ProjectLimits.identifier.hasMatch(id) &&
      name.trim().isNotEmpty &&
      name.length <= 100 &&
      !name.contains('\u0000') &&
      (colour == null || _colorPattern.hasMatch(colour!)) &&
      (lineWidth == null || lineWidth! > 0 && lineWidth! <= 100);

  DrawingElement resolve(DrawingElement g) {
    if (g.kind == DrawingKind.image) return g;
    if (g.kind == DrawingKind.text) {
      return g.copyWith(fill: colour ?? g.fill, bold: bold || g.bold);
    }
    return g.copyWith(
      stroke: g.stroke == null ? null : colour ?? g.stroke,
      bold: bold || g.bold,
      strokeWidth: lineWidth,
      dash: pattern?.dash,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    if (!visible) 'visible': false,
    if (locked) 'locked': true,
    if (!printable) 'printable': false,
    if (colour != null) 'colour': colour,
    if (lineWidth != null) 'lineWidth': lineWidth,
    if (pattern != null) 'pattern': pattern!.name,
    if (bold) 'bold': true,
  };

  factory DrawingLayer.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.invalidDrawingLayer,
      allowed: const {
        'id',
        'name',
        'visible',
        'locked',
        'printable',
        'colour',
        'lineWidth',
        'pattern',
        'bold',
      },
    );
    final layer = DrawingLayer(
      id: jsonString(map, 'id', max: 128),
      name: jsonString(map, 'name', max: 100),
      visible: jsonBool(map, 'visible', fallback: true),
      locked: jsonBool(map, 'locked', fallback: false),
      printable: jsonBool(map, 'printable', fallback: true),
      colour:
          map.containsKey('colour') ? jsonString(map, 'colour', max: 7) : null,
      lineWidth:
          map.containsKey('lineWidth') ? jsonNumber(map, 'lineWidth') : null,
      pattern:
          map.containsKey('pattern')
              ? jsonEnum(map, 'pattern', StrokePattern.values)
              : null,
      bold: jsonBool(map, 'bold', fallback: false),
    );
    if (!layer.valid)
      throw const EcadException(Msg.invalidDrawingLayer, code: 'invalid_layer');
    return layer;
  }
}

enum StrokePattern {
  solid([]),
  dashed([8, 4]),
  dotted([1, 3]),
  dashDot([10, 4, 1, 4]);

  const StrokePattern(this.dash);
  final List<double> dash;
}

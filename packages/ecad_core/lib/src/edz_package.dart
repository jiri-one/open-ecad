// SPDX-License-Identifier: GPL-3.0-or-later
part of '../edz_import.dart';

typedef _Json = Map<String, Object?>;
typedef EdzPoint = ({double x, double y});
typedef EdzVector = ({double x, double y, double z});

List<T> _list<T>(Object? value, T Function(_Json) decode) =>
    List.unmodifiable((value as List<Object?>).cast<_Json>().map(decode));

List<String> _paths(Object? value) =>
    List.unmodifiable((value as List<Object?>).cast<String>());

double _number(Object? v) {
  final n = (v as num).toDouble();
  if (!n.isFinite) throw const FormatException();
  return n;
}

EdzPoint _point(Object? value) {
  final p = value as _Json;
  return (x: _number(p['x']), y: _number(p['y']));
}

EdzVector? _vector(Object? value) => switch (value) {
  null => null,
  [final x, final y, final z] => (x: _number(x), y: _number(y), z: _number(z)),
  _ => throw const FormatException(),
};

final class EdzPackage {
  EdzPackage._(_Json json)
    : version = json['version'] as int,
      parts = _list(json['parts'], EdzPart._),
      pictures = _list(json['pictures'], EdzPicture._),
      macros = _list(json['macros'], EdzMacro._),
      missingAssets = _paths(json['missingAssets']);

  final int version;
  final List<EdzPart> parts;
  final List<EdzPicture> pictures;
  final List<EdzMacro> macros;
  final List<String> missingAssets;
}

final class EdzPart {
  EdzPart._(_Json json)
    : number = json['number'] as String,
      variant = json['variant'] as String,
      manufacturer = json['manufacturer'] as String,
      orderNumber = json['orderNumber'] as String,
      typeNumber = json['typeNumber'] as String,
      descriptions = Map<String, String>.unmodifiable(
        json['descriptions'] as _Json,
      ),
      widthMm = _number(json['widthMm']),
      heightMm = _number(json['heightMm']),
      depthMm = _number(json['depthMm']),
      connections = _list(json['connections'], EdzConnection._),
      pictures = _paths(json['pictures']),
      macros = _paths(json['macros']);

  final String number, variant, manufacturer, orderNumber, typeNumber;
  final Map<String, String> descriptions;
  final double widthMm, heightMm, depthMm;
  final List<EdzConnection> connections;
  final List<String> pictures, macros;
}

final class EdzConnection {
  EdzConnection._(_Json json)
    : name = json['name'] as String,
      position = _vector(json['position']),
      direction = _vector(json['direction']);

  final String name;
  final EdzVector? position, direction;
}

final class EdzPicture {
  EdzPicture._(_Json json)
    : path = json['path'] as String,
      bytes = base64Decode(json['dataBase64'] as String).asUnmodifiableView();

  final String path;
  final Uint8List bytes;
}

final class EdzMacro {
  EdzMacro._(_Json json)
    : path = json['path'] as String,
      name = json['name'] as String,
      variants = _list(json['variants'], EdzVariant._);

  final String path, name;
  final List<EdzVariant> variants;
}

final class EdzVariant {
  EdzVariant._(_Json json)
    : functionType = json['functionType'] as int,
      id = json['id'] as int,
      description = json['description'] as String,
      unresolved = json['unresolved'] as int,
      primitives = _list(json['primitives'], EdzPrimitive._);

  final int functionType, id, unresolved;
  final String description;
  final List<EdzPrimitive> primitives;
}

sealed class EdzPrimitive {
  EdzPrimitive();

  factory EdzPrimitive._(_Json json) => switch (json['kind']) {
    'line' => EdzLine._(json),
    'arc' => EdzArc._(json),
    'text' => EdzText._(json),
    'connection' => EdzPin._(json),
    _ => throw const FormatException(),
  };
}

final class EdzLine extends EdzPrimitive {
  EdzLine._(_Json json) : from = _point(json['from']), to = _point(json['to']);
  final EdzPoint from, to;
}

final class EdzArc extends EdzPrimitive {
  EdzArc._(_Json json)
    : center = _point(json['center']),
      axisX = _point(json['axisX']),
      axisY = _point(json['axisY']),
      start = _number(json['start']),
      sweep = _number(json['sweep']);

  final EdzPoint center, axisX, axisY;
  final double start, sweep;
}

final class EdzText extends EdzPrimitive {
  EdzText._(_Json json)
    : at = _point(json['at']),
      text = json['text'] as String,
      size = _number(json['size']),
      angle = _number(json['angle']),
      alignment = json['alignment'] as int;

  final EdzPoint at;
  final String text;
  final double size, angle;
  final int alignment;
}

enum EdzLabelSide { left, right, above, below }

final class EdzPin extends EdzPrimitive {
  EdzPin._(_Json json)
    : at = _point(json['at']),
      name = json['name'] as String,
      labelSide = switch (json['labelSide']) {
        null => null,
        final String side => EdzLabelSide.values.byName(side),
        _ => throw const FormatException(),
      };

  final EdzPoint at;
  final String name;
  final EdzLabelSide? labelSide;
}

// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
import 'model.dart';
export 'report_template.dart';
export 'article_composition.dart';
export 'article_price.dart';
export 'cabinet.dart';
export 'mechanics.dart';
export 'cable.dart';

const unchanged = Object();

enum QuantityUnit { piece, metre }

enum ComponentKind { physical, material }

enum ComponentUsage { installed, spare }

enum ProcurementSource { purchase, available, included }

enum OccurrenceMode { wiring, reference }

enum ReferenceOrder { drawing, definition, number }

class ReferenceSettings {
  const ReferenceSettings({
    this.order = ReferenceOrder.drawing,
    this.firstOnly = false,
    this.includeDrafts = true,
    this.showReferences = true,
    this.automaticContactImages = false,
  });
  final ReferenceOrder order;
  final bool firstOnly;
  final bool includeDrafts;
  final bool showReferences;
  final bool automaticContactImages;

  Map<String, Object?> toJson() => {
    if (order != ReferenceOrder.drawing) 'order': order.name,
    if (firstOnly) 'firstOnly': true,
    if (!includeDrafts) 'includeDrafts': false,
    if (!showReferences) 'showReferences': false,
    if (automaticContactImages) 'automaticContactImages': true,
  };

  factory ReferenceSettings.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaReferenceSettings,
      allowed: const {
        'order',
        'firstOnly',
        'includeDrafts',
        'showReferences',
        'automaticContactImages',
      },
    );
    return ReferenceSettings(
      order:
          map.containsKey('order')
              ? jsonEnum(map, 'order', ReferenceOrder.values)
              : ReferenceOrder.drawing,
      firstOnly: jsonBool(map, 'firstOnly', fallback: false),
      includeDrafts: jsonBool(map, 'includeDrafts', fallback: true),
      showReferences: jsonBool(map, 'showReferences', fallback: true),
      automaticContactImages: jsonBool(
        map,
        'automaticContactImages',
        fallback: false,
      ),
    );
  }
}

bool? _optionalBool(Map<String, Object?> map, String field) =>
    map.containsKey(field) ? jsonBool(map, field) : null;

enum PortSide { left, right, top, bottom }

class SymbolTransform {
  const SymbolTransform({
    this.origin = Vec2.zero,
    this.rotation = 0,
    this.mirrored = false,
  });

  final Vec2 origin;
  final double rotation;
  final bool mirrored;

  Vec2 _reflect(Vec2 v) => mirrored && v.x != 0 ? Vec2(-v.x, v.y) : v;
  Vec2 vector(Vec2 local) => _reflect(local).rotated(rotation);
  Vec2 inverseVector(Vec2 world) => _reflect(world.rotated(-rotation));
  Vec2 toWorld(Vec2 local) => origin + vector(local);
  Vec2 toLocal(Vec2 world) => inverseVector(world - origin);

  static const sides = [
    PortSide.top,
    PortSide.right,
    PortSide.bottom,
    PortSide.left,
  ];
  PortSide side(PortSide local) {
    final index = sides.indexOf(local);
    return sides[((mirrored ? -index : index) + rotation ~/ 90) % 4];
  }

  PortSide localSide(PortSide world) {
    final index = sides.indexOf(world) - rotation ~/ 90;
    return sides[(mirrored ? -index : index) % 4];
  }

  double angle(double local) => (rotation + (mirrored ? -local : local)) % 360;
  Device transformDevice(Device device) => device.copyWith(
    position: toWorld(device.position),
    rotation: angle(device.rotation),
    mirrored: mirrored != device.mirrored,
  );
}

enum ContinuationGlyph { arrow, earth, potential }

enum BomReportKind {
  articles,
  components,
  breakdown,
  purchase,
  wiring,
  terminals,
  connectionPoints,
  potentials,
  labels,
  mountingMaterials,
  cables,
  cableCores,
  harnesses,
  harnessBranches,
  harnessParts;

  static const harnessReports = {harnesses, harnessBranches, harnessParts};

  static const wiringReports = [
    wiring,
    terminals,
    connectionPoints,
    potentials,
    labels,
    mountingMaterials,
    cables,
    cableCores,
    ...harnessReports,
  ];

  static BomReportKind parseWiringReport(Object? value) {
    for (final kind in wiringReports) {
      if (kind.name == value) return kind;
    }
    throw const EcadException(Msg.invalidReportKind, code: 'invalid_schema');
  }
}

T jsonEnum<T extends Enum>(
  Map<String, Object?> map,
  String key,
  List<T> values,
) {
  final name = jsonString(map, key);
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw EcadException(Msg.unknownValue(key, name), code: 'invalid_schema');
}

class Quantity {
  const Quantity({required this.unit, required this.baseUnits});
  const Quantity.pieces(int? amount)
    : unit = QuantityUnit.piece,
      baseUnits = amount;
  const Quantity.millimetres(int? amount)
    : unit = QuantityUnit.metre,
      baseUnits = amount;
  final QuantityUnit unit;
  final int? baseUnits;
  static const maxBaseUnits = 100000000000;

  String? get amount {
    final n = baseUnits;
    if (n == null) return null;
    if (n < 0 || n > maxBaseUnits) {
      throw const EcadException(
        Msg.quantityIsOutsideTheSupportedRange,
        code: 'invalid_quantity',
      );
    }
    return formatBaseUnits(unit, n);
  }

  static String formatBaseUnits(QuantityUnit unit, int n) {
    if (n < 0 || n > ProjectLimits.maxRevision) {
      throw const EcadException(
        Msg.quantityTotalIsOutsideTheExactInteger,
        code: 'invalid_quantity',
      );
    }
    if (unit == QuantityUnit.piece) return '$n';
    final fraction = (n % 1000)
        .toString()
        .padLeft(3, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '${n ~/ 1000}${fraction.isEmpty ? '' : '.$fraction'}';
  }

  factory Quantity.parse(QuantityUnit unit, String? amount) {
    if (amount == null) return Quantity(unit: unit, baseUnits: null);
    final pattern =
        unit == QuantityUnit.piece
            ? r'^[0-9]{1,12}$'
            : r'^[0-9]{1,12}(\.[0-9]{1,3})?$';
    if (!RegExp(pattern).hasMatch(amount)) {
      throw const EcadException(
        Msg.quantityMustBeAPositiveDecimalString,
        code: 'invalid_quantity',
      );
    }
    final parts = amount.split('.');
    final n =
        unit == QuantityUnit.piece
            ? int.parse(parts[0])
            : int.parse(parts[0]) * 1000 +
                int.parse(parts.length == 1 ? '0' : parts[1].padRight(3, '0'));
    if (n <= 0 || n > maxBaseUnits) {
      throw const EcadException(
        Msg.quantityIsOutsideTheSupportedRange,
        code: 'invalid_quantity',
      );
    }
    return Quantity(unit: unit, baseUnits: n);
  }

  Quantity copyWith({QuantityUnit? unit, Object? baseUnits = unchanged}) =>
      Quantity(
        unit: unit ?? this.unit,
        baseUnits:
            identical(baseUnits, unchanged)
                ? this.baseUnits
                : baseUnits as int?,
      );
  Map<String, Object?> toJson() => {'unit': unit.name, 'amount': amount};
  factory Quantity.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaQuantity,
      allowed: const {'unit', 'amount'},
    );
    if (!map.containsKey('amount') ||
        (map['amount'] != null && map['amount'] is! String)) {
      throw const EcadException(
        Msg.quantityAmountMustBeAStringOr,
        code: 'invalid_schema',
      );
    }
    return Quantity.parse(
      jsonEnum(map, 'unit', QuantityUnit.values),
      map['amount'] as String?,
    );
  }
}

sealed class SymbolSpec {
  const SymbolSpec();
  Map<String, Object?> toJson();
  factory SymbolSpec.fromJson(Object? value) {
    final map = jsonObject(value, Msg.schemaSymbol);
    return switch (jsonString(map, 'type')) {
      'builtin' => BuiltinSymbolSpec.fromJson(value),
      'block' => PortBlockSpec.fromJson(value),
      'terminal' => TerminalSymbolSpec.fromJson(value),
      _ =>
        throw const EcadException(
          Msg.unknownSymbolType,
          code: 'invalid_schema',
        ),
    };
  }
}

class DimensionsMm {
  const DimensionsMm({this.width, this.height, this.depth});
  final double? width;
  final double? height;
  final double? depth;
  DimensionsMm copyWith({
    Object? width = unchanged,
    Object? height = unchanged,
    Object? depth = unchanged,
  }) => DimensionsMm(
    width: identical(width, unchanged) ? this.width : width as double?,
    height: identical(height, unchanged) ? this.height : height as double?,
    depth: identical(depth, unchanged) ? this.depth : depth as double?,
  );
  Map<String, Object?> toJson() => {
    if (width != null) 'width': width,
    if (height != null) 'height': height,
    if (depth != null) 'depth': depth,
  };
  factory DimensionsMm.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaDimensionsMm,
      allowed: const {'width', 'height', 'depth'},
    );
    return DimensionsMm(
      width: map['width'] == null ? null : jsonNumber(map, 'width'),
      height: map['height'] == null ? null : jsonNumber(map, 'height'),
      depth: map['depth'] == null ? null : jsonNumber(map, 'depth'),
    );
  }
}

class SizeMm {
  const SizeMm({required this.width, required this.height});
  final double width;
  final double height;
  SizeMm copyWith({double? width, double? height}) =>
      SizeMm(width: width ?? this.width, height: height ?? this.height);
  Map<String, Object?> toJson() => {'width': width, 'height': height};
  factory SizeMm.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaSizeMm,
      allowed: const {'width', 'height'},
    );
    return SizeMm(
      width: jsonNumber(map, 'width'),
      height: jsonNumber(map, 'height'),
    );
  }
  static const a3Landscape = SizeMm(width: 420, height: 297);
  static const a4Landscape = SizeMm(width: 297, height: 210);
}

class RectUnits {
  const RectUnits({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });
  final double x;
  final double y;
  final double width;
  final double height;
  RectUnits copyWith({double? x, double? y, double? width, double? height}) =>
      RectUnits(
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
      );
  Map<String, Object?> toJson() => {
    'x': x,
    'y': y,
    'width': width,
    'height': height,
  };
  factory RectUnits.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaRectUnits,
      allowed: const {'x', 'y', 'width', 'height'},
    );
    return RectUnits(
      x: jsonNumber(map, 'x'),
      y: jsonNumber(map, 'y'),
      width: jsonNumber(map, 'width'),
      height: jsonNumber(map, 'height'),
    );
  }
  Vec2 get topLeft => Vec2(x, y);
}

final class ArticleAttachments {
  const ArticleAttachments.empty() : files = const [];

  ArticleAttachments(Iterable<SheetDocument> documents)
    : files = List.unmodifiable(documents) {
    final names = <String>{};
    if (files.length > maxFiles ||
        files.any((file) => !names.add(file.name.toUpperCase()))) {
      throw const EcadException(
        Msg.invalidArticleAttachments,
        code: 'invalid_article_attachments',
      );
    }
  }

  static const maxFiles = 16;
  final List<SheetDocument> files;
}

class Article {
  const Article({
    required this.id,
    this.properties = const PropertyBag.empty(),
    required this.name,
    required this.unit,
    this.manufacturer,
    this.partNumber,
    this.specification = '',
    this.dimensionsMm,
    this.massKg,
    this.ductAreaMm2,
    this.cableDiameterMm,
    this.note = '',
    this.sourceUrl,
    this.packSize,
    this.unitPrice,
    this.attachments = const ArticleAttachments.empty(),
    this.composition = const ArticleComposition.empty(),
  });
  final String id;
  final PropertyBag properties;
  final String name;
  final QuantityUnit unit;
  final String? manufacturer;
  final String? partNumber;
  final String specification;
  final DimensionsMm? dimensionsMm;
  final double? massKg, ductAreaMm2, cableDiameterMm;
  final String note;
  final String? sourceUrl;
  final Quantity? packSize;
  final ArticlePrice? unitPrice;
  final ArticleAttachments attachments;
  final ArticleComposition composition;

  bool get missingManufacturer => (manufacturer ?? '').trim().isEmpty;
  bool get missingPartNumber => (partNumber ?? '').trim().isEmpty;
  bool get complete => !missingManufacturer && !missingPartNumber;

  bool get validPackSize {
    final size = packSize;
    if (size == null) return true;
    final count = size.baseUnits;
    return size.unit == unit &&
        count != null &&
        count > 0 &&
        count <= Quantity.maxBaseUnits;
  }

  Article copyWith({
    String? id,
    PropertyBag? properties,
    String? name,
    QuantityUnit? unit,
    Object? manufacturer = unchanged,
    Object? partNumber = unchanged,
    String? specification,
    Object? dimensionsMm = unchanged,
    Object? massKg = unchanged,
    Object? ductAreaMm2 = unchanged,
    Object? cableDiameterMm = unchanged,
    String? note,
    Object? sourceUrl = unchanged,
    Object? packSize = unchanged,
    Object? unitPrice = unchanged,
    ArticleAttachments? attachments,
    ArticleComposition? composition,
  }) => Article(
    id: id ?? this.id,
    properties: properties ?? this.properties,
    name: name ?? this.name,
    unit: unit ?? this.unit,
    manufacturer:
        identical(manufacturer, unchanged)
            ? this.manufacturer
            : manufacturer as String?,
    partNumber:
        identical(partNumber, unchanged)
            ? this.partNumber
            : partNumber as String?,
    specification: specification ?? this.specification,
    ductAreaMm2:
        identical(ductAreaMm2, unchanged)
            ? this.ductAreaMm2
            : (ductAreaMm2 as num?)?.toDouble(),
    cableDiameterMm:
        identical(cableDiameterMm, unchanged)
            ? this.cableDiameterMm
            : (cableDiameterMm as num?)?.toDouble(),
    massKg:
        identical(massKg, unchanged)
            ? this.massKg
            : (massKg as num?)?.toDouble(),
    dimensionsMm:
        identical(dimensionsMm, unchanged)
            ? this.dimensionsMm
            : dimensionsMm as DimensionsMm?,
    note: note ?? this.note,
    sourceUrl:
        identical(sourceUrl, unchanged) ? this.sourceUrl : sourceUrl as String?,
    packSize:
        identical(packSize, unchanged) ? this.packSize : packSize as Quantity?,
    unitPrice:
        identical(unitPrice, unchanged)
            ? this.unitPrice
            : unitPrice as ArticlePrice?,
    attachments: attachments ?? this.attachments,
    composition: composition ?? this.composition,
  );
  Map<String, Object?> toJson({JsonRecords records = encodeRecords}) => {
    'id': id,
    if (properties.values.isNotEmpty) 'properties': properties.toJson(),
    'name': name,
    'unit': unit.name,
    if (manufacturer != null) 'manufacturer': manufacturer,
    if (partNumber != null) 'partNumber': partNumber,
    'specification': specification,
    if (dimensionsMm != null) 'dimensionsMm': dimensionsMm!.toJson(),
    if (ductAreaMm2 != null) 'ductAreaMm2': ductAreaMm2!,
    if (cableDiameterMm != null) 'cableDiameterMm': cableDiameterMm!,
    if (massKg != null) 'massKg': massKg!,
    'note': note,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
    if (packSize != null) 'packSize': packSize!.toJson(),
    if (unitPrice != null) 'unitPrice': unitPrice!.toJson(),
    if (!composition.isEmpty) 'composition': composition.toJson(),
    if (attachments.files.isNotEmpty)
      'attachments': records(attachments.files, (file) => file.toJson()),
  };
  factory Article.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaArticle,
      allowed: const {
        'id',
        'properties',
        'name',
        'unit',
        'manufacturer',
        'partNumber',
        'specification',
        'dimensionsMm',
        'massKg',
        'ductAreaMm2',
        'cableDiameterMm',
        'note',
        'sourceUrl',
        'packSize',
        'unitPrice',
        'attachments',
        'composition',
      },
    );
    return Article(
      id: jsonString(map, 'id', max: 128),
      properties: PropertyBag.fromJson(map['properties']),
      name: jsonString(map, 'name', max: 200),
      unit: jsonEnum(map, 'unit', QuantityUnit.values),
      manufacturer:
          map['manufacturer'] == null
              ? null
              : jsonString(map, 'manufacturer', max: 200),
      partNumber:
          map['partNumber'] == null
              ? null
              : jsonString(map, 'partNumber', max: 200),
      specification: jsonString(map, 'specification', max: 8192, fallback: ''),
      ductAreaMm2:
          map.containsKey('ductAreaMm2')
              ? jsonNumber(map, 'ductAreaMm2')
              : null,
      cableDiameterMm:
          map.containsKey('cableDiameterMm')
              ? jsonNumber(map, 'cableDiameterMm')
              : null,
      massKg: map.containsKey('massKg') ? jsonNumber(map, 'massKg') : null,
      dimensionsMm:
          map['dimensionsMm'] == null
              ? null
              : DimensionsMm.fromJson(map['dimensionsMm']),
      note: jsonString(map, 'note', max: 8192, fallback: ''),
      sourceUrl:
          map['sourceUrl'] == null
              ? null
              : jsonString(map, 'sourceUrl', max: 2048),
      packSize:
          map['packSize'] == null ? null : Quantity.fromJson(map['packSize']),
      unitPrice:
          map.containsKey('unitPrice')
              ? ArticlePrice.fromJson(map['unitPrice'])
              : null,
      composition:
          map.containsKey('composition')
              ? ArticleComposition.fromJson(map['composition'])
              : const ArticleComposition.empty(),
      attachments:
          map.containsKey('attachments')
              ? ArticleAttachments(
                jsonList(
                  map,
                  'attachments',
                  max: ArticleAttachments.maxFiles,
                ).map(SheetDocument.fromJson),
              )
              : const ArticleAttachments.empty(),
    );
  }
}

class Procurement {
  const Procurement({
    this.source = ProcurementSource.purchase,
    this.includedInComponentId,
  });
  final ProcurementSource source;
  final String? includedInComponentId;
  Procurement copyWith({
    ProcurementSource? source,
    Object? includedInComponentId = unchanged,
  }) => Procurement(
    source: source ?? this.source,
    includedInComponentId:
        identical(includedInComponentId, unchanged)
            ? this.includedInComponentId
            : includedInComponentId as String?,
  );
  Map<String, Object?> toJson() => {
    'source': source.name,
    if (includedInComponentId != null)
      'includedInComponentId': includedInComponentId,
  };
  factory Procurement.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaProcurement,
      allowed: const {'source', 'includedInComponentId'},
    );
    return Procurement(
      source: jsonEnum(map, 'source', ProcurementSource.values),
      includedInComponentId:
          map['includedInComponentId'] == null
              ? null
              : jsonString(map, 'includedInComponentId', max: 128),
    );
  }
}

class ComponentTerminal {
  const ComponentTerminal({
    required this.id,
    required this.designation,
    this.signal = '',
  });
  final String id;
  final String designation;
  final String signal;
  ComponentTerminal copyWith({
    String? id,
    String? designation,
    String? signal,
  }) => ComponentTerminal(
    id: id ?? this.id,
    designation: designation ?? this.designation,
    signal: signal ?? this.signal,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'designation': designation,
    'signal': signal,
  };
  factory ComponentTerminal.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaComponentTerminal,
      allowed: const {'id', 'designation', 'signal'},
    );
    return ComponentTerminal(
      id: jsonString(map, 'id', max: 128),
      designation: jsonString(map, 'designation', max: 64),
      signal: jsonString(map, 'signal', max: 200, fallback: ''),
    );
  }
}

class ComponentFunction {
  ComponentFunction({
    required this.id,
    required String name,
    this.terminalLevel,
    this.showReferences,
    List<String> terminalIds = const [],
  }) : _name = name,
       _symbolName = null,
       terminalIds = List.unmodifiable(terminalIds);

  ComponentFunction.fromSymbol({
    required String id,
    required DeviceKind? kind,
    int? terminalLevel,
    bool? showReferences,
    List<String> terminalIds = const [],
  }) : this._namedSymbol(
         id,
         kind?.name ?? 'portBlock',
         terminalIds,
         terminalLevel,
         showReferences,
       );

  ComponentFunction._namedSymbol(
    this.id,
    this._symbolName,
    List<String> terminalIds,
    this.terminalLevel,
    this.showReferences, [
    this._name,
  ]) : terminalIds = List.unmodifiable(terminalIds);

  final String id;
  final String? _name;
  final String? _symbolName;
  DeviceKind? get symbolKind =>
      _symbolName == null ? null : DeviceKind.fromName(_symbolName);
  SymbolFunction? get functionKind => symbolKind?.function;
  String? get missingSymbol =>
      _symbolName != null && _symbolName != 'portBlock' && functionKind == null
          ? _symbolName
          : null;
  final List<String> terminalIds;
  final int? terminalLevel;
  final bool? showReferences;
  int get level => terminalLevel ?? 1;

  String get name => nameFor(Languages.current);
  String nameFor(String language) =>
      _name ??
      missingSymbol ??
      switch (_symbolName!) {
        'portBlock' => Msg.genericBlock.render(language),
        'terminal' => Msg.feedThroughTerminal.render(language),
        final name => symbolLabel(name, language),
      };

  ComponentFunction copyWith({
    String? id,
    String? name,
    List<String>? terminalIds,
    Object? terminalLevel = unchanged,
    Object? showReferences = unchanged,
    DeviceKind? symbolKind,
  }) {
    return ComponentFunction._namedSymbol(
      id ?? this.id,
      symbolKind?.name ?? _symbolName,
      terminalIds ?? this.terminalIds,
      identical(terminalLevel, unchanged)
          ? this.terminalLevel
          : terminalLevel as int?,
      identical(showReferences, unchanged)
          ? this.showReferences
          : showReferences as bool?,
      name ?? _name,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    if (_name != null) 'name': _name,
    if (_symbolName != null) 'symbolName': _symbolName,
    'terminalIds': terminalIds,
    if (terminalLevel != null) 'terminalLevel': terminalLevel,
    if (showReferences != null) 'showReferences': showReferences,
  };
  factory ComponentFunction.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaComponentFunction,
      allowed: const {
        'id',
        'name',
        'symbolName',
        'terminalIds',
        'terminalLevel',
        'showReferences',
      },
    );
    final id = jsonString(map, 'id', max: 128);
    final level =
        map.containsKey('terminalLevel')
            ? jsonInteger(map, 'terminalLevel')
            : null;
    final terminalIds =
        jsonList(
          map,
          'terminalIds',
          max: 256,
        ).map((v) => jsonString({'value': v}, 'value', max: 128)).toList();
    if (map.containsKey('symbolName')) {
      return ComponentFunction._namedSymbol(
        id,
        jsonString(map, 'symbolName', max: 128),
        terminalIds,
        level,
        _optionalBool(map, 'showReferences'),
        map.containsKey('name') ? jsonString(map, 'name', max: 200) : null,
      );
    }
    return ComponentFunction(
      id: id,
      name: jsonString(map, 'name', max: 200),
      terminalIds: terminalIds,
      terminalLevel: level,
      showReferences: _optionalBool(map, 'showReferences'),
    );
  }
}

class ElectricalModel {
  ElectricalModel({
    List<ComponentTerminal> terminals = const [],
    List<ComponentFunction> functions = const [],
  }) : terminals = List.unmodifiable(terminals),
       functions = List.unmodifiable(functions);
  final List<ComponentTerminal> terminals;
  final List<ComponentFunction> functions;

  static String nextTerminalDesignation(Iterable<String> names) {
    final suffix = RegExp(r'[0-9]+$');
    final used = <String>{};
    var prefix = '';
    var highest = -BigInt.one;
    for (final raw in names) {
      final name = raw.trim();
      if (name.length > 64) continue;
      used.add(name);
      final match = suffix.firstMatch(name);
      if (match == null) continue;
      final number = BigInt.parse(match[0]!);
      if (number > highest) {
        highest = number;
        prefix = name.substring(0, match.start);
      }
    }
    final next = '$prefix${highest + BigInt.one}';
    if (highest >= BigInt.zero && next.length <= 64) return next;
    var n = 1;
    while (used.contains('$n')) {
      n++;
    }
    return '$n';
  }

  ElectricalModel copyWith({
    List<ComponentTerminal>? terminals,
    List<ComponentFunction>? functions,
  }) => ElectricalModel(
    terminals: terminals ?? this.terminals,
    functions: functions ?? this.functions,
  );
  Map<String, Object?> toJson() => {
    'terminals': terminals.map((v) => v.toJson()).toList(),
    'functions': functions.map((v) => v.toJson()).toList(),
  };
  factory ElectricalModel.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaElectrical,
      allowed: const {'terminals', 'functions'},
    );
    return ElectricalModel(
      terminals:
          jsonList(
            map,
            'terminals',
            max: 256,
          ).map(ComponentTerminal.fromJson).toList(),
      functions:
          jsonList(
            map,
            'functions',
            max: 64,
          ).map(ComponentFunction.fromJson).toList(),
    );
  }
  ComponentTerminal? terminalById(String id) =>
      findById(terminals, id, (v) => v.id);
  ComponentFunction? functionById(String id) =>
      findById(functions, id, (v) => v.id);
}

class Component {
  const Component({
    required this.id,
    this.properties = const PropertyBag.empty(),
    this.kind = ComponentKind.physical,
    String? designation,
    this.designationClass,
    this.designationProtected = false,
    this.showReferences,
    this.automaticContactImages,
    this.reference,
    this.terminal,
    this.cable,
    this.glandHoles = 1,
    this.description = '',
    this.articleId,
    this.propertyArticleId,
    this.auxiliaryOnly = false,
    this.quantity = const Quantity.pieces(1),
    this.usage = ComponentUsage.installed,
    this.procurement = const Procurement(),
    this.location = '',
    this.electrical,
    this.mountingSizeOverrideMm,
    this.note = '',
  }) : _legacyDesignation = designation;
  final String id;
  final PropertyBag properties;
  final ComponentKind kind;
  final String? _legacyDesignation;
  final SymbolFunction? designationClass;
  final bool designationProtected;
  final bool? showReferences;
  final bool? automaticContactImages;
  String? get legacyDesignation => _legacyDesignation;
  String? get designation => reference?.full ?? _legacyDesignation;
  final ComponentReference? reference;
  final TerminalAssignment? terminal;
  final CableSpec? cable;
  final int glandHoles;
  final String description;
  final String? articleId;
  final String? propertyArticleId;
  String? get valueArticleId => articleId ?? propertyArticleId;
  final bool auxiliaryOnly;
  final Quantity quantity;
  final ComponentUsage usage;
  final Procurement procurement;
  final String location;
  final ElectricalModel? electrical;
  final DimensionsMm? mountingSizeOverrideMm;
  final String note;
  Component copyWith({
    String? id,
    PropertyBag? properties,
    ComponentKind? kind,
    Object? designation = unchanged,
    Object? designationClass = unchanged,
    bool? designationProtected,
    Object? showReferences = unchanged,
    Object? automaticContactImages = unchanged,
    Object? reference = unchanged,
    Object? terminal = unchanged,
    Object? cable = unchanged,
    int? glandHoles,
    String? description,
    Object? articleId = unchanged,
    Object? propertyArticleId = unchanged,
    bool? auxiliaryOnly,
    Quantity? quantity,
    ComponentUsage? usage,
    Procurement? procurement,
    String? location,
    Object? electrical = unchanged,
    Object? mountingSizeOverrideMm = unchanged,
    String? note,
  }) => Component(
    id: id ?? this.id,
    properties: properties ?? this.properties,
    kind: kind ?? this.kind,
    designationClass:
        identical(designationClass, unchanged)
            ? this.designationClass
            : designationClass as SymbolFunction?,
    designationProtected: designationProtected ?? this.designationProtected,
    showReferences:
        identical(showReferences, unchanged)
            ? this.showReferences
            : showReferences as bool?,
    automaticContactImages:
        identical(automaticContactImages, unchanged)
            ? this.automaticContactImages
            : automaticContactImages as bool?,
    designation:
        identical(designation, unchanged)
            ? _legacyDesignation
            : designation as String?,
    reference:
        identical(reference, unchanged)
            ? this.reference
            : reference as ComponentReference?,
    terminal:
        identical(terminal, unchanged)
            ? this.terminal
            : terminal as TerminalAssignment?,
    glandHoles: glandHoles ?? this.glandHoles,
    cable: identical(cable, unchanged) ? this.cable : cable as CableSpec?,
    description: description ?? this.description,
    articleId:
        identical(articleId, unchanged) ? this.articleId : articleId as String?,
    propertyArticleId:
        !identical(propertyArticleId, unchanged)
            ? propertyArticleId as String?
            : auxiliaryOnly == false ||
                !identical(articleId, unchanged) && articleId != null
            ? null
            : this.propertyArticleId,
    auxiliaryOnly:
        auxiliaryOnly ??
        (this.auxiliaryOnly &&
            (identical(articleId, unchanged) || articleId == null)),
    quantity: quantity ?? this.quantity,
    usage: usage ?? this.usage,
    procurement: procurement ?? this.procurement,
    location: location ?? this.location,
    electrical:
        identical(electrical, unchanged)
            ? this.electrical
            : electrical as ElectricalModel?,
    mountingSizeOverrideMm:
        identical(mountingSizeOverrideMm, unchanged)
            ? this.mountingSizeOverrideMm
            : mountingSizeOverrideMm as DimensionsMm?,
    note: note ?? this.note,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    if (properties.values.isNotEmpty) 'properties': properties.toJson(),
    'kind': kind.name,
    if (_legacyDesignation != null) 'designation': _legacyDesignation,
    if (designationClass != null) 'designationClass': designationClass!.name,
    if (designationProtected) 'designationProtected': true,
    if (showReferences != null) 'showReferences': showReferences,
    if (automaticContactImages != null)
      'automaticContactImages': automaticContactImages,
    if (reference != null) 'reference': reference!.toJson(),
    if (terminal != null) 'terminal': terminal!.toJson(),
    if (glandHoles != 1) 'glandHoles': glandHoles,
    if (cable != null) 'cable': cable!.toJson(),
    'description': description,
    if (articleId != null) 'articleId': articleId,
    if (propertyArticleId != null) 'propertyArticleId': propertyArticleId,
    if (auxiliaryOnly) 'auxiliaryOnly': true,
    'quantity': quantity.toJson(),
    'usage': usage.name,
    'procurement': procurement.toJson(),
    'location': location,
    if (electrical != null) 'electrical': electrical!.toJson(),
    if (mountingSizeOverrideMm != null)
      'mountingSizeOverrideMm': mountingSizeOverrideMm!.toJson(),
    'note': note,
  };
  factory Component.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaComponent,
      allowed: const {
        'id',
        'properties',
        'kind',
        'designation',
        'designationClass',
        'designationProtected',
        'showReferences',
        'automaticContactImages',
        'reference',
        'terminal',
        'cable',
        'glandHoles',
        'description',
        'articleId',
        'propertyArticleId',
        'auxiliaryOnly',
        'quantity',
        'usage',
        'procurement',
        'location',
        'electrical',
        'mountingSizeOverrideMm',
        'note',
      },
    );
    return Component(
      id: jsonString(map, 'id', max: 128),
      properties: PropertyBag.fromJson(map['properties']),
      kind: jsonEnum(map, 'kind', ComponentKind.values),
      designationClass:
          map.containsKey('designationClass')
              ? jsonEnum(map, 'designationClass', DesignationProfile.classes)
              : null,
      showReferences: _optionalBool(map, 'showReferences'),
      automaticContactImages: _optionalBool(map, 'automaticContactImages'),
      designationProtected: jsonBool(
        map,
        'designationProtected',
        fallback: false,
      ),
      reference:
          map['reference'] == null
              ? null
              : ComponentReference.fromJson(map['reference']),
      terminal:
          map['terminal'] == null
              ? null
              : TerminalAssignment.fromJson(map['terminal']),
      glandHoles: jsonInteger(map, 'glandHoles', fallback: 1),
      cable: map['cable'] == null ? null : CableSpec.fromJson(map['cable']),
      designation:
          map['designation'] == null
              ? null
              : jsonString(map, 'designation', max: 64),
      description: jsonString(
        map,
        'description',
        max: ProjectLimits.maxComponentDescription,
        fallback: '',
      ),
      articleId:
          map['articleId'] == null
              ? null
              : jsonString(map, 'articleId', max: 128),
      propertyArticleId:
          map.containsKey('propertyArticleId')
              ? jsonString(map, 'propertyArticleId', max: 128)
              : null,
      auxiliaryOnly: jsonBool(map, 'auxiliaryOnly', fallback: false),
      quantity: Quantity.fromJson(map['quantity']),
      usage: jsonEnum(map, 'usage', ComponentUsage.values),
      procurement: Procurement.fromJson(map['procurement']),
      location: jsonString(
        map,
        'location',
        max: ProjectLimits.maxComponentLocation,
        fallback: '',
      ),
      electrical:
          map['electrical'] == null
              ? null
              : ElectricalModel.fromJson(map['electrical']),
      mountingSizeOverrideMm:
          map['mountingSizeOverrideMm'] == null
              ? null
              : DimensionsMm.fromJson(map['mountingSizeOverrideMm']),
      note: jsonString(map, 'note', max: 8192, fallback: ''),
    );
  }
}

class BuiltinSymbolSpec extends SymbolSpec {
  BuiltinSymbolSpec({
    required DeviceKind kind,
    Map<String, String> bindings = const {},
    CustomSymbol? snapshot,
  }) : this._named(kind.name, bindings, snapshot);
  final CustomSymbol? snapshot;
  BuiltinSymbolSpec._named(
    this.kindName,
    Map<String, String> bindings,
    this.snapshot,
  ) : resolvedKind = DeviceKind.fromName(kindName),
      bindings = Map.unmodifiable(bindings);
  final String kindName;
  final DeviceKind? resolvedKind;
  DeviceKind get kind =>
      resolvedKind ??
      (throw EcadException(
        Msg.missingCatalogSymbol(kindName),
        code: 'missing_symbol',
      ));
  final Map<String, String> bindings;
  BuiltinSymbolSpec copyWith({
    DeviceKind? kind,
    Map<String, String>? bindings,
  }) => BuiltinSymbolSpec._named(
    kind?.name ?? kindName,
    bindings ?? this.bindings,
    kind == null || kind == resolvedKind ? snapshot : null,
  );
  @override
  Map<String, Object?> toJson() => {
    'type': 'builtin',
    'kind': kindName,
    if (snapshot != null) 'snapshot': snapshot!.toJson(),
    'bindings': bindings,
  };
  factory BuiltinSymbolSpec.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaBuiltinSymbolSpec,
      allowed: const {'kind', 'bindings', 'type', 'snapshot'},
    );
    if (map['type'] != 'builtin')
      throw const EcadException(
        Msg.invalidSymbolDiscriminator,
        code: 'invalid_schema',
      );
    return BuiltinSymbolSpec._named(
      jsonString(map, 'kind', max: 128),
      jsonStringMap(map['bindings'], 256),
      map['snapshot'] == null ? null : CustomSymbol.fromJson(map['snapshot']),
    );
  }
}

class TerminalSymbolSpec extends SymbolSpec {
  TerminalSymbolSpec({
    required this.terminalId,
    Set<PortSide> sides = const {PortSide.top, PortSide.bottom},
    this.hideStripLabel = false,
  }) : sides = Set.unmodifiable(sides) {
    if (sides.isEmpty) {
      throw const EcadException(
        Msg.aTerminalRequiresAtLeastOneConnection,
        code: 'invalid_terminal_symbol',
      );
    }
  }
  final String terminalId;
  final Set<PortSide> sides;
  final bool hideStripLabel;
  TerminalSymbolSpec copyWith({
    String? terminalId,
    Set<PortSide>? sides,
    bool? hideStripLabel,
  }) => TerminalSymbolSpec(
    terminalId: terminalId ?? this.terminalId,
    sides: sides ?? this.sides,
    hideStripLabel: hideStripLabel ?? this.hideStripLabel,
  );
  @override
  Map<String, Object?> toJson() => {
    'type': 'terminal',
    'terminalId': terminalId,
    if (hideStripLabel) 'hideStripLabel': true,
    'sides': [
      for (final side in PortSide.values)
        if (sides.contains(side)) side.name,
    ],
  };
  factory TerminalSymbolSpec.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaTerminalSymbolSpec,
      allowed: const {'type', 'terminalId', 'sides', 'hideStripLabel'},
    );
    if (map['type'] != 'terminal') {
      throw const EcadException(
        Msg.invalidSymbolDiscriminator,
        code: 'invalid_schema',
      );
    }
    final raw = jsonList(map, 'sides', max: 4);
    final sides = <PortSide>{};
    for (final value in raw) {
      final side = PortSide.values.where((s) => s.name == value).firstOrNull;
      if (side == null || !sides.add(side)) {
        throw const EcadException(
          Msg.terminalDirectionsMustBeDistinctValidSides,
          code: 'invalid_terminal_symbol',
        );
      }
    }
    return TerminalSymbolSpec(
      terminalId: jsonString(map, 'terminalId', max: 128),
      sides: sides,
      hideStripLabel: jsonBool(map, 'hideStripLabel', fallback: false),
    );
  }
}

class BlockPort {
  const BlockPort({
    required this.id,
    required this.terminalId,
    required this.side,
    required this.fraction,
    this.labelSide,
  });
  final String id;
  final String terminalId;
  final PortSide side;
  final double fraction;
  final PortSide? labelSide;
  (PortSide, double) get location => (side, fraction);
  BlockPort copyWith({
    String? id,
    String? terminalId,
    PortSide? side,
    double? fraction,
    Object? labelSide = unchanged,
  }) => BlockPort(
    id: id ?? this.id,
    terminalId: terminalId ?? this.terminalId,
    side: side ?? this.side,
    fraction: fraction ?? this.fraction,
    labelSide:
        identical(labelSide, unchanged)
            ? this.labelSide
            : labelSide as PortSide?,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'terminalId': terminalId,
    'side': side.name,
    'fraction': fraction,
    if (labelSide != null) 'labelSide': labelSide!.name,
  };
  factory BlockPort.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaBlockPort,
      allowed: const {'id', 'terminalId', 'side', 'fraction', 'labelSide'},
    );
    return BlockPort(
      id: jsonString(map, 'id', max: 128),
      terminalId: jsonString(map, 'terminalId', max: 128),
      side: jsonEnum(map, 'side', PortSide.values),
      fraction: jsonNumber(map, 'fraction'),
      labelSide:
          map.containsKey('labelSide')
              ? jsonEnum(map, 'labelSide', PortSide.values)
              : null,
    );
  }
}

class PortBlockSpec extends SymbolSpec {
  PortBlockSpec({
    required this.width,
    required this.height,
    List<BlockPort> ports = const [],
  }) : ports = List.unmodifiable(ports);
  final double width;
  final double height;
  final List<BlockPort> ports;

  DeviceLabels labelsAfterEdit(DeviceLabels labels, List<BlockPort> edited) {
    if (labels.pins.isEmpty) return labels;
    final old = {for (final p in ports) p.id: p.location};
    final byLocation = {
      for (final p in ports)
        if (labels.pins[p.id] case final label?) p.location: label,
    };
    final owners = <(PortSide, double), String>{};
    final retained = <(PortSide, double), String>{};
    final moved = <(PortSide, double), String>{};
    for (final port in edited) {
      final owner = owners.putIfAbsent(port.location, () => port.id);
      final original = old[port.id];
      if (original == null || !byLocation.containsKey(original)) continue;
      if (original == port.location) {
        retained[original] = owner;
      } else {
        moved.putIfAbsent(original, () => owner);
      }
    }
    // A shared label stays at its point while any original member remains there.
    return labels.copyWith(
      pins: {
        for (final e in moved.entries)
          if (!retained.containsKey(e.key)) e.value: byLocation[e.key]!,
        for (final e in retained.entries) e.value: byLocation[e.key]!,
      },
    );
  }

  static double freeFraction(Iterable<double> positions) {
    final edges = [0.0, ...positions.where((p) => p > 0 && p < 1), 1.0]..sort();
    var gap = 0.0, middle = 0.5;
    for (var i = 1; i < edges.length; i++) {
      final width = edges[i] - edges[i - 1];
      if (width > gap) {
        gap = width;
        middle = edges[i - 1] + width / 2;
      }
    }
    return middle;
  }

  PortBlockSpec copyWith({
    double? width,
    double? height,
    List<BlockPort>? ports,
  }) => PortBlockSpec(
    width: width ?? this.width,
    height: height ?? this.height,
    ports: ports ?? this.ports,
  );
  @override
  Map<String, Object?> toJson() => {
    'type': 'block',
    'width': width,
    'height': height,
    'ports': ports.map((v) => v.toJson()).toList(),
  };
  factory PortBlockSpec.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaPortBlockSpec,
      allowed: const {'width', 'height', 'ports', 'type'},
    );
    if (map['type'] != 'block')
      throw const EcadException(
        Msg.invalidSymbolDiscriminator,
        code: 'invalid_schema',
      );
    return PortBlockSpec(
      width: jsonNumber(map, 'width'),
      height: jsonNumber(map, 'height'),
      ports: jsonList(map, 'ports', max: 256).map(BlockPort.fromJson).toList(),
    );
  }
}

enum ContinuationMode { all, star, pairs, chain }

enum ContinuationFlow { automatic, incoming, outgoing }

enum ContinuationSide { automatic, above, below, left, right }

const defaultContinuationFormat = '{ref}';

class ContinuationLink {
  const ContinuationLink({
    required this.id,
    required this.label,
    this.scope = '',
    this.mode = ContinuationMode.all,
  });
  final String id;
  final String label;
  final String scope;
  final ContinuationMode mode;

  (String, String) get key => (
    scope.trim().toLowerCase(),
    label.trim().toLowerCase(),
  );

  ContinuationLink copyWith({
    String? id,
    String? label,
    String? scope,
    ContinuationMode? mode,
  }) => ContinuationLink(
    id: id ?? this.id,
    label: label ?? this.label,
    scope: scope ?? this.scope,
    mode: mode ?? this.mode,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    if (scope.isNotEmpty) 'scope': scope,
    if (mode != ContinuationMode.all) 'mode': mode.name,
  };
  factory ContinuationLink.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaContinuationLink,
      allowed: const {'id', 'label', 'scope', 'mode'},
    );
    return ContinuationLink(
      id: jsonString(map, 'id', max: 128),
      label: jsonString(map, 'label', max: 200),
      scope: jsonString(map, 'scope', max: 200, fallback: ''),
      mode:
          map.containsKey('mode')
              ? jsonEnum(map, 'mode', ContinuationMode.values)
              : ContinuationMode.all,
    );
  }
}

class ContinuationMarker {
  const ContinuationMarker({
    required this.id,
    required this.linkId,
    this.pairGroup,
    required this.position,
    this.direction = PortSide.left,
    this.glyph = ContinuationGlyph.arrow,
    this.flow = ContinuationFlow.automatic,
    this.textSide = ContinuationSide.automatic,
    this.referenceFormat = '',
    this.nameAngle = 0,
    this.referenceAngle = 0,
    this.verticalNameAngle = 0,
    this.verticalReferenceAngle = 0,
    this.manualOnly = false,
    this.nameAnchor,
    this.referenceAnchor,
  });
  final String id;
  final String linkId;
  final String? pairGroup;
  final Vec2 position;
  final PortSide direction;
  final ContinuationGlyph glyph;
  final ContinuationFlow flow;
  final ContinuationSide textSide;
  final String referenceFormat;
  final int nameAngle, referenceAngle;
  final int verticalNameAngle, verticalReferenceAngle;
  final bool manualOnly;
  final Vec2? nameAnchor;
  final Vec2? referenceAnchor;
  bool get vertical =>
      direction == PortSide.top || direction == PortSide.bottom;

  bool get outgoing => switch (flow) {
    ContinuationFlow.outgoing => true,
    ContinuationFlow.incoming => false,
    ContinuationFlow.automatic =>
      direction == PortSide.left || direction == PortSide.top,
  };

  bool get validTextAngles {
    bool valid(int angle, Vec2? anchor) =>
        angle >= 0 &&
        angle < 360 &&
        (angle == 0 ||
            anchor != null ||
            (vertical &&
                textSide == ContinuationSide.automatic &&
                (angle == 90 || angle == 270)));
    bool stored(int saved, int angle, Vec2? anchor) =>
        saved == 0 ||
        !vertical &&
            anchor == null &&
            angle == 0 &&
            textSide == ContinuationSide.automatic &&
            (saved == 90 || saved == 270);
    return valid(nameAngle, nameAnchor) &&
        valid(referenceAngle, referenceAnchor) &&
        stored(verticalNameAngle, nameAngle, nameAnchor) &&
        stored(verticalReferenceAngle, referenceAngle, referenceAnchor);
  }

  ContinuationMarker facing(PortSide side) {
    final nextVertical = side == PortSide.top || side == PortSide.bottom;
    if (vertical == nextVertical) return copyWith(direction: side);
    // Horizontal markers display unpinned labels upright until turned back.
    return copyWith(
      direction: side,
      nameAngle: nameAnchor != null ? nameAngle : verticalNameAngle,
      referenceAngle:
          referenceAnchor != null ? referenceAngle : verticalReferenceAngle,
      verticalNameAngle: nameAnchor == null ? nameAngle : 0,
      verticalReferenceAngle: referenceAnchor == null ? referenceAngle : 0,
    );
  }

  ContinuationMarker placeTexts({ContinuationSide? side, bool? along}) {
    if (along == true &&
        (!vertical || side != null && side != ContinuationSide.automatic)) {
      throw const EcadException(
        Msg.invalidContinuationTurn,
        code: 'invalid_label',
      );
    }
    if (side == null && along == null) return this;
    final reset = side != null || along == true;
    int angle(int previous) {
      if (along == true) return 90;
      if (along == false ||
          side != null &&
              (side != ContinuationSide.automatic ||
                  !vertical ||
                  (previous != 90 && previous != 270)))
        return 0;
      return previous;
    }

    return copyWith(
      textSide: along == true ? ContinuationSide.automatic : side,
      nameAngle: angle(nameAngle),
      referenceAngle: angle(referenceAngle),
      nameAnchor: reset ? null : nameAnchor,
      referenceAnchor: reset ? null : referenceAnchor,
    );
  }

  ContinuationMarker copyWith({
    String? id,
    String? linkId,
    Object? pairGroup = unchanged,
    Vec2? position,
    PortSide? direction,
    ContinuationGlyph? glyph,
    ContinuationFlow? flow,
    ContinuationSide? textSide,
    String? referenceFormat,
    int? nameAngle,
    int? referenceAngle,
    int? verticalNameAngle,
    int? verticalReferenceAngle,
    bool? manualOnly,
    Object? nameAnchor = unchanged,
    Object? referenceAnchor = unchanged,
  }) => ContinuationMarker(
    id: id ?? this.id,
    linkId: linkId ?? this.linkId,
    pairGroup:
        identical(pairGroup, unchanged)
            ? (linkId == null || linkId == this.linkId ? this.pairGroup : null)
            : pairGroup as String?,
    position: position ?? this.position,
    direction: direction ?? this.direction,
    glyph: glyph ?? this.glyph,
    flow: flow ?? this.flow,
    textSide: textSide ?? this.textSide,
    referenceFormat: referenceFormat ?? this.referenceFormat,
    nameAngle: nameAngle ?? this.nameAngle,
    referenceAngle: referenceAngle ?? this.referenceAngle,
    verticalNameAngle:
        verticalNameAngle ??
        (nameAngle == null &&
                (identical(nameAnchor, unchanged) || nameAnchor == null)
            ? this.verticalNameAngle
            : 0),
    verticalReferenceAngle:
        verticalReferenceAngle ??
        (referenceAngle == null &&
                (identical(referenceAnchor, unchanged) ||
                    referenceAnchor == null)
            ? this.verticalReferenceAngle
            : 0),
    manualOnly: manualOnly ?? this.manualOnly,
    nameAnchor:
        identical(nameAnchor, unchanged)
            ? this.nameAnchor
            : nameAnchor as Vec2?,
    referenceAnchor:
        identical(referenceAnchor, unchanged)
            ? this.referenceAnchor
            : referenceAnchor as Vec2?,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'linkId': linkId,
    if (pairGroup != null) 'pairGroup': pairGroup,
    'position': position.toJson(),
    'direction': direction.name,
    'glyph': glyph.name,
    if (flow != ContinuationFlow.automatic) 'flow': flow.name,
    if (textSide != ContinuationSide.automatic) 'textSide': textSide.name,
    if (referenceFormat.isNotEmpty) 'referenceFormat': referenceFormat,
    if (nameAngle != 0) 'nameAngle': nameAngle,
    if (referenceAngle != 0) 'referenceAngle': referenceAngle,
    if (verticalNameAngle != 0) 'verticalNameAngle': verticalNameAngle,
    if (verticalReferenceAngle != 0)
      'verticalReferenceAngle': verticalReferenceAngle,
    if (manualOnly) 'manualOnly': true,
    if (nameAnchor != null) 'nameAnchor': nameAnchor!.toJson(),
    if (referenceAnchor != null) 'referenceAnchor': referenceAnchor!.toJson(),
  };
  factory ContinuationMarker.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaContinuationMarker,
      allowed: const {
        'id',
        'linkId',
        'pairGroup',
        'position',
        'direction',
        'glyph',
        'flow',
        'textSide',
        'referenceFormat',
        'nameAngle',
        'referenceAngle',
        'verticalNameAngle',
        'verticalReferenceAngle',
        'manualOnly',
        'nameAnchor',
        'referenceAnchor',
      },
    );
    return ContinuationMarker(
      id: jsonString(map, 'id', max: 128),
      linkId: jsonString(map, 'linkId', max: 128),
      pairGroup:
          map.containsKey('pairGroup')
              ? jsonString(map, 'pairGroup', max: 128)
              : null,
      position: Vec2.fromJson(map['position']),
      direction: jsonEnum(map, 'direction', PortSide.values),
      glyph: jsonEnum(map, 'glyph', ContinuationGlyph.values),
      flow:
          map.containsKey('flow')
              ? jsonEnum(map, 'flow', ContinuationFlow.values)
              : ContinuationFlow.automatic,
      textSide:
          map.containsKey('textSide')
              ? jsonEnum(map, 'textSide', ContinuationSide.values)
              : ContinuationSide.automatic,
      referenceFormat: jsonString(
        map,
        'referenceFormat',
        fallback: '',
        max: 200,
      ),
      nameAngle: jsonInteger(map, 'nameAngle', fallback: 0, max: 359),
      referenceAngle: jsonInteger(map, 'referenceAngle', fallback: 0, max: 359),
      verticalNameAngle: jsonInteger(
        map,
        'verticalNameAngle',
        fallback: 0,
        max: 270,
      ),
      verticalReferenceAngle: jsonInteger(
        map,
        'verticalReferenceAngle',
        fallback: 0,
        max: 270,
      ),
      manualOnly: jsonBool(map, 'manualOnly', fallback: false),
      nameAnchor:
          map.containsKey('nameAnchor')
              ? Vec2.fromJson(map['nameAnchor'])
              : null,
      referenceAnchor:
          map.containsKey('referenceAnchor')
              ? Vec2.fromJson(map['referenceAnchor'])
              : null,
    );
  }
}

class MountingPlacement {
  const MountingPlacement({
    required this.id,
    required this.componentId,
    required this.centerMm,
    this.rotation = 0,
    this.railId,
    this.requirements = const MountingRequirements(),
  });
  final String id;
  final String componentId;
  final Vec2 centerMm;
  final double rotation;
  final String? railId;
  final MountingRequirements requirements;
  MountingMargins get clearanceMm => requirements.clearanceMm.rotated(rotation);
  MountingPlacement copyWith({
    String? id,
    String? componentId,
    Vec2? centerMm,
    double? rotation,
    Object? railId = unchanged,
    MountingRequirements? requirements,
  }) => MountingPlacement(
    id: id ?? this.id,
    componentId: componentId ?? this.componentId,
    centerMm: centerMm ?? this.centerMm,
    rotation: rotation ?? this.rotation,
    railId: identical(railId, unchanged) ? this.railId : railId as String?,
    requirements: requirements ?? this.requirements,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'componentId': componentId,
    'centerMm': centerMm.toJson(),
    'rotation': rotation,
    if (railId != null) 'railId': railId,
    if (!requirements.isEmpty) 'requirements': requirements.toJson(),
  };
  factory MountingPlacement.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaMountingPlacement,
      allowed: const {
        'id',
        'componentId',
        'centerMm',
        'rotation',
        'railId',
        'requirements',
      },
    );
    return MountingPlacement(
      id: jsonString(map, 'id', max: 128),
      componentId: jsonString(map, 'componentId', max: 128),
      centerMm: Vec2.fromJson(map['centerMm']),
      rotation: jsonNumber(map, 'rotation', fallback: 0),
      railId:
          map.containsKey('railId')
              ? jsonString(map, 'railId', max: 128)
              : null,
      requirements:
          map.containsKey('requirements')
              ? MountingRequirements.fromJson(map['requirements'])
              : const MountingRequirements(),
    );
  }
}

class MountingLayout {
  MountingLayout({
    required this.id,
    required this.name,
    this.surfaceComponentId,
    this.enclosureComponentId,
    this.usableDepthMm,
    this.floorOffsetMm,
    List<RectUnits> keepoutsMm = const [],
    this.marginsMm = const MountingMargins(),
    List<DinRail> rails = const [],
    List<MountingOpening> openings = const [],
    List<Busbar> busbars = const [],
    List<CableDuct> ducts = const [],
    this.wiring = const CabinetWiring(),
    List<MountingMeasure> measures = const [],
    required this.widthMm,
    required this.heightMm,
    List<MountingPlacement> placements = const [],
  }) : openings = List.unmodifiable(openings),
       busbars = List.unmodifiable(busbars),
       ducts = List.unmodifiable(ducts),
       measures = List.unmodifiable(measures),
       keepoutsMm = List.unmodifiable(keepoutsMm),
       rails = List.unmodifiable(rails),
       placements = List.unmodifiable(placements);
  final String id;
  final String name;
  final String? surfaceComponentId, enclosureComponentId;
  final double? usableDepthMm, floorOffsetMm;
  final List<RectUnits> keepoutsMm;
  double? heightAboveFloor(Vec2 point) =>
      floorOffsetMm == null ? null : floorOffsetMm! + heightMm - point.y;
  final MountingMargins marginsMm;
  final List<DinRail> rails;
  final List<MountingOpening> openings;
  final List<Busbar> busbars;
  final List<CableDuct> ducts;
  final CabinetWiring wiring;
  final List<MountingMeasure> measures;
  int get itemCount =>
      placements.length +
      rails.length +
      keepoutsMm.length +
      openings.length +
      busbars.length +
      ducts.length +
      measures.length;
  Iterable<String> get detailIds sync* {
    for (final r in rails) yield r.id;
    for (final b in busbars) yield b.id;
    for (final d in ducts) yield d.id;
    for (final h in openings) yield h.id;
    for (final m in measures) yield m.id;
  }

  Iterable<String> get supportIds sync* {
    if (surfaceComponentId case final id?) yield id;
    if (enclosureComponentId case final id?) yield id;
    yield* stockIds;
  }

  Iterable<String> get stockIds sync* {
    for (final d in ducts) yield d.materialComponentId;
    for (final b in busbars) {
      if (b.materialComponentId case final id?) yield id;
    }
    for (final rail in rails) {
      if (rail.materialComponentId case final id?) yield id;
    }
  }

  RectUnits get usableArea => RectUnits(
    x: marginsMm.left,
    y: marginsMm.top,
    width: widthMm - marginsMm.left - marginsMm.right,
    height: heightMm - marginsMm.top - marginsMm.bottom,
  );
  final double widthMm;
  final double heightMm;
  final List<MountingPlacement> placements;
  MountingLayout copyWith({
    String? id,
    String? name,
    Object? surfaceComponentId = unchanged,
    Object? enclosureComponentId = unchanged,
    Object? usableDepthMm = unchanged,
    Object? floorOffsetMm = unchanged,
    List<RectUnits>? keepoutsMm,
    MountingMargins? marginsMm,
    List<DinRail>? rails,
    List<Busbar>? busbars,
    List<CableDuct>? ducts,
    CabinetWiring? wiring,
    List<MountingMeasure>? measures,
    List<MountingOpening>? openings,
    double? widthMm,
    double? heightMm,
    List<MountingPlacement>? placements,
  }) => MountingLayout(
    id: id ?? this.id,
    name: name ?? this.name,
    surfaceComponentId:
        identical(surfaceComponentId, unchanged)
            ? this.surfaceComponentId
            : surfaceComponentId as String?,
    enclosureComponentId:
        identical(enclosureComponentId, unchanged)
            ? this.enclosureComponentId
            : enclosureComponentId as String?,
    usableDepthMm:
        identical(usableDepthMm, unchanged)
            ? this.usableDepthMm
            : (usableDepthMm as num?)?.toDouble(),
    floorOffsetMm:
        identical(floorOffsetMm, unchanged)
            ? this.floorOffsetMm
            : (floorOffsetMm as num?)?.toDouble(),
    keepoutsMm: keepoutsMm ?? this.keepoutsMm,
    marginsMm: marginsMm ?? this.marginsMm,
    rails: rails ?? this.rails,
    busbars: busbars ?? this.busbars,
    ducts: ducts ?? this.ducts,
    wiring: wiring ?? this.wiring,
    measures: measures ?? this.measures,
    openings: openings ?? this.openings,
    widthMm: widthMm ?? this.widthMm,
    heightMm: heightMm ?? this.heightMm,
    placements: placements ?? this.placements,
  );
  Map<String, Object?> toJson({JsonRecords records = encodeRecords}) => {
    'id': id,
    'name': name,
    if (surfaceComponentId != null) 'surfaceComponentId': surfaceComponentId,
    if (enclosureComponentId != null)
      'enclosureComponentId': enclosureComponentId,
    if (usableDepthMm != null) 'usableDepthMm': usableDepthMm,
    if (floorOffsetMm != null) 'floorOffsetMm': floorOffsetMm,
    if (keepoutsMm.isNotEmpty)
      'keepoutsMm': records(keepoutsMm, (z) => z.toJson()),
    if (!marginsMm.isEmpty) 'marginsMm': marginsMm.toJson(),
    if (rails.isNotEmpty) 'rails': records(rails, (r) => r.toJson()),
    if (openings.isNotEmpty) 'openings': records(openings, (h) => h.toJson()),
    if (ducts.isNotEmpty) 'ducts': records(ducts, (d) => d.toJson()),
    'wiring': wiring.toJson(),
    if (busbars.isNotEmpty) 'busbars': records(busbars, (b) => b.toJson()),
    if (measures.isNotEmpty) 'measures': records(measures, (m) => m.toJson()),
    'widthMm': widthMm,
    'heightMm': heightMm,
    'placements': records(placements, (v) => v.toJson()),
  };
  factory MountingLayout.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaMountingLayout,
      allowed: const {
        'id',
        'name',
        'surfaceComponentId',
        'enclosureComponentId',
        'usableDepthMm',
        'floorOffsetMm',
        'keepoutsMm',
        'marginsMm',
        'rails',
        'openings',
        'busbars',
        'ducts',
        'wiring',
        'measures',
        'widthMm',
        'heightMm',
        'placements',
      },
    );
    return MountingLayout(
      id: jsonString(map, 'id', max: 128),
      name: jsonString(map, 'name', max: 200),
      surfaceComponentId:
          map['surfaceComponentId'] == null
              ? null
              : jsonString(map, 'surfaceComponentId', max: 128),
      enclosureComponentId:
          map.containsKey('enclosureComponentId')
              ? jsonString(map, 'enclosureComponentId', max: 128)
              : null,
      floorOffsetMm:
          map.containsKey('floorOffsetMm')
              ? jsonNumber(map, 'floorOffsetMm')
              : null,
      openings:
          jsonList(
            map,
            'openings',
            max: ProjectLimits.maxDevices,
            optional: true,
          ).map(MountingOpening.fromJson).toList(),
      ducts:
          jsonList(
            map,
            'ducts',
            max: ProjectLimits.maxDevices,
            optional: true,
          ).map(CableDuct.fromJson).toList(),
      wiring:
          map.containsKey('wiring')
              ? CabinetWiring.fromJson(map['wiring'])
              : const CabinetWiring(),
      busbars:
          jsonList(
            map,
            'busbars',
            max: ProjectLimits.maxDevices,
            optional: true,
          ).map(Busbar.fromJson).toList(),
      measures:
          jsonList(
            map,
            'measures',
            max: ProjectLimits.maxDevices,
            optional: true,
          ).map(MountingMeasure.fromJson).toList(),
      keepoutsMm:
          jsonList(
            map,
            'keepoutsMm',
            max: ProjectLimits.maxDevices,
            optional: true,
          ).map(RectUnits.fromJson).toList(),
      usableDepthMm:
          map.containsKey('usableDepthMm')
              ? jsonNumber(map, 'usableDepthMm')
              : null,
      marginsMm:
          map.containsKey('marginsMm')
              ? MountingMargins.fromJson(map['marginsMm'])
              : const MountingMargins(),
      rails:
          jsonList(
            map,
            'rails',
            max: ProjectLimits.maxDevices,
            optional: true,
          ).map(DinRail.fromJson).toList(),
      widthMm: jsonNumber(map, 'widthMm'),
      heightMm: jsonNumber(map, 'heightMm'),
      placements:
          jsonList(
            map,
            'placements',
            max: ProjectLimits.maxDevices,
          ).map(MountingPlacement.fromJson).toList(),
    );
  }
}

class MountingView {
  const MountingView({
    required this.layoutId,
    this.originMm = Vec2.zero,
    required this.viewport,
    this.scaleDenominator = 1,
    this.projection = MountingProjection.front,
    this.showMeasures = true,
    this.showSurfaceDimensions = true,
    this.showComponentDimensions = false,
  });
  final String layoutId;
  final Vec2 originMm;
  final RectUnits viewport;
  final double scaleDenominator;
  final MountingProjection projection;
  final bool showMeasures;
  final bool showSurfaceDimensions;
  final bool showComponentDimensions;
  MountingView copyWith({
    String? layoutId,
    Vec2? originMm,
    RectUnits? viewport,
    double? scaleDenominator,
    MountingProjection? projection,
    bool? showMeasures,
    bool? showSurfaceDimensions,
    bool? showComponentDimensions,
  }) => MountingView(
    layoutId: layoutId ?? this.layoutId,
    originMm: originMm ?? this.originMm,
    viewport: viewport ?? this.viewport,
    scaleDenominator: scaleDenominator ?? this.scaleDenominator,
    projection: projection ?? this.projection,
    showMeasures: showMeasures ?? this.showMeasures,
    showSurfaceDimensions: showSurfaceDimensions ?? this.showSurfaceDimensions,
    showComponentDimensions:
        showComponentDimensions ?? this.showComponentDimensions,
  );
  Map<String, Object?> toJson() => {
    'layoutId': layoutId,
    'originMm': originMm.toJson(),
    'viewport': viewport.toJson(),
    'scaleDenominator': scaleDenominator,
    if (projection != MountingProjection.front) 'projection': projection.name,
    if (!showMeasures) 'showMeasures': false,
    'showSurfaceDimensions': showSurfaceDimensions,
    'showComponentDimensions': showComponentDimensions,
  };
  factory MountingView.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaMountingView,
      allowed: const {
        'layoutId',
        'originMm',
        'viewport',
        'scaleDenominator',
        'projection',
        'showMeasures',
        'showSurfaceDimensions',
        'showComponentDimensions',
      },
    );
    return MountingView(
      layoutId: jsonString(map, 'layoutId', max: 128),
      originMm: Vec2.fromJson(map['originMm']),
      viewport: RectUnits.fromJson(map['viewport']),
      scaleDenominator: jsonNumber(map, 'scaleDenominator', fallback: 1),
      projection:
          map.containsKey('projection')
              ? jsonEnum(map, 'projection', MountingProjection.values)
              : MountingProjection.front,
      showMeasures: jsonBool(map, 'showMeasures', fallback: true),
      showSurfaceDimensions: jsonBool(
        map,
        'showSurfaceDimensions',
        fallback: true,
      ),
      showComponentDimensions: jsonBool(
        map,
        'showComponentDimensions',
        fallback: false,
      ),
    );
  }
}

class BomTableSpec {
  const BomTableSpec({
    required this.kind,
    this.title = '',
    this.note = '',
    this.showPrices = false,
    this.template,
  });
  final BomReportKind kind;
  final String title;
  final String note;
  final bool showPrices;
  final ReportTemplate? template;
  BomTableSpec copyWith({
    BomReportKind? kind,
    String? title,
    String? note,
    bool? showPrices,
    Object? template = unchanged,
  }) => BomTableSpec(
    kind: kind ?? this.kind,
    title: title ?? this.title,
    note: note ?? this.note,
    template:
        !identical(template, unchanged)
            ? template as ReportTemplate?
            : kind != null && kind != this.kind
            ? null
            : showPrices == false && this.showPrices
            ? this.template?.withoutPrices()
            : showPrices == true && !this.showPrices
            ? this.template?.withPrices()
            : this.template,
    showPrices:
        showPrices ??
        ((kind ?? this.kind) == BomReportKind.purchase && this.showPrices),
  );
  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'title': title,
    'note': note,
    if (showPrices) 'showPrices': true,
    if (template != null) 'template': template!.toJson(),
  };
  factory BomTableSpec.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaBomTableSpec,
      allowed: const {'kind', 'title', 'note', 'showPrices', 'template'},
    );
    return BomTableSpec(
      kind: jsonEnum(map, 'kind', BomReportKind.values),
      template:
          map.containsKey('template')
              ? ReportTemplate.fromJson(map['template'])
              : null,
      showPrices: jsonBool(map, 'showPrices', fallback: false),
      title: jsonString(map, 'title', max: 200, fallback: ''),
      note: jsonString(map, 'note', max: 8192, fallback: ''),
    );
  }
}

class PinLabel {
  const PinLabel({this.anchor, this.side, this.hidden = false});
  final Vec2? anchor;
  final PortSide? side;
  final bool hidden;
  bool get automatic => anchor == null && side == null && !hidden;

  PinLabel copyWith({
    Object? anchor = unchanged,
    Object? side = unchanged,
    bool? hidden,
  }) => PinLabel(
    anchor: identical(anchor, unchanged) ? this.anchor : anchor as Vec2?,
    side: identical(side, unchanged) ? this.side : side as PortSide?,
    hidden: hidden ?? this.hidden,
  );

  Map<String, Object?> toJson() => {
    if (anchor != null) 'anchor': anchor!.toJson(),
    if (side != null) 'side': side!.name,
    if (hidden) 'hidden': true,
  };
  factory PinLabel.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaLabels,
      allowed: const {'anchor', 'side', 'hidden'},
    );
    return PinLabel(
      anchor: map.containsKey('anchor') ? Vec2.fromJson(map['anchor']) : null,
      side:
          map.containsKey('side')
              ? jsonEnum(map, 'side', PortSide.values)
              : null,
      hidden: jsonBool(map, 'hidden', fallback: false),
    );
  }
}

enum ContactImageForm { mirror, cross }

enum ContactImagePlace { symbol, bottom }

class ContactImageSettings {
  const ContactImageSettings({
    this.form = ContactImageForm.mirror,
    this.place = ContactImagePlace.symbol,
    this.anchor,
  });

  final ContactImageForm form;
  final ContactImagePlace place;
  final Vec2? anchor;

  ContactImageSettings copyWith({
    ContactImageForm? form,
    ContactImagePlace? place,
    Object? anchor = unchanged,
  }) => ContactImageSettings(
    form: form ?? this.form,
    place: place ?? this.place,
    anchor: identical(anchor, unchanged) ? this.anchor : anchor as Vec2?,
  );

  Map<String, Object?> toJson() => {
    if (form != ContactImageForm.mirror) 'form': form.name,
    if (place != ContactImagePlace.symbol) 'place': place.name,
    if (anchor != null) 'anchor': anchor!.toJson(),
  };

  factory ContactImageSettings.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaLabels,
      allowed: const {'form', 'place', 'anchor'},
    );
    return ContactImageSettings(
      form:
          map.containsKey('form')
              ? jsonEnum(map, 'form', ContactImageForm.values)
              : ContactImageForm.mirror,
      place:
          map.containsKey('place')
              ? jsonEnum(map, 'place', ContactImagePlace.values)
              : ContactImagePlace.symbol,
      anchor: map.containsKey('anchor') ? Vec2.fromJson(map['anchor']) : null,
    );
  }
}

class DeviceLabels {
  const DeviceLabels.automatic()
    : caption = null,
      number = null,
      contactImage = null,
      automaticImageAnchor = null,
      pins = const {};
  DeviceLabels({
    this.caption,
    this.number,
    this.contactImage,
    this.automaticImageAnchor,
    Map<String, PinLabel> pins = const {},
  }) : pins = Map.unmodifiable({
         for (final e in pins.entries)
           if (!e.value.automatic) e.key: e.value,
       });
  final Vec2? caption;
  final Vec2? number;
  final ContactImageSettings? contactImage;
  final Vec2? automaticImageAnchor;
  Vec2? get imageAnchor => contactImage?.anchor ?? automaticImageAnchor;
  final Map<String, PinLabel> pins;
  bool get automatic =>
      caption == null &&
      number == null &&
      contactImage == null &&
      automaticImageAnchor == null &&
      pins.isEmpty;

  DeviceLabels positionImage(ContactImageSettings? settings, Vec2? anchor) =>
      copyWith(
        contactImage: settings?.copyWith(anchor: anchor),
        automaticImageAnchor: settings == null ? anchor : null,
      );

  DeviceLabels copyWith({
    Object? caption = unchanged,
    Object? number = unchanged,
    Object? contactImage = unchanged,
    Object? automaticImageAnchor = unchanged,
    Map<String, PinLabel>? pins,
  }) => DeviceLabels(
    caption: identical(caption, unchanged) ? this.caption : caption as Vec2?,
    number: identical(number, unchanged) ? this.number : number as Vec2?,
    contactImage:
        identical(contactImage, unchanged)
            ? this.contactImage
            : contactImage as ContactImageSettings?,
    automaticImageAnchor:
        identical(automaticImageAnchor, unchanged)
            ? this.automaticImageAnchor
            : automaticImageAnchor as Vec2?,
    pins: pins ?? this.pins,
  );

  Map<String, Object?> toJson() => {
    if (caption != null) 'caption': caption!.toJson(),
    if (number != null) 'number': number!.toJson(),
    if (contactImage != null) 'contactImage': contactImage!.toJson(),
    if (automaticImageAnchor != null)
      'automaticImageAnchor': automaticImageAnchor!.toJson(),
    if (pins.isNotEmpty)
      'pins': pins.map((key, label) => MapEntry(key, label.toJson())),
  };
  factory DeviceLabels.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaLabels,
      allowed: const {
        'caption',
        'number',
        'pins',
        'contactImage',
        'automaticImageAnchor',
      },
    );
    final pins = jsonObject(map['pins'] ?? const {}, Msg.schemaLabels);
    if (pins.length > 256) {
      throw const EcadException(Msg.invalidLabelAnchor, code: 'invalid_label');
    }
    return DeviceLabels(
      caption: map['caption'] == null ? null : Vec2.fromJson(map['caption']),
      number: map['number'] == null ? null : Vec2.fromJson(map['number']),
      contactImage:
          map.containsKey('contactImage')
              ? ContactImageSettings.fromJson(map['contactImage'])
              : null,
      automaticImageAnchor:
          map.containsKey('automaticImageAnchor')
              ? Vec2.fromJson(map['automaticImageAnchor'])
              : null,
      pins: pins.map((key, value) => MapEntry(key, PinLabel.fromJson(value))),
    );
  }
}

class ManualPorts {
  const ManualPorts.none() : ids = const {};
  ManualPorts(Iterable<String> names) : ids = Set.unmodifiable(names);
  final Set<String> ids;

  factory ManualPorts.read(Map<String, Object?> map) {
    if (!map.containsKey('manualPorts')) return const ManualPorts.none();
    final list = jsonList(map, 'manualPorts', max: ProjectLimits.maxPorts);
    if (list.any(
          (id) => id is! String || !ProjectLimits.identifier.hasMatch(id),
        ) ||
        list.toSet().length != list.length) {
      throw const EcadException(
        Msg.blockPortIdsMustBeDistinctValid,
        code: 'invalid_port',
      );
    }
    return ManualPorts(list.cast<String>());
  }
}

class Device {
  const Device({
    required this.id,
    this.properties = const PropertyBag.empty(),
    this.captionOverride,
    required this.componentId,
    required this.functionId,
    required this.symbol,
    required this.position,
    this.rotation = 0,
    this.mirrored = false,
    this.labels = const DeviceLabels.automatic(),
    this.manualPorts = const ManualPorts.none(),
    this.mode = OccurrenceMode.wiring,
    this.isMainFunction = false,
    bool preferred = false,
    this.showReferences,
  }) : preferred = isMainFunction || preferred;
  final String id;
  final PropertyBag properties;
  final CaptionLayout? captionOverride;
  final String componentId;
  final String functionId;
  final SymbolSpec symbol;
  final Vec2 position;
  final double rotation;
  final bool mirrored;
  final DeviceLabels labels;
  final ManualPorts manualPorts;
  SymbolTransform get transform =>
      SymbolTransform(origin: position, rotation: rotation, mirrored: mirrored);
  final OccurrenceMode mode;
  final bool isMainFunction;
  final bool preferred;
  final bool? showReferences;
  Device copyWith({
    String? id,
    PropertyBag? properties,
    Object? captionOverride = unchanged,
    String? componentId,
    String? functionId,
    SymbolSpec? symbol,
    Vec2? position,
    double? rotation,
    bool? mirrored,
    DeviceLabels? labels,
    ManualPorts? manualPorts,
    OccurrenceMode? mode,
    bool? isMainFunction,
    bool? preferred,
    Object? showReferences = unchanged,
  }) => Device(
    id: id ?? this.id,
    properties: properties ?? this.properties,
    captionOverride:
        identical(captionOverride, unchanged)
            ? this.captionOverride
            : captionOverride as CaptionLayout?,
    componentId: componentId ?? this.componentId,
    functionId: functionId ?? this.functionId,
    symbol: symbol ?? this.symbol,
    position: position ?? this.position,
    rotation: rotation ?? this.rotation,
    mirrored: mirrored ?? this.mirrored,
    labels: labels ?? this.labels,
    manualPorts: manualPorts ?? this.manualPorts,
    mode: mode ?? this.mode,
    isMainFunction: isMainFunction ?? this.isMainFunction,
    preferred:
        preferred ??
        (this.preferred && (isMainFunction != false || !this.isMainFunction)),
    showReferences:
        identical(showReferences, unchanged)
            ? this.showReferences
            : showReferences as bool?,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    if (properties.values.isNotEmpty) 'properties': properties.toJson(),
    if (captionOverride != null) 'captionOverride': captionOverride!.toJson(),
    'componentId': componentId,
    'functionId': functionId,
    'symbol': symbol.toJson(),
    'position': position.toJson(),
    'rotation': rotation,
    if (mirrored) 'mirrored': true,
    if (!labels.automatic) 'labels': labels.toJson(),
    if (manualPorts.ids.isNotEmpty) 'manualPorts': manualPorts.ids.toList(),
    'mode': mode.name,
    'isMainFunction': isMainFunction,
    if (preferred && !isMainFunction) 'preferred': true,
    if (showReferences != null) 'showReferences': showReferences,
  };
  factory Device.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaDevice,
      allowed: const {
        'id',
        'properties',
        'captionOverride',
        'componentId',
        'functionId',
        'symbol',
        'position',
        'rotation',
        'mirrored',
        'labels',
        'manualPorts',
        'mode',
        'isMainFunction',
        'preferred',
        'showReferences',
      },
    );
    return Device(
      id: jsonString(map, 'id', max: 128),
      properties: PropertyBag.fromJson(map['properties']),
      captionOverride:
          map.containsKey('captionOverride')
              ? CaptionLayout.fromJson(map['captionOverride'])
              : null,
      componentId: jsonString(map, 'componentId', max: 128),
      functionId: jsonString(map, 'functionId', max: 128),
      symbol: SymbolSpec.fromJson(map['symbol']),
      position: Vec2.fromJson(map['position']),
      rotation: jsonNumber(map, 'rotation', fallback: 0),
      mirrored: jsonBool(map, 'mirrored', fallback: false),
      manualPorts: ManualPorts.read(map),
      labels:
          map.containsKey('labels')
              ? DeviceLabels.fromJson(map['labels'])
              : const DeviceLabels.automatic(),
      mode: jsonEnum(map, 'mode', OccurrenceMode.values),
      isMainFunction: jsonBool(map, 'isMainFunction', fallback: false),
      preferred: jsonBool(map, 'preferred', fallback: false),
      showReferences: _optionalBool(map, 'showReferences'),
    );
  }
  CaptionKind get captionKind => kind ?? CaptionKind.portBlock;
  DeviceKind? get kind => switch (symbol) {
    BuiltinSymbolSpec(:final resolvedKind) => resolvedKind,
    TerminalSymbolSpec() => DeviceKind.terminal,
    PortBlockSpec() => null,
  };
}

Map<String, String> jsonStringMap(
  Object? value,
  int max, {
  int maxLength = 128,
}) {
  final map = jsonObject(value, Msg.schemaBindings);
  if (map.length > max)
    throw const EcadException(Msg.tooManyBindings, code: 'limit_exceeded');
  return map.map(
    (k, v) => MapEntry(
      jsonString({'key': k}, 'key', max: 128),
      jsonString({'value': v}, 'value', max: maxLength),
    ),
  );
}

T? findById<T>(Iterable<T> values, String id, String Function(T) key) {
  for (final value in values) {
    if (key(value) == id) return value;
  }
  return null;
}

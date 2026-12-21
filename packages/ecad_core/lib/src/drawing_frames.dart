// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as raster;

import 'graphics.dart' show validatedPngBytes;

import 'model.dart';
import 'print_metrics.dart';
import 'print_text.dart';
import 'resolver.dart';

part 'frame_grid.dart';
part 'frame_text.dart';

abstract final class FrameLimits {
  static const templates = 128;
  static const logoBytes = 384 * 1024;
  static const logoChars = logoBytes ~/ 3 * 4;
  static const logoPixels = 1024 * 1024;
  static const fields = 128;
  static const lines = 256;
  static const text = 2048;
  static const templateText = 32768;
  static const documentFields = 64;
  static const documentKey = 64;
  static const documentText = 32768;
  static const projectText = 1024 * 1024;
  static const zones = 100;
  static const minZoneFontMm = 2.0;
  static const dimensionMm = 10000.0;
  static const fontSizeMm = 50.0;
  static const strokeWidthMm = 10.0;
}

enum FrameMode { inherit, template, none }

enum FrameTextAlign { left, center, right }

enum FrameTextOverflow { wrap, shrink }

class FrameTitleSources {
  const FrameTitleSources.empty() : byType = const {};
  FrameTitleSources(Map<SheetType, String?> ids)
    : byType = Map.unmodifiable(ids) {
    for (final id in byType.values) {
      if (id != null && !_identifier.hasMatch(id)) {
        _fail(
          Msg.aTemplateChoiceRequiresAValidTemplate,
          'invalid_frame_choice',
        );
      }
    }
  }

  // An explicit null suppresses the title block. Missing types use the frame's own block.
  final Map<SheetType, String?> byType;

  Map<String, Object?> toJson() => {
    for (final entry in byType.entries) entry.key.name: entry.value,
  };

  factory FrameTitleSources.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.schemaFrameChoice,
      allowed: {for (final t in SheetType.values) t.name},
    );
    return FrameTitleSources({
      for (final type in SheetType.values)
        if (m.containsKey(type.name))
          type:
              m[type.name] == null ? null : jsonString(m, type.name, max: 128),
    });
  }
}

class FrameChoice {
  const FrameChoice.inherit({this.border, this.titleBlock, this.zones})
    : titles = const FrameTitleSources.empty(),
      mode = FrameMode.inherit,
      templateId = null;
  const FrameChoice.template(
    this.templateId, {
    this.titles = const FrameTitleSources.empty(),
    this.border,
    this.titleBlock,
    this.zones,
  }) : mode = FrameMode.template;
  const FrameChoice.none()
    : titles = const FrameTitleSources.empty(),
      mode = FrameMode.none,
      templateId = null,
      border = null,
      titleBlock = null,
      zones = null;

  final FrameMode mode;
  final FrameTitleSources titles;
  final String? templateId;
  final bool? border;
  final bool? titleBlock;
  final bool? zones;

  FrameChoice copyWith({
    FrameMode? mode,
    FrameTitleSources? titles,
    Object? templateId = unchanged,
    Object? border = unchanged,
    Object? titleBlock = unchanged,
    Object? zones = unchanged,
  }) {
    final nextMode = mode ?? this.mode;
    final id =
        identical(templateId, unchanged)
            ? this.templateId
            : templateId as String?;
    final b = identical(border, unchanged) ? this.border : border as bool?;
    final t =
        identical(titleBlock, unchanged)
            ? this.titleBlock
            : titleBlock as bool?;
    final z = identical(zones, unchanged) ? this.zones : zones as bool?;
    return switch (nextMode) {
      FrameMode.none => const FrameChoice.none(),
      FrameMode.inherit => FrameChoice.inherit(
        border: b,
        titleBlock: t,
        zones: z,
      ),
      FrameMode.template => FrameChoice.template(
        id,
        titles: titles ?? this.titles,
        border: b,
        titleBlock: t,
        zones: z,
      ),
    };
  }

  void validate({bool projectDefault = false}) {
    if (projectDefault && mode == FrameMode.inherit) {
      _fail(Msg.theProjectFrameCannotInherit, 'invalid_frame_choice');
    }
    if (mode == FrameMode.template && !_identifier.hasMatch(templateId ?? '')) {
      _fail(Msg.aTemplateChoiceRequiresAValidTemplate, 'invalid_frame_choice');
    }
  }

  Map<String, Object?> toJson() => {
    'mode': mode.name,
    if (templateId != null) 'templateId': templateId,
    if (titles.byType.isNotEmpty) 'titleBlocks': titles.toJson(),
    if (border != null) 'border': border,
    if (titleBlock != null) 'titleBlock': titleBlock,
    if (zones != null) 'zones': zones,
  };

  factory FrameChoice.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.schemaFrameChoice,
      allowed: const {
        'mode',
        'templateId',
        'titleBlocks',
        'border',
        'titleBlock',
        'zones',
      },
    );
    final mode = _enum(m, 'mode', FrameMode.values);
    if ((mode != FrameMode.template &&
            (m.containsKey('templateId') || m.containsKey('titleBlocks'))) ||
        (mode == FrameMode.none && m.keys.any((k) => k != 'mode'))) {
      _fail(
        Msg.frameChoiceContainsPropertiesIncompatibleWithIts,
        'invalid_frame_choice',
      );
    }
    bool? part(String key) =>
        !m.containsKey(key) || m[key] == null
            ? null
            : jsonBool(m, key, fallback: true);
    final result = switch (mode) {
      FrameMode.none => const FrameChoice.none(),
      FrameMode.inherit => FrameChoice.inherit(
        border: part('border'),
        titleBlock: part('titleBlock'),
        zones: part('zones'),
      ),
      FrameMode.template => FrameChoice.template(
        jsonString(m, 'templateId', max: 128),
        titles:
            m.containsKey('titleBlocks')
                ? FrameTitleSources.fromJson(m['titleBlocks'])
                : const FrameTitleSources.empty(),
        border: part('border'),
        titleBlock: part('titleBlock'),
        zones: part('zones'),
      ),
    };
    result.validate();
    return result;
  }
}

class FrameMargins {
  const FrameMargins({
    this.left = 10,
    this.top = 10,
    this.right = 10,
    this.bottom = 10,
  });
  final double left, top, right, bottom;
  FrameMargins copyWith({
    double? left,
    double? top,
    double? right,
    double? bottom,
  }) => FrameMargins(
    left: left ?? this.left,
    top: top ?? this.top,
    right: right ?? this.right,
    bottom: bottom ?? this.bottom,
  );
  Map<String, Object?> toJson() => {
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
  };
  factory FrameMargins.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.schemaFrameMargins,
      allowed: const {'left', 'top', 'right', 'bottom'},
    );
    return FrameMargins(
      left: jsonNumber(m, 'left'),
      top: jsonNumber(m, 'top'),
      right: jsonNumber(m, 'right'),
      bottom: jsonNumber(m, 'bottom'),
    );
  }
}

class RectMm {
  const RectMm({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });
  final double x, y, width, height;
  double get right => x + width;
  double get bottom => y + height;
  Vec2 get topLeft => Vec2(x, y);
  Vec2 get bottomRight => Vec2(right, bottom);
  RectMm copyWith({double? x, double? y, double? width, double? height}) =>
      RectMm(
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
      );
  RectMm translated(Vec2 delta) => copyWith(x: x + delta.x, y: y + delta.y);
  Map<String, Object?> toJson() => {
    'x': x,
    'y': y,
    'width': width,
    'height': height,
  };
  factory RectMm.fromJson(Object? value) {
    final r = RectUnits.fromJson(value);
    return RectMm(x: r.x, y: r.y, width: r.width, height: r.height);
  }
}

class FrameLine {
  const FrameLine(this.from, this.to);
  final Vec2 from, to;
  FrameLine copyWith({Vec2? from, Vec2? to}) =>
      FrameLine(from ?? this.from, to ?? this.to);
  Map<String, Object?> toJson() => {'from': from.toJson(), 'to': to.toJson()};
  factory FrameLine.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.schemaFrameLine,
      allowed: const {'from', 'to'},
    );
    return FrameLine(Vec2.fromJson(m['from']), Vec2.fromJson(m['to']));
  }
}

enum FrameNumbering { sheet, project, function, location, product }

enum FramePitch {
  custom(0),
  mm25(25),
  mm40(40),
  mm50(50);

  const FramePitch(this.mm);
  final int mm;
}

class FrameZones {
  const FrameZones({
    this.pitch = FramePitch.custom,
    this.numbering = FrameNumbering.sheet,
    this.columns = 5,
    this.rows = 4,
    this.bandMm = 5,
    this.tickMm = 2,
    this.fontSizeMm = 2.5,
  });
  final FramePitch pitch;
  final FrameNumbering numbering;
  final int columns, rows;
  final double bandMm, tickMm, fontSizeMm;
  FrameZones copyWith({
    FramePitch? pitch,
    FrameNumbering? numbering,
    int? columns,
    int? rows,
    double? bandMm,
    double? tickMm,
    double? fontSizeMm,
  }) => FrameZones(
    pitch:
        pitch ??
        (columns != null || rows != null ? FramePitch.custom : this.pitch),
    numbering: numbering ?? this.numbering,
    columns: columns ?? this.columns,
    rows: rows ?? this.rows,
    bandMm: bandMm ?? this.bandMm,
    tickMm: tickMm ?? this.tickMm,
    fontSizeMm: fontSizeMm ?? this.fontSizeMm,
  );
  Map<String, Object?> toJson() => {
    if (pitch != FramePitch.custom) 'pitch': pitch.name,
    if (numbering != FrameNumbering.sheet) 'numbering': numbering.name,
    'columns': columns,
    'rows': rows,
    'bandMm': bandMm,
    'tickMm': tickMm,
    'fontSizeMm': fontSizeMm,
  };
  factory FrameZones.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.schemaFrameZones,
      allowed: const {
        'pitch',
        'numbering',
        'columns',
        'rows',
        'bandMm',
        'tickMm',
        'fontSizeMm',
      },
    );
    return FrameZones(
      pitch:
          m.containsKey('pitch')
              ? _enum(m, 'pitch', FramePitch.values)
              : FramePitch.custom,
      numbering:
          m.containsKey('numbering')
              ? _enum(m, 'numbering', FrameNumbering.values)
              : FrameNumbering.sheet,
      columns: jsonInteger(m, 'columns', max: FrameLimits.zones),
      rows: jsonInteger(m, 'rows', max: FrameLimits.zones),
      bandMm: jsonNumber(m, 'bandMm'),
      tickMm: jsonNumber(m, 'tickMm'),
      fontSizeMm: jsonNumber(m, 'fontSizeMm'),
    );
  }
}

class FrameField {
  const FrameField({
    required this.id,
    required this.rectMm,
    required this.text,
    this.fontSizeMm = 3,
    this.minFontSizeMm = 2,
    this.bold = false,
    this.align = FrameTextAlign.left,
    this.overflow = FrameTextOverflow.shrink,
  });
  final String id;
  final RectMm rectMm;
  final String text;
  final double fontSizeMm, minFontSizeMm;
  final bool bold;
  final FrameTextAlign align;
  final FrameTextOverflow overflow;
  FrameField copyWith({
    String? id,
    RectMm? rectMm,
    String? text,
    double? fontSizeMm,
    double? minFontSizeMm,
    bool? bold,
    FrameTextAlign? align,
    FrameTextOverflow? overflow,
  }) => FrameField(
    id: id ?? this.id,
    rectMm: rectMm ?? this.rectMm,
    text: text ?? this.text,
    fontSizeMm: fontSizeMm ?? this.fontSizeMm,
    minFontSizeMm: minFontSizeMm ?? this.minFontSizeMm,
    bold: bold ?? this.bold,
    align: align ?? this.align,
    overflow: overflow ?? this.overflow,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'rectMm': rectMm.toJson(),
    'text': text,
    'fontSizeMm': fontSizeMm,
    'minFontSizeMm': minFontSizeMm,
    'bold': bold,
    'align': align.name,
    'overflow': overflow.name,
  };
  factory FrameField.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.schemaFrameField,
      allowed: const {
        'id',
        'rectMm',
        'text',
        'fontSizeMm',
        'minFontSizeMm',
        'bold',
        'align',
        'overflow',
      },
    );
    return FrameField(
      id: jsonString(m, 'id', max: 128),
      rectMm: RectMm.fromJson(m['rectMm']),
      text: jsonString(m, 'text', max: FrameLimits.text),
      fontSizeMm: jsonNumber(m, 'fontSizeMm'),
      minFontSizeMm: jsonNumber(m, 'minFontSizeMm'),
      bold: jsonBool(m, 'bold', fallback: false),
      align: _enum(m, 'align', FrameTextAlign.values),
      overflow: _enum(m, 'overflow', FrameTextOverflow.values),
    );
  }
}

class FrameLogo {
  FrameLogo._(this.rectMm, this.imageData, this.aspectRatio, this.bytes);

  factory FrameLogo({required RectMm rectMm, required String imageData}) {
    if (imageData.length > FrameLimits.logoChars) {
      _fail(Msg.embeddedImageExceedsTheByteLimit, 'limit_exceeded');
    }
    final bytes = validatedPngBytes(imageData);
    final data = ByteData.sublistView(bytes);
    final width = data.getUint32(16), height = data.getUint32(20);
    if (width * height > FrameLimits.logoPixels) {
      _fail(Msg.imageDataMustBeRawBase64Containing, 'invalid_image');
    }
    var pixels = false;
    for (var i = 33; i + 12 <= bytes.length;) {
      final length = data.getUint32(i);
      if (length > bytes.length - i - 12) break;
      final type = String.fromCharCodes(bytes, i + 4, i + 8);
      i += length + 12;
      if (type == 'IHDR') break;
      if (type == 'IDAT' && length > 0) pixels = true;
      if (type == 'IEND' && length == 0 && pixels && i == bytes.length) {
        raster.Image? image;
        try {
          image = raster.decodePng(bytes, frame: 0);
        } on Object {
          _fail(Msg.invalidFrameLogo, 'invalid_image');
        }
        if (image == null || image.width != width || image.height != height) {
          _fail(Msg.invalidFrameLogo, 'invalid_image');
        }
        return FrameLogo._(
          rectMm,
          imageData,
          width / height,
          bytes.asUnmodifiableView(),
        );
      }
    }
    _fail(Msg.imageDataMustBeRawBase64Containing, 'invalid_image');
  }

  final RectMm rectMm;
  final String imageData;
  final double aspectRatio;
  final Uint8List bytes;

  FrameLogo withRect(RectMm value) =>
      FrameLogo._(value, imageData, aspectRatio, bytes);

  RectMm get fitted {
    final r = rectMm;
    final width =
        r.width > r.height * aspectRatio ? r.height * aspectRatio : r.width;
    final height = width / aspectRatio;
    return RectMm(
      x: r.x + (r.width - width) / 2,
      y: r.y + (r.height - height) / 2,
      width: width,
      height: height,
    );
  }

  Map<String, Object?> toJson() => {
    'rectMm': rectMm.toJson(),
    'imageData': imageData,
  };
  factory FrameLogo.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.schemaTitleBlock,
      allowed: const {'rectMm', 'imageData'},
    );
    return FrameLogo(
      rectMm: RectMm.fromJson(m['rectMm']),
      imageData: jsonString(m, 'imageData', max: FrameLimits.logoChars),
    );
  }
}

class FrameTitleBlock {
  FrameTitleBlock({
    required this.widthMm,
    required this.heightMm,
    this.logo,
    this.projectLogoRectMm,
    List<FrameLine> lines = const [],
    List<FrameField> fields = const [],
  }) : lines = List.unmodifiable(lines),
       fields = List.unmodifiable(fields);
  final double widthMm, heightMm;
  final FrameLogo? logo;
  final RectMm? projectLogoRectMm;
  RectMm? get logoRectMm => logo?.rectMm ?? projectLogoRectMm;
  final List<FrameLine> lines;
  final List<FrameField> fields;
  FrameTitleBlock copyWith({
    double? widthMm,
    double? heightMm,
    Object? logo = unchanged,
    Object? projectLogoRectMm = unchanged,
    List<FrameLine>? lines,
    List<FrameField>? fields,
  }) => FrameTitleBlock(
    widthMm: widthMm ?? this.widthMm,
    heightMm: heightMm ?? this.heightMm,
    logo: identical(logo, unchanged) ? this.logo : logo as FrameLogo?,
    projectLogoRectMm:
        identical(projectLogoRectMm, unchanged)
            ? this.projectLogoRectMm
            : projectLogoRectMm as RectMm?,
    lines: lines ?? this.lines,
    fields: fields ?? this.fields,
  );
  Map<String, Object?> toJson() => {
    'widthMm': widthMm,
    'heightMm': heightMm,
    if (logo != null) 'logo': logo!.toJson(),
    if (projectLogoRectMm != null)
      'projectLogoRectMm': projectLogoRectMm!.toJson(),
    'lines': lines.map((v) => v.toJson()).toList(),
    'fields': fields.map((v) => v.toJson()).toList(),
  };
  factory FrameTitleBlock.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.schemaTitleBlock,
      allowed: const {
        'widthMm',
        'heightMm',
        'lines',
        'fields',
        'logo',
        'projectLogoRectMm',
      },
    );
    return FrameTitleBlock(
      logo: m.containsKey('logo') ? FrameLogo.fromJson(m['logo']) : null,
      projectLogoRectMm:
          m.containsKey('projectLogoRectMm')
              ? RectMm.fromJson(m['projectLogoRectMm'])
              : null,
      widthMm: jsonNumber(m, 'widthMm'),
      heightMm: jsonNumber(m, 'heightMm'),
      lines:
          jsonList(
            m,
            'lines',
            max: FrameLimits.lines,
          ).map(FrameLine.fromJson).toList(),
      fields:
          jsonList(
            m,
            'fields',
            max: FrameLimits.fields,
          ).map(FrameField.fromJson).toList(),
    );
  }
}

class FrameTemplate {
  FrameTemplate({
    required this.id,
    required this.name,
    required this.titleBlock,
    this.marginsMm = const FrameMargins(),
    this.contentPaddingMm = 3,
    this.strokeWidthMm = 0.35,
    this.zones = const FrameZones(),
  });
  final String id, name;
  final FrameMargins marginsMm;
  final double contentPaddingMm, strokeWidthMm;
  final FrameZones zones;
  final FrameTitleBlock titleBlock;
  FrameTemplate copyWith({
    String? id,
    String? name,
    FrameMargins? marginsMm,
    double? contentPaddingMm,
    double? strokeWidthMm,
    FrameZones? zones,
    FrameTitleBlock? titleBlock,
  }) => FrameTemplate(
    id: id ?? this.id,
    name: name ?? this.name,
    marginsMm: marginsMm ?? this.marginsMm,
    contentPaddingMm: contentPaddingMm ?? this.contentPaddingMm,
    strokeWidthMm: strokeWidthMm ?? this.strokeWidthMm,
    zones: zones ?? this.zones,
    titleBlock: titleBlock ?? this.titleBlock,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'marginsMm': marginsMm.toJson(),
    'contentPaddingMm': contentPaddingMm,
    'strokeWidthMm': strokeWidthMm,
    'zones': zones.toJson(),
    'titleBlock': titleBlock.toJson(),
  };
  factory FrameTemplate.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.schemaFrameTemplate,
      allowed: const {
        'id',
        'name',
        'marginsMm',
        'contentPaddingMm',
        'strokeWidthMm',
        'zones',
        'titleBlock',
      },
    );
    final result = FrameTemplate(
      id: jsonString(m, 'id', max: 128),
      name: jsonString(m, 'name'),
      marginsMm: FrameMargins.fromJson(m['marginsMm']),
      contentPaddingMm: jsonNumber(m, 'contentPaddingMm'),
      strokeWidthMm: jsonNumber(m, 'strokeWidthMm'),
      zones: FrameZones.fromJson(m['zones']),
      titleBlock: FrameTitleBlock.fromJson(m['titleBlock']),
    );
    result.validate();
    return result;
  }

  void validate() {
    if (!_identifier.hasMatch(id) || !_text(name, 200) || name.trim().isEmpty) {
      _fail(Msg.invalidFrameTemplateIdentity(id), 'invalid_frame_template');
    }
    if (![
          marginsMm.left,
          marginsMm.top,
          marginsMm.right,
          marginsMm.bottom,
          contentPaddingMm,
        ].every(_nonnegative) ||
        !_positive(strokeWidthMm, FrameLimits.strokeWidthMm) ||
        !_positive(titleBlock.widthMm) ||
        !_positive(titleBlock.heightMm)) {
      _fail(Msg.invalidDimensionsInFrameTemplate(id));
    }
    final z = zones;
    if (z.columns < 1 ||
        z.columns > FrameLimits.zones ||
        z.rows < 1 ||
        z.rows > FrameLimits.zones ||
        !_positive(z.bandMm) ||
        !_positive(z.tickMm) ||
        z.tickMm > z.bandMm ||
        !_positive(z.fontSizeMm, FrameLimits.fontSizeMm) ||
        z.fontSizeMm < FrameLimits.minZoneFontMm ||
        z.fontSizeMm > z.bandMm) {
      _fail(Msg.invalidZonesInFrameTemplate(id));
    }
    if (titleBlock.lines.length > FrameLimits.lines ||
        titleBlock.fields.length > FrameLimits.fields) {
      _fail(Msg.tooManyTitleBlockItemsIn(id), 'limit_exceeded');
    }
    bool inside(Vec2 p) =>
        p.x.isFinite &&
        p.y.isFinite &&
        p.x >= 0 &&
        p.y >= 0 &&
        p.x <= titleBlock.widthMm &&
        p.y <= titleBlock.heightMm;
    if (titleBlock.logo != null && titleBlock.projectLogoRectMm != null) {
      _fail(Msg.invalidFrameFieldGeometry(id, 'logo'));
    }
    if (titleBlock.logoRectMm case final r?) {
      if (!_positive(r.width) ||
          !_positive(r.height) ||
          !inside(r.topLeft) ||
          !inside(r.bottomRight)) {
        _fail(Msg.invalidFrameFieldGeometry(id, 'logo'));
      }
    }
    for (final l in titleBlock.lines) {
      if (!inside(l.from) || !inside(l.to) || l.from == l.to)
        _fail(Msg.invalidTitleBlockLineIn(id));
    }
    final ids = <String>{};
    var textSize = name.length;
    for (final f in titleBlock.fields) {
      if (!_identifier.hasMatch(f.id) || !ids.add(f.id))
        _fail(Msg.invalidFrameFieldId(f.id, id), 'invalid_frame_template');
      if (!_positive(f.rectMm.width) ||
          !_positive(f.rectMm.height) ||
          !inside(f.rectMm.topLeft) ||
          !inside(f.rectMm.bottomRight) ||
          !_positive(f.fontSizeMm, FrameLimits.fontSizeMm) ||
          !_positive(f.minFontSizeMm, FrameLimits.fontSizeMm) ||
          f.minFontSizeMm > f.fontSizeMm) {
        _fail(Msg.invalidFrameFieldGeometry(id, f.id));
      }
      validateFrameText(f.text);
      textSize += f.text.length;
    }
    if (textSize > FrameLimits.templateText)
      _fail(Msg.frameTemplateTextBudgetExceeded, 'limit_exceeded');
  }
}

abstract final class FrameTemplates {
  static const builtinId = 'frame.generic.v1';
  static final builtin = FrameTemplate(
    id: builtinId,
    name: 'Generic',
    zones: const FrameZones(pitch: FramePitch.mm40, columns: 10, rows: 7),
    titleBlock: FrameTitleBlock(
      widthMm: 180,
      heightMm: 36,
      lines: const [
        FrameLine(Vec2(0, 12), Vec2(180, 12)),
        FrameLine(Vec2(0, 24), Vec2(180, 24)),
        FrameLine(Vec2(110, 12), Vec2(110, 36)),
      ],
      fields: const [
        FrameField(
          id: 'project',
          rectMm: RectMm(x: 2, y: 2, width: 176, height: 8),
          text: '{{caption.project}}: {{project.name}}',
          fontSizeMm: 4,
          bold: true,
        ),
        FrameField(
          id: 'sheet',
          rectMm: RectMm(x: 2, y: 14, width: 106, height: 8),
          text: '{{caption.sheet}}: {{sheet.name}}',
        ),
        FrameField(
          id: 'page',
          rectMm: RectMm(x: 112, y: 14, width: 66, height: 8),
          text: '{{page.number}} · {{page.index}} / {{page.count}}',
        ),
        FrameField(
          id: 'author',
          rectMm: RectMm(x: 2, y: 26, width: 106, height: 8),
          text: '{{document.drawnBy}}  {{document.issueDate}}',
        ),
        FrameField(
          id: 'revision',
          rectMm: RectMm(x: 112, y: 26, width: 66, height: 8),
          text: '{{document.drawingRevision}}  {{view.scale}}',
        ),
      ],
    ),
  );
}

abstract final class FrameTemplateCodec {
  static const format = 'open-ecad-frame-template';
  static const formatVersion = 1;
  static Map<String, Object?> toJson(FrameTemplate template) {
    template.validate();
    return {
      'format': format,
      'formatVersion': formatVersion,
      'template': template.toJson(),
    };
  }

  static FrameTemplate fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.schemaFrameTemplateEnvelope,
      allowed: const {'format', 'formatVersion', 'template'},
    );
    if (m['format'] != format ||
        m['formatVersion'] is! int ||
        m['formatVersion'] != formatVersion) {
      _fail(Msg.unsupportedFrameTemplateFormat, 'unsupported_format');
    }
    return FrameTemplate.fromJson(m['template']);
  }

  static String encode(FrameTemplate template) => jsonEncode(toJson(template));
  static FrameTemplate decode(String text) {
    if (text.length > 1024 * 1024)
      _fail(Msg.frameDefinitionIsTooLarge, 'limit_exceeded');
    return fromJson(jsonDecode(text));
  }
}

const frameBuiltinBindings = <String>{
  'caption.project',
  'caption.sheet',
  'project.name',
  'project.description',
  'project.sheetCount',
  'sheet.previous',
  'sheet.next',
  'sheet.structure',
  'frame.firstColumn',
  'frame.lastColumn',
  'frame.columnCount',
  'frame.rowCount',
  'sheet.name',
  'sheet.number',
  'sheet.designation',
  'sheet.documentCode',
  'sheet.type',
  'page.number',
  'page.index',
  'page.count',
  'page.inSheet',
  'page.sheetCount',
  'view.scale',
};
final _identifier = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}$');
final _documentKey = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,63}$');
final _token = RegExp(r'\{\{([^{}]+)\}\}');

void validateFrameText(String text) {
  if (!_text(text, FrameLimits.text))
    _fail(Msg.frameTextExceedsItsBudget, 'limit_exceeded');
  for (final match in _token.allMatches(text)) {
    final key = match[1]!;
    if (!frameBuiltinBindings.contains(key) &&
        !(key.startsWith('document.') &&
            _documentKey.hasMatch(key.substring(9)))) {
      _fail(Msg.unknownFrameBinding(key), 'invalid_frame_binding');
    }
  }
  final literal = text.replaceAll(_token, '');
  if (literal.contains('{{') || literal.contains('}}'))
    _fail(Msg.malformedFrameBinding, 'invalid_frame_binding');
}

void validateDocumentFields(Map<String, String> fields) {
  var size = 0;
  if (fields.length > FrameLimits.documentFields)
    _fail(Msg.tooManyDocumentFields, 'limit_exceeded');
  for (final entry in fields.entries) {
    if (!_documentKey.hasMatch(entry.key) ||
        !_text(entry.value, FrameLimits.text)) {
      _fail(Msg.invalidDocumentField(entry.key), 'invalid_document_fields');
    }
    size += entry.key.length + entry.value.length;
  }
  if (size > FrameLimits.documentText)
    _fail(Msg.documentFieldTextBudgetExceeded, 'limit_exceeded');
}

Map<String, String> decodeDocumentFields(Object? value) {
  final m = jsonObject(value, Msg.schemaDocumentFields);
  if (m.length > FrameLimits.documentFields)
    _fail(Msg.tooManyDocumentFields, 'limit_exceeded');
  final fields = m.map(
    (key, value) => MapEntry(key, jsonString(m, key, max: FrameLimits.text)),
  );
  validateDocumentFields(fields);
  return Map.unmodifiable(fields);
}

class ResolvedFrame {
  const ResolvedFrame(
    this.template, {
    this.border = true,
    this.titleBlock = true,
    this.zones = true,
    this.columnOffset = 0,
    this.titleSource,
    this.projectLogo,
  });
  final FrameTemplate template;
  final bool border, titleBlock, zones;
  final int columnOffset;
  final FrameTemplate? titleSource;
  final FrameLogo? projectLogo;
}

ResolvedFrame? resolveSheetFrame(EcadProject project, Sheet sheet) {
  final frame = _resolveFrame(project, sheet);
  if (frame == null ||
      !frame.zones ||
      frame.template.zones.numbering == FrameNumbering.sheet)
    return frame;
  final offsets = _offsets[project] ??= _columnOffsets(project);
  return ResolvedFrame(
    frame.template,
    border: frame.border,
    titleBlock: frame.titleBlock,
    columnOffset: offsets[sheet.id] ?? 0,
    titleSource: frame.titleSource,
    projectLogo: frame.projectLogo,
  );
}

ResolvedFrame? _resolveFrame(EcadProject project, Sheet sheet) {
  project.defaultFrame.validate(projectDefault: true);
  sheet.frame.validate();
  final choice =
      sheet.frame.mode == FrameMode.inherit
          ? project.defaultFrame
          : sheet.frame;
  if (choice.mode == FrameMode.none) return null;
  final matches = project.frameTemplates.where(
    (t) => t.id == choice.templateId,
  );
  if (matches.isEmpty)
    _fail(
      Msg.unknownFrameTemplate(choice.templateId!),
      'missing_frame_template',
    );
  if (matches.length != 1)
    _fail(Msg.duplicateFrameTemplate(choice.templateId!), 'duplicate_id');
  final overrides =
      sheet.frame.mode == FrameMode.inherit ? sheet.frame : choice;
  final titles = choice.titles.byType;
  final sourceId = titles[sheet.type];
  final source = sourceId == null ? null : project.frameTemplateById(sourceId);
  if (sourceId != null && source == null) {
    _fail(Msg.unknownFrameTemplate(sourceId), 'missing_frame_template');
  }
  final suppressed = titles.containsKey(sheet.type) && sourceId == null;
  return ResolvedFrame(
    matches.single,
    titleSource: source,
    projectLogo: switch (project.defaultFrame.templateId) {
      final id?
          when (source ?? matches.single).titleBlock.projectLogoRectMm !=
              null =>
        project.frameTemplateById(id)?.titleBlock.logo,
      _ => null,
    },
    border: overrides.border ?? choice.border ?? true,
    titleBlock:
        sheet.frame.titleBlock ?? (!suppressed && (choice.titleBlock ?? true)),
    zones: overrides.zones ?? choice.zones ?? true,
  );
}

class FrameStroke {
  const FrameStroke(this.fromMm, this.toMm, this.widthMm);
  final Vec2 fromMm, toMm;
  final double widthMm;
}

class FrameGeometry {
  FrameGeometry({
    required this.paperRectMm,
    required this.contentRectMm,
    this.borderRectMm,
    this.titleBlockRectMm,
    this.logo,
    List<FrameStroke> strokesMm = const [],
    this.grid,
    this.zoneError,
    List<FrameField> zoneLabelSlots = const [],
    List<FrameField> titleFieldSlots = const [],
  }) : strokesMm = List.unmodifiable(strokesMm),
       zoneLabelSlots = List.unmodifiable(zoneLabelSlots),
       titleFieldSlots = List.unmodifiable(titleFieldSlots);
  final RectMm paperRectMm, contentRectMm;
  final RectMm? borderRectMm, titleBlockRectMm;
  final FrameLogo? logo;
  final List<FrameStroke> strokesMm;
  final FrameGrid? grid;
  final EcadException? zoneError;
  final List<FrameField> zoneLabelSlots, titleFieldSlots;
  Iterable<FrameField> get slots => zoneLabelSlots.followedBy(titleFieldSlots);
  late final _matches = {
    for (final slot in slots) slot: _token.allMatches(slot.text).toList(),
  };
  late final _inherited = Expando<Map<(FrameField, double?), FrameTextSpec>>();
  late final Set<String> bindings = Set.unmodifiable({
    for (final group in _matches.values)
      for (final match in group) match[1]!,
  });

  // One over-budget slot suppresses all text, including unrelated fields.
  late final _mayOverflow = _matches.entries.any(
    (e) => e.key.text.length + e.value.length * 8192 > FrameLimits.templateText,
  );
  Iterable<FrameField> _affected(Set<String> keys) =>
      _mayOverflow
          ? slots
          : titleFieldSlots.where(
            (s) => _matches[s]!.any((m) => keys.contains(m[1])),
          );
}

FrameGeometry layoutFrameGeometry(
  SizeMm paperSizeMm,
  ResolvedFrame? frame, {
  bool allowZoneOverflow = false,
}) {
  if (!_positive(paperSizeMm.width) || !_positive(paperSizeMm.height))
    _fail(Msg.invalidFramePaperSize);
  final paper = RectMm(
    x: 0,
    y: 0,
    width: paperSizeMm.width,
    height: paperSizeMm.height,
  );
  if (frame == null)
    return FrameGeometry(paperRectMm: paper, contentRectMm: paper);
  final t = frame.template;
  t.validate();
  final m = t.marginsMm;
  final border = _borderRect(paperSizeMm, m);
  final halfStroke = t.strokeWidthMm / 2;
  final minMargin =
      frame.zones
          ? t.zones.bandMm + halfStroke
          : (frame.border ? halfStroke : 0.0);
  if ([m.left, m.top, m.right, m.bottom].any((v) => v < minMargin) ||
      border.width <= 0 ||
      border.height <= 0) {
    _fail(Msg.frameDoesNotFitThePaperMargins(t.id));
  }
  final block = (frame.titleSource ?? t).titleBlock;
  final logo =
      block.logo ??
      (block.projectLogoRectMm == null
          ? null
          : frame.projectLogo?.withRect(block.projectLogoRectMm!));
  if (frame.titleBlock) frame.titleSource?.validate();
  final title =
      frame.titleBlock
          ? RectMm(
            x: border.right - block.widthMm,
            y: border.bottom - block.heightMm,
            width: block.widthMm,
            height: block.heightMm,
          )
          : null;
  if (title != null &&
      (title.x < border.x ||
          title.y < border.y ||
          title.x < halfStroke ||
          title.y < halfStroke ||
          title.right + halfStroke > paper.right ||
          title.bottom + halfStroke > paper.bottom))
    _fail(Msg.titleBlockDoesNotFitThePaper(t.id));
  final p = t.contentPaddingMm;
  final content = RectMm(
    x: border.x + p,
    y: border.y + p,
    width: border.width - 2 * p,
    height: (title?.y ?? border.bottom) - p - (border.y + p),
  );
  if (content.width < 1 || content.height < 1)
    _fail(Msg.frameLeavesNoUsableContentRectangle(t.id));
  final strokes = <FrameStroke>[];
  final labels = <FrameField>[];
  void line(Vec2 a, Vec2 b) => strokes.add(FrameStroke(a, b, t.strokeWidthMm));
  void outline(RectMm r) {
    line(r.topLeft, Vec2(r.right, r.y));
    line(Vec2(r.right, r.y), r.bottomRight);
    line(r.bottomRight, Vec2(r.x, r.bottom));
    line(Vec2(r.x, r.bottom), r.topLeft);
  }

  if (frame.border) outline(border);
  if (title != null) {
    outline(title);
    for (final l in block.lines) {
      line(l.from + title.topLeft, l.to + title.topLeft);
    }
  }
  final grid = frame.zones ? FrameGrid._(border, frame) : null;
  EcadException? zoneError;
  if (grid != null) {
    final z = t.zones;
    void label(String id, String text, RectMm box) {
      const minimum = FrameLimits.minZoneFontMm;
      if (!_TextMetrics(minimum, false).fits([text], box)) {
        zoneError = const EcadException(
          Msg.frameCoordinateZonesAreTooSmall,
          code: 'invalid_frame_layout',
        );
        if (!allowZoneOverflow) throw zoneError!;
      }
      labels.add(
        FrameField(
          id: id,
          rectMm: box,
          text: text,
          fontSizeMm: z.fontSizeMm,
          minFontSizeMm: minimum,
          align: FrameTextAlign.center,
        ),
      );
    }

    for (var i = 0; i < grid.columns; i++) {
      final x = grid._x.edge(i);
      final cw = grid._x.edge(i + 1) - x;
      label(
        'zone.top.$i',
        grid.column(i),
        RectMm(x: x, y: border.y - z.bandMm, width: cw, height: z.bandMm),
      );
      label(
        'zone.bottom.$i',
        grid.column(i),
        RectMm(x: x, y: border.bottom, width: cw, height: z.bandMm),
      );
      if (i > 0) {
        line(Vec2(x, border.y - z.tickMm), Vec2(x, border.y));
        line(Vec2(x, border.bottom), Vec2(x, border.bottom + z.tickMm));
      }
    }
    for (var i = 0; i < grid.rows; i++) {
      final y = grid._y.edge(i);
      final rh = grid._y.edge(i + 1) - y;
      label(
        'zone.left.$i',
        grid.row(i),
        RectMm(
          x: border.x - z.bandMm,
          y: y + (rh - z.bandMm) / 2,
          width: z.bandMm,
          height: z.bandMm,
        ),
      );
      label(
        'zone.right.$i',
        grid.row(i),
        RectMm(
          x: border.right,
          y: y + (rh - z.bandMm) / 2,
          width: z.bandMm,
          height: z.bandMm,
        ),
      );
      if (i > 0) {
        line(Vec2(border.x - z.tickMm, y), Vec2(border.x, y));
        line(Vec2(border.right, y), Vec2(border.right + z.tickMm, y));
      }
    }
  }
  RectMm fieldRect(RectMm r) {
    final box = logo?.rectMm;
    if (box != null &&
        r.y < box.bottom &&
        r.bottom > box.y &&
        r.right > box.x &&
        r.x + 1 < box.x) {
      return r.copyWith(width: box.x - r.x - 1);
    }
    return r;
  }

  return FrameGeometry(
    paperRectMm: paper,
    borderRectMm: border,
    titleBlockRectMm: title,
    logo:
        title == null
            ? null
            : logo?.withRect(logo.fitted.translated(title.topLeft)),
    contentRectMm: content,
    strokesMm: strokes,
    grid: grid,
    zoneLabelSlots: labels,
    zoneError: zoneError,
    titleFieldSlots:
        title == null
            ? const []
            : block.fields
                .map(
                  (f) => f.copyWith(
                    rectMm: fieldRect(f.rectMm).translated(title.topLeft),
                  ),
                )
                .toList(),
  );
}

class FramePageContext {
  const FramePageContext({
    required this.number,
    required this.documentIndex,
    required this.documentCount,
    this.sheetPageIndex = 1,
    this.sheetPageCount = 1,
    this.paginationPending = false,
  });
  final String number;
  final int documentIndex, documentCount, sheetPageIndex, sheetPageCount;
  final bool paginationPending;
  void validate() {
    if (!_text(number, 1024) ||
        documentIndex < 1 ||
        documentIndex > documentCount ||
        sheetPageIndex < 1 ||
        sheetPageIndex > sheetPageCount ||
        sheetPageCount > documentCount ||
        documentCount > 1000000) {
      _fail(Msg.invalidPhysicalFramePageContext, 'invalid_frame_context');
    }
  }
}

class FrameTextSpec {
  const FrameTextSpec({required this.slot, required this.text});
  final FrameField slot;
  final String text;
  String get id => slot.id;
  RectMm get rectMm => slot.rectMm;
  double get fontSizeMm => slot.fontSizeMm;
  double get minFontSizeMm => slot.minFontSizeMm;
  bool get bold => slot.bold;
  FrameTextAlign get align => slot.align;
  FrameTextOverflow get overflow => slot.overflow;
}

class FrameLayout {
  FrameLayout({required this.geometry, required List<FrameTextSpec> texts})
    : texts = List.unmodifiable(texts);
  final FrameGeometry geometry;
  final List<FrameTextSpec> texts;
  late final List<PrintedFrameField> fields = List.unmodifiable(
    texts.map(_printField),
  );
  bool sameTextAs(FrameLayout other) {
    if (texts.length == other.texts.length) {
      var equal = true;
      for (var i = 0; i < texts.length; i++) {
        final a = texts[i], b = other.texts[i];
        if (!identical(a.slot, b.slot)) {
          equal = false;
          break;
        }
        if (a.text != b.text &&
            !sameJson(_printField(a).lines, _printField(b).lines)) {
          if (texts.length == 1) return false;
          equal = false;
          break;
        }
      }
      if (equal) return true;
    }
    return sameJson(_lines, other._lines);
  }

  late final _lines = [
    for (final (index, field) in fields.indexed)
      for (final line in field.lines)
        (texts[index].rectMm.topLeft, texts[index].rectMm.bottomRight, line),
  ];
}

final _sheetOrder = Expando<Map<String, int>>();

String boundDocumentField(
  Map<String, String> fields,
  String key,
  String language,
) {
  final value = fields[key];
  if (key == 'issueDate' &&
      value != null &&
      RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    final date = DateTime.tryParse('${value}T00:00:00Z');
    if (date != null && date.toIso8601String().startsWith(value)) {
      return Msg.calendarDate(date.year, date.month, date.day).render(language);
    }
  }
  return value ?? '';
}

FrameLayout bindFrame(
  FrameGeometry geometry,
  EcadProject project,
  Sheet sheet,
  FramePageContext pageContext, {
  Set<String>? onlyBindings,
}) {
  if (geometry.zoneError case final error?) throw error;
  pageContext.validate();
  validateDocumentFields(project.documentFields);
  validateDocumentFields(sheet.documentFields);
  late final document = {...project.documentFields, ...sheet.documentFields};
  final scale = sheet.mountingView?.scaleDenominator;
  if (scale != null && !_positive(scale, ProjectLimits.maxCoordinate)) {
    _fail(Msg.invalidMountingScaleForFrameBinding, 'invalid_frame_context');
  }
  final language = project.documentLanguage;
  final grid = geometry.grid;
  late final order =
      _sheetOrder[project] ??= {
        for (final (i, s) in project.pages.indexed) s.id: i,
      };
  late final index = order[sheet.id];
  String neighbour(int delta) {
    if (index == null ||
        index + delta < 0 ||
        index + delta >= project.pages.length)
      return '';
    return fullPageDesignation(project.pages[index + delta]);
  }

  String binding(String key) => switch (key) {
    'caption.project' => Msg.projectCaption.render(language),
    'caption.sheet' => Msg.sheetCaption.render(language),
    'project.name' => project.name,
    'project.description' => project.description,
    'project.sheetCount' => '${project.pages.length}',
    'sheet.previous' => neighbour(-1),
    'sheet.next' => neighbour(1),
    'sheet.structure' => sheet.structure.prefix,
    'frame.firstColumn' => grid?.column(0) ?? '',
    'frame.lastColumn' => grid == null ? '' : grid.column(grid.columns - 1),
    'frame.columnCount' => grid?.columns.toString() ?? '',
    'frame.rowCount' => grid?.rows.toString() ?? '',
    'sheet.name' => sheet.name,
    'sheet.number' => sheet.number,
    'sheet.designation' => fullPageDesignation(sheet),
    'sheet.documentCode' => sheet.documentCode,
    'sheet.type' =>
      project.profileOf(sheet)?.name ?? sheet.type.title.render(language),
    'page.number' => pageContext.number,
    'page.index' =>
      pageContext.paginationPending ? '…' : '${pageContext.documentIndex}',
    'page.count' =>
      pageContext.paginationPending ? '…' : '${pageContext.documentCount}',
    'page.inSheet' => '${pageContext.sheetPageIndex}',
    'page.sheetCount' => '${pageContext.sheetPageCount}',
    'view.scale' =>
      scale == null
          ? ''
          : '1:${Languages.decimal((scale == scale.roundToDouble() ? scale.toInt() : scale).toString(), project.documentLanguage)}',
    _ => boundDocumentField(document, key.substring(9), language),
  };
  final texts = <FrameTextSpec>[];
  late final inherited = geometry._inherited[project] ??= {};
  final slots =
      onlyBindings == null ? geometry.slots : geometry._affected(onlyBindings);
  for (final slot in slots) {
    final matches = geometry._matches[slot]!;
    final shared =
        matches.isNotEmpty &&
        matches.every((match) {
          final key = match[1]!;
          return key.startsWith('project.') ||
              key.startsWith('caption.') ||
              key == 'view.scale' ||
              (key.startsWith('document.') &&
                  !sheet.documentFields.containsKey(key.substring(9)));
        });
    final cached = shared ? inherited[(slot, scale)] : null;
    if (cached != null) {
      texts.add(cached);
      continue;
    }
    validateFrameText(slot.text);
    final buffer = StringBuffer();
    var offset = 0;
    void append(String value) {
      if (buffer.length + value.length > FrameLimits.templateText)
        _fail(Msg.boundFrameFieldExceedsTextBudget(slot.id), 'limit_exceeded');
      buffer.write(value);
    }

    for (final match in matches) {
      append(slot.text.substring(offset, match.start));
      append(binding(match[1]!));
      offset = match.end;
    }
    append(slot.text.substring(offset));
    final spec = FrameTextSpec(slot: slot, text: buffer.toString());
    if (shared) inherited[(slot, scale)] = spec;
    texts.add(spec);
  }
  return FrameLayout(geometry: geometry, texts: texts);
}

RectUnits frameContentUnits(Sheet sheet, FrameGeometry geometry) {
  if (sheet.paperSizeMm.width != geometry.paperRectMm.width ||
      sheet.paperSizeMm.height != geometry.paperRectMm.height ||
      !_positive(sheet.width, ProjectLimits.maxCoordinate) ||
      !_positive(sheet.height, ProjectLimits.maxCoordinate)) {
    _fail(Msg.frameGeometryMustMatchTheTargetSheet);
  }
  final transform = SheetTransform(sheet);
  final a = transform.fromPaperMm(geometry.contentRectMm.topLeft);
  final b = transform.fromPaperMm(geometry.contentRectMm.bottomRight);
  return RectUnits(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y);
}

void validateProjectFrames(EcadProject project) {
  for (final _ in validateFrameSteps(project)) {}
}

final _frameText = Expando<int>();

int _fieldSize(Map<String, String> values) =>
    values.entries.fold<int>(0, (n, e) => n + e.key.length + e.value.length);

void _checkFieldSize(int size) {
  if (size > FrameLimits.projectText)
    _fail(Msg.projectFrameTextBudgetExceeded, 'limit_exceeded');
}

void validateSharedFields(EcadProject project) {
  final fixed = _frameText[project.drawingKey];
  if (fixed == null) return validateProjectFrames(project);
  validateDocumentFields(project.documentFields);
  _checkFieldSize(fixed + _fieldSize(project.documentFields));
}

Iterable<void> validateFrameSteps(EcadProject project) sync* {
  if (project.frameTemplates.length > FrameLimits.templates)
    _fail(Msg.tooManyFrameTemplates, 'limit_exceeded');
  final ids = <String>{};
  var size = 0;
  var logoChars = 0;
  for (final template in project.frameTemplates) {
    logoChars += template.titleBlock.logo?.imageData.length ?? 0;
    if (logoChars > ProjectLimits.maxImageBase64Chars) {
      _fail(Msg.embeddedImageExceedsTheByteLimit, 'limit_exceeded');
    }
    template.validate();
    if (!ids.add(template.id))
      _fail(Msg.duplicateFrameTemplate(template.id), 'duplicate_id');
    size +=
        template.name.length +
        template.titleBlock.fields.fold<int>(0, (n, f) => n + f.text.length);
    yield null;
  }
  void choice(FrameChoice value, {bool projectDefault = false}) {
    value.validate(projectDefault: projectDefault);
    for (final id in value.titles.byType.values) {
      if (id != null && !ids.contains(id)) {
        _fail(Msg.unknownFrameTemplate(id), 'missing_frame_template');
      }
    }
    if (value.mode == FrameMode.template && !ids.contains(value.templateId))
      _fail(
        Msg.unknownFrameTemplate(value.templateId!),
        'missing_frame_template',
      );
  }

  void fields(Map<String, String> values) {
    validateDocumentFields(values);
    size += _fieldSize(values);
    _checkFieldSize(size);
  }

  choice(project.defaultFrame, projectDefault: true);
  fields(project.documentFields);
  for (final sheet in project.pages) {
    choice(sheet.frame);
    fields(sheet.documentFields);
    try {
      // Keep older sheets editable when their smallest zone label no longer fits.
      layoutFrameGeometry(
        sheet.paperSizeMm,
        resolveSheetFrame(project, sheet),
        allowZoneOverflow: true,
      );
    } on EcadException catch (error) {
      throw EcadException(
        Msg.sheetError(sheet.id, error.text),
        code: error.code,
      );
    }
    yield null;
  }
  _frameText[project.drawingKey] = size - _fieldSize(project.documentFields);
}

T _enum<T extends Enum>(Map<String, Object?> m, String key, List<T> values) {
  final text = jsonString(m, key, max: 32);
  return values.firstWhere(
    (v) => v.name == text,
    orElse:
        () =>
            throw EcadException(
              Msg.unknownValue(key, text),
              code: 'invalid_schema',
            ),
  );
}

bool _text(String value, int max) =>
    value.length <= max && !value.contains('\u0000');
bool _positive(double value, [double max = FrameLimits.dimensionMm]) =>
    value.isFinite && value > 0 && value <= max;
bool _nonnegative(double value) =>
    value.isFinite && value >= 0 && value <= FrameLimits.dimensionMm;
Never _fail(CoreText message, [String code = 'invalid_frame_layout']) =>
    throw EcadException(message, code: code);

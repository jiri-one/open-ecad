// SPDX-License-Identifier: GPL-3.0-or-later
part of 'document_layout.dart';

typedef _Key = (String, String);

typedef PrintImage =
    ({
      String data,
      Vec2 origin,
      double width,
      double height,
      double rotation,
      double opacity,
    });
typedef PrintLink =
    ({
      String target,
      Rect? bounds,
      ContinuationRun? reference,
      LabelLine? line,
    });

class _Command {
  _Command(
    this.svg, {
    this.pdf,
    this.key,
    this.ink = const [],
    this.text,
    this.image,
    this.link,
  });
  final String svg;
  final String? pdf;
  final _Key? key;
  final List<_Shape> ink;
  final _Lettering? text;
  final PrintImage? image;
  final PrintLink? link;
}

class PrintDrawing {
  final _commands = <_Command>[];
  final _omitted = <_Key>{};

  void _add(
    String svg, {
    String? pdf,
    _Key? key,
    List<_Shape> ink = const [],
    _Lettering? text,
    PrintImage? image,
    PrintLink? link,
  }) {
    _commands.add(
      _Command(
        svg,
        pdf: pdf,
        key: switch (key) {
          (final id, 'component-legend' || 'component-legend-index') => (
            id,
            'component-index',
          ),
          (final id, final kind) when kind.startsWith('measure-') => (
            id,
            'measure',
          ),
          (
            final id,
            'opening-index' ||
                'opening-legend' ||
                'opening-legend-index' ||
                'opening-leader',
          ) =>
            (id, 'opening-label'),
          _ => key,
        },
        ink: ink,
        text: text,
        image: image,
        link: link,
      ),
    );
  }

  void replay(
    void Function(String) emit, {
    required String Function(String) encodeImage,
    void Function(PrintImage)? image,
    void Function(PrintLink)? link,
  }) {
    final buffer = StringBuffer();
    void flush() {
      if (buffer.isEmpty) return;
      emit(buffer.toString());
      buffer.clear();
    }

    for (final c in _commands) {
      if (c.key != null && _omitted.contains(c.key)) continue;
      if (c.link case final value?) link?.call(value);
      if (c.image case final bitmap?) {
        if (image != null) {
          flush();
          image(bitmap);
        } else {
          buffer.write(c.svg.replaceFirst('{image}', encodeImage(bitmap.data)));
        }
        continue;
      }
      buffer.write(image == null ? c.svg : c.pdf ?? c.svg);
    }
    flush();
  }
}

class _Placement {
  const _Placement([
    this.origin = Offset.zero,
    this.degrees = 0,
    this.sx = 1,
    this.sy = 1,
  ]);
  final Offset origin;
  final double degrees, sx, sy;
  Offset get axis =>
      degrees == 0
          ? const Offset(1, 0)
          : Offset.fromDirection(degrees * math.pi / 180);

  Offset at(Offset p) {
    final a = axis;
    return origin +
        Offset(
          p.dx * sx * a.dx - p.dy * sy * a.dy,
          p.dx * sx * a.dy + p.dy * sy * a.dx,
        );
  }

  _Quad box(Rect r) =>
      _Quad(at(r.center), axis, r.width * sx / 2, r.height * sy / 2);
}

class _Quad {
  _Quad(this.center, this.x, this.w, this.h);
  _Quad.axis(Rect r)
    : this(r.center, const Offset(1, 0), r.width / 2, r.height / 2);
  final Offset center, x;
  final double w, h;
  Offset get y => Offset(-x.dy, x.dx);
  late final Rect bounds = Rect.fromCenter(
    center: center,
    width: 2 * (x.dx.abs() * w + x.dy.abs() * h),
    height: 2 * (x.dy.abs() * w + x.dx.abs() * h),
  );

  double _dot(Offset u, Offset v) => u.dx * v.dx + u.dy * v.dy;
  double _extent(Offset u) => w * _dot(u, x).abs() + h * _dot(u, y).abs();
  Offset local(Offset p) => Offset(_dot(p - center, x), _dot(p - center, y));
  Rect get rect => Rect.fromLTRB(-w, -h, w, h);

  bool includes(Offset p) {
    final u = local(p);
    return u.dx.abs() <= w && u.dy.abs() <= h;
  }

  _Quad inflate(double distance) =>
      _Quad(center, x, w + distance, h + distance);

  bool meets(_Quad other) {
    if (!bounds.overlaps(other.bounds)) return false;
    if (x.dy == 0 && other.x.dy == 0) return true;
    final delta = other.center - center;
    for (final u in [x, y, other.x, other.y]) {
      if (_dot(delta, u).abs() >= _extent(u) + other._extent(u) - 1e-8) {
        return false;
      }
    }
    return true;
  }

  bool enclosesQuad(_Quad other) {
    final distance = local(other.center);
    return distance.dx.abs() + other._extent(x) <= w &&
        distance.dy.abs() + other._extent(y) <= h;
  }

  bool ring(Offset p, double r, double stroke) {
    final d = local(p);
    final a = d.dx.abs(), b = d.dy.abs();
    final closest = Offset(math.max(0, a - w), math.max(0, b - h)).distance;
    return closest < r + stroke / 2 &&
        Offset(a + w, b + h).distance > r - stroke / 2;
  }
}

class _Shape {
  _Shape(
    this.id,
    this.kind,
    Rect bounds,
    this.touches,
    this.includes, {
    this.opacity = 1,
    this.darkFill = false,
    this.bitmap,
    Rect? clip,
    this.contains,
    this.box,
    this.circle,
  }) : raw = bounds,
       bounds = clip == null ? bounds : bounds.intersect(clip);
  final String id;
  final ReadabilityKind kind;
  final Rect bounds, raw;
  final _Quad? box;
  final (Offset, double, double)? circle;
  bool contacts(_Shape other) {
    if (!bounds.overlaps(other.bounds)) return false;
    if (box case final q?) return other.touches(q);
    if (other.box case final q?) return touches(q);
    if (circle case (final a, final ra, final wa)) {
      if (other.circle case (final b, final rb, final wb)) {
        final d = (b - a).distance, tolerance = (wa + wb) / 2;
        return d < ra + rb + tolerance && d > (ra - rb).abs() - tolerance;
      }
    }
    return false;
  }

  final bool Function(_Quad) touches;
  final bool Function(Offset) includes;
  final bool darkFill;
  final double opacity;
  final (String, _Quad)? bitmap;
  final bool Function(_Quad)? contains;
  bool covers(_Quad g) =>
      contains != null && encloses(bounds, g.bounds) && contains!(g);
}

class _Glyph {
  _Glyph(this.box, this.rune, this.bold);
  final _Quad box;
  final int? rune;
  final bool bold;

  bool inkAt(Offset point) {
    final p = box.local(point);
    if (p.dx.abs() > box.w || p.dy.abs() > box.h) return false;
    return rune == null ||
        ExportFonts.loaded!.inkAt(
          rune!,
          bold,
          .5 + p.dx / (2 * box.w),
          .5 + p.dy / (2 * box.h),
        );
  }
}

class _Lettering {
  _Lettering(this.id, this.glyphs, {this.clip, this.size, required this.light});
  final bool light;
  final String id;
  final List<_Glyph> glyphs;
  final Rect? clip;
  final double? size;
  late final Rect bounds = glyphs
      .map((g) => g.box.bounds)
      .reduce((a, b) => a.expandToInclude(b));
}

extension _PrintMarks on _PrintComposer {
  _Shape _box(
    String id,
    _Quad box, {
    bool fill = false,
    Rect? clip,
    ReadabilityKind kind = ReadabilityKind.line,
  }) => _Shape(
    id,
    fill ? ReadabilityKind.covered : kind,
    box.bounds,
    box.meets,
    box.includes,
    box: box,
    clip: clip,
    contains: fill ? box.enclosesQuad : null,
  );

  _Shape _stroke(
    String id,
    Offset a,
    Offset b,
    double width, {
    Rect? clip,
    ReadabilityKind kind = ReadabilityKind.line,
    bool round = false,
  }) {
    final d = b - a;
    final axis = d == Offset.zero ? const Offset(1, 0) : d / d.distance;
    final box = _Quad((a + b) / 2, axis, d.distance / 2, width / 2);
    if (!round) return _box(id, box, clip: clip, kind: kind);
    return _Shape(
      id,
      kind,
      Rect.fromPoints(a, b).inflate(width / 2),
      (q) => box.meets(q) || q.ring(a, 0, width) || q.ring(b, 0, width),
      (p) =>
          box.includes(p) ||
          (p - a).distance <= width / 2 ||
          (p - b).distance <= width / 2,
      clip: clip,
    );
  }

  List<_Shape> _outline(
    String id,
    _Quad box,
    double width, {
    Rect? clip,
    bool fill = false,
    ReadabilityKind kind = ReadabilityKind.line,
  }) {
    final a = box.x * box.w, b = box.y * box.h;
    return [
      if (fill) _box(id, box, fill: true, clip: clip),
      for (final sign in [-1, 1]) ...[
        _box(
          id,
          _Quad(
            box.center + a * sign.toDouble(),
            box.x,
            width / 2,
            box.h + width / 2,
          ),
          clip: clip,
          kind: kind,
        ),
        _box(
          id,
          _Quad(
            box.center + b * sign.toDouble(),
            box.x,
            box.w + width / 2,
            width / 2,
          ),
          clip: clip,
          kind: kind,
        ),
      ],
    ];
  }

  List<_Shape> _circle(
    String id,
    Offset center,
    double radius,
    double width, {
    Rect? clip,
    bool fill = false,
    bool darkFill = false,
    ReadabilityKind kind = ReadabilityKind.line,
  }) {
    final bounds = Rect.fromCircle(center: center, radius: radius + width / 2);
    return [
      if (fill)
        _Shape(
          id,
          ReadabilityKind.covered,
          bounds,
          (q) => q.ring(center, 0, 2 * radius),
          (p) => (p - center).distance <= radius,
          darkFill: darkFill,
          clip: clip,
        ),
      if (width > 0)
        _Shape(
          id,
          kind,
          bounds,
          (q) => q.ring(center, radius, width),
          (p) => ((p - center).distance - radius).abs() <= width / 2,
          circle: (center, radius, width),
          clip: clip,
        ),
    ];
  }

  void _row(
    _Key key,
    String text,
    double size,
    double x,
    double baseline, {
    bool bold = false,
    double? length,
    bool centered = false,
    bool light = false,
    String attributes = '',
    String data = '',
    String prefix = '',
    String suffix = '',
    _Placement place = const _Placement(),
    Rect? clip,
    PrintLink? link,
    bool fixed = false,
    double? sizeHint,
  }) {
    if (text.isEmpty || length == 0) return;
    final PrintRun run;
    if (ExportFonts.loaded == null) {
      final metrics = measureGraphicText(text, bold, size);
      run = PrintRun.fallback(
        metrics.width,
        Rect.fromLTWH(0, -metrics.ascent, metrics.width, metrics.lineHeight),
      );
    } else {
      run = PrintRun(text, bold, size);
    }
    final ratio = length == null || run.width == 0 ? 1.0 : length / run.width;
    final start = centered ? x - run.width / 2 : x;
    final letter = _Lettering(
      key.$1,
      [
        for (final (i, box) in run.boxes.indexed)
          _Glyph(
            place.box(
              Rect.fromLTRB(
                start + box.left * ratio,
                baseline + box.top,
                start + box.right * ratio,
                baseline + box.bottom,
              ),
            ),
            run.runes[i],
            bold,
          ),
      ],
      clip: clip,
      size: fixed ? null : sizeHint ?? size,
      light: light,
    );
    final adjust =
        length == null
            ? ''
            : ' textLength="${_n(length)}" lengthAdjust="spacingAndGlyphs" xml:space="preserve"';
    final tag =
        '<text$data x="${_n(x)}" y="${_n(baseline)}" font-size="${_n(size)}"$attributes$adjust>${_xml(text)}</text>';
    final scaled =
        ratio == 1
            ? tag
            : '<g transform="translate(${_n(x)} 0) scale(${_n(ratio)} 1) translate(${_n(-x)} 0)">$tag</g>';
    drawing._add(
      '$prefix$tag$suffix',
      pdf: ratio == 1 ? null : '$prefix$scaled$suffix',
      key: key,
      text: letter,
      link: link,
    );
  }

  void _label(
    _Key key,
    LabelLine label, {
    String? ink,
    _Placement place = const _Placement(),
    bool fixed = false,
  }) {
    _row(
      key,
      label.text,
      label.size,
      label.bounds.left,
      label.baseline,
      place: place,
      length: label.bounds.width,
      bold: label.bold,
      fixed: fixed,
      attributes:
          '${label.bold ? ' font-weight="600"' : ''}${ink == null ? '' : ' fill="$ink"'}',
    );
  }
}

// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
part of 'catalog.dart';

const _scale = 10 / 4;

class _Builder {
  final definitions = <SymbolDefinition>[];
  final _graphics = <SymbolPrimitive>[];
  final _pins = <({Vec2 position, String label, String? id})>[];
  int? _poles;

  void line(double x, double y, double x2, double y2) {
    _graphics.add(SymbolPath([Vec2(x, y), Vec2(x2, y2)]));
  }

  void dash(double x, double y, double x2, double y2) {
    final a = Vec2(x, y), b = Vec2(x2, y2);
    // End both renderers' dashed leads exactly on their pins.
    final count = ((b - a).length / 1.8).ceil();
    final step = (b - a) / (2 * count - 1);
    for (var i = 0; i < count; i++) {
      _graphics.add(
        SymbolPath([
          a + step * (2.0 * i),
          i == count - 1 ? b : a + step * (2.0 * i + 1),
        ]),
      );
    }
  }

  void rect(double x, double y, double x2, double y2, {bool fill = false}) =>
      poly([(x, y), (x2, y), (x2, y2), (x, y2)], closed: true, fill: fill);

  void poly(
    List<(double, double)> points, {
    bool closed = false,
    bool fill = false,
  }) {
    _graphics.add(
      SymbolPath(
        [for (final (x, y) in points) Vec2(x, y)],
        closed: closed || fill,
        filled: fill,
      ),
    );
  }

  void circle(double x, double y, double r, {bool fill = false}) {
    _graphics.add(SymbolCircle(Vec2(x, y), r, fill));
  }

  void arc(double x, double y, double r, double start, double end) {
    final points = <Vec2>[];
    for (var i = 0; i <= 12; i++) {
      final a = (start + (end - start) * i / 12) * math.pi / 180;
      points.add(Vec2(x + r * math.cos(a), y + r * math.sin(a)));
    }
    _graphics.add(SymbolPath(points));
  }

  void text(
    double x,
    double y,
    String text,
    double size, {
    bool centered = true,
  }) {
    _graphics.add(SymbolText(Vec2(x, y), text, size, centered));
  }

  void pin(double x, double y, String label, [String? id]) {
    _pins.add((position: Vec2(x, y), label: label, id: id));
  }

  void pair(String a, String b) {
    pin(0, -4, a, 'in');
    pin(0, 4, b, 'out');
  }

  void poles(int n, {bool neutral = false}) {
    _poles = n;
    if (n == 1) {
      pair('1', '2');
      return;
    }
    for (final (y, start, name) in [(-4.0, 1, 'N'), (4.0, 2, "N'")]) {
      for (var i = 0; i < n; i++) {
        pin(i * 8.0, y, neutral && i == n - 1 ? name : '${i * 2 + start}');
      }
    }
  }

  void row(double y, List<String> labels, {double x = 0, double? from}) {
    for (final label in labels) {
      if (from != null) line(x, from, x, y);
      pin(x, y, label);
      x += 8;
    }
  }

  void lead(Vec2 center, double radius, Vec2 elbow, Vec2 tip) {
    final d = elbow - center;
    final start = center + d * (radius / d.length);
    line(start.x, start.y, elbow.x, elbow.y);
    line(elbow.x, elbow.y, tip.x, tip.y);
  }

  void arrow(
    double tx,
    double ty,
    double dx,
    double dy,
    double size, {
    double width = .45,
  }) {
    final tip = Vec2(tx, ty);
    final base = tip - Vec2(dx, dy) * size;
    final wing = Vec2(-dy, dx) * (size * width);
    _graphics.add(
      SymbolPath([tip, base + wing, base - wing], closed: true, filled: true),
    );
  }

  void winding(double x, double y, int n, {bool down = false}) {
    for (var i = 0; i < n; i++) {
      arc(x + 1 + i * 2, y, 1, 180, down ? 0 : 360);
    }
  }

  void diode(Vec2 center, Vec2 d) {
    final n = Vec2(-d.y, d.x) * .8;
    final tip = center + d * .7, base = center - d * .7;
    _graphics.add(SymbolPath([tip, base + n, base - n], closed: true));
    _graphics.add(SymbolPath([tip + n, tip - n]));
  }

  Vec2 _direction(Vec2 p) {
    for (final path in _graphics.whereType<SymbolPath>()) {
      if (path.closed) continue;
      final points = path.points;
      if (p != points.first && p != points.last) continue;
      final delta =
          p - (p == points.first ? points[1] : points[points.length - 2]);
      return delta.x.abs() > delta.y.abs()
          ? Vec2(delta.x.sign, 0)
          : Vec2(0, delta.y.sign);
    }
    throw EcadException(
      Msg.missingSymbolLead(p.x, p.y),
      code: 'invalid_symbol',
    );
  }

  void add(
    DeviceKind kind,
    SymbolCategory category,
    String prefix, {
    String defaultLabel = '',
  }) {
    var left = double.infinity,
        top = double.infinity,
        right = double.negativeInfinity,
        bottom = double.negativeInfinity;
    void include(Vec2 p) {
      left = math.min(left, p.x);
      right = math.max(right, p.x);
      top = math.min(top, p.y);
      bottom = math.max(bottom, p.y);
    }

    for (final pin in _pins) {
      include(pin.position);
    }
    // Keep poles centred on the wiring grid even for asymmetric actuators.
    final cx = (left + right) / 2;
    final cy = top == bottom ? null : (top + bottom) / 2;
    for (final shape in _graphics) {
      switch (shape) {
        case SymbolPath(:final points):
          points.forEach(include);
        case SymbolCircle(:final center, :final radius):
          include(center - Vec2(radius, radius));
          include(center + Vec2(radius, radius));
        case SymbolText(
          :final position,
          :final size,
          :final text,
          :final centered,
        ):
          final w = size * text.length;
          include(position - Vec2(centered ? w / 2 : 0, size));
          include(position + Vec2(centered ? w / 2 : w, size));
      }
    }
    final origin = Vec2(cx, cy ?? (top + bottom) / 2).snapped(4);
    Vec2 local(Vec2 p) => (p - origin) * _scale;
    final ports = <PortDefinition>[];
    for (final (i, pin) in _pins.indexed) {
      ports.add(
        PortDefinition(
          id: pin.id ?? _portKey(pin.label, i),
          label: pin.label,
          position: local(pin.position),
          direction: _direction(pin.position),
        ),
      );
    }
    definitions.add(
      SymbolDefinition(
        kind: kind,
        prefix: prefix,
        category: category,
        poles:
            _poles ??
            (category == SymbolCategory.contacts && ports.length == 2
                ? 1
                : null),
        defaultLabel: defaultLabel,
        width: math.max(
          10,
          2 * _scale * math.max(origin.x - left, right - origin.x),
        ),
        height: math.max(
          10,
          2 * _scale * math.max(origin.y - top, bottom - origin.y),
        ),
        ports: ports,
        graphics: [
          for (final shape in _graphics)
            switch (shape) {
              SymbolPath(:final points, :final closed, :final filled) =>
                SymbolPath(points.map(local), closed: closed, filled: filled),
              SymbolCircle(:final center, :final radius, :final filled) =>
                SymbolCircle(local(center), radius * _scale, filled),
              SymbolText(
                :final position,
                :final text,
                :final size,
                :final centered,
              ) =>
                SymbolText(local(position), text, size * _scale, centered),
            },
        ],
      ),
    );
    _graphics.clear();
    _pins.clear();
    _poles = null;
  }

  static String _portKey(String label, int index) =>
      RegExp(r'^[a-zA-Z0-9]+$').hasMatch(label)
          ? label.toLowerCase()
          : 'p${index + 1}';
}

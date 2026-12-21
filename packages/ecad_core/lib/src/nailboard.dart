// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:math' as math;

import 'harness.dart';
import 'model.dart';
import 'print_geometry.dart';
import 'print_metrics.dart';

typedef BoardLine = ({String id, Vec2 start, Vec2 end, double width});
typedef BoardText = ({String id, Vec2 baseline, PrintedRun run});

final class Nailboard {
  Nailboard(EcadProject project, Sheet sheet, RectMm area) {
    final h = project.harnessById(sheet.harnessId!)!;
    final index = HarnessIndex(project);
    final view = index.topology(h);
    final language = project.documentLanguage;
    final sorted =
        h.branches.toList()..sort((a, b) {
          final order = view.lengthOf(b).compareTo(view.lengthOf(a));
          return order == 0 ? a.name.compareTo(b.name) : order;
        });
    final span = math.min(area.width * .56, area.height);
    final radius = math.max(.1, span / 2 - 16);
    denominator = math.max(1, (view.lengthOf(sorted.first) / radius).ceil());
    centre = Vec2(area.x + area.width * .28, area.y + area.height / 2);
    final rays = <BoardLine>[];
    for (var i = 0; i < sorted.length; i++) {
      final b = sorted[i.isEven ? i ~/ 2 : sorted.length - 1 - i ~/ 2];
      final direction = const Vec2(1, 0).rotated(i * 360 / sorted.length);
      rays.add((
        id: b.id,
        start: centre,
        end: centre + direction * (view.lengthOf(b) / denominator),
        width: .8,
      ));
    }
    branches = List.unmodifiable(rays);
    final divider = area.x + area.width * .56;
    rule = (
      id: h.id,
      start: Vec2(divider, area.y + 2),
      end: Vec2(divider, area.bottom - 2),
      width: .25,
    );
    final labels = <BoardText>[];
    final occupied = <LayoutRect>[];
    final missing = <String>[];
    void place(
      String id,
      String source,
      Vec2 at, {
      bool bold = false,
      Vec2? direction,
      double size = 3.4,
    }) {
      if (at.y >= area.bottom) {
        missing.add(source);
        return;
      }
      final run = PrintedRun(source, size, bold);
      final pos =
          direction == null
              ? at
              : at +
                  direction *
                      (4 +
                          (direction.x.abs() * run.ink.width +
                                  direction.y.abs() * run.ink.height) /
                              2) -
                  run.ink.center;
      final rect = run.ink.shift(pos).inflate(.8);
      if (rect.left < area.x + 1 ||
          rect.top < area.y + 1 ||
          rect.right > area.right - 1 ||
          rect.bottom > area.bottom - 1 ||
          occupied.any(rect.overlaps) ||
          rays.any(
            (r) => segmentIntersects(r.start, r.end, rect.inflate(pinRadius)),
          ) ||
          segmentIntersects(rule.start, rule.end, rect)) {
        missing.add(source);
        return;
      }
      occupied.add(rect);
      labels.add((id: id, baseline: pos, run: run));
    }

    final byId = {for (final b in h.branches) b.id: b};
    for (final ray in rays) {
      final delta = ray.end - centre;
      place(
        ray.id,
        byId[ray.id]!.name,
        ray.end,
        bold: true,
        direction: delta * (1 / delta.length),
      );
    }
    var y = area.y + 7;
    void row(String id, String text, {bool bold = false, double size = 3.4}) {
      place(id, text, Vec2(divider + 5, y), bold: bold, size: size);
      y += size + 3;
    }

    row(
      h.id,
      '${Msg.harness.render(language)}  ${h.name}',
      bold: true,
      size: 4.6,
    );
    row('${h.id}/scale', Msg.harnessScale('$denominator').render(language));
    final runs = {for (final r in view.runs) r.wire: r};
    for (final b in h.branches) {
      y += 2;
      row(
        '${b.id}/length',
        '${b.name}   ·   ${view.lengthOf(b)} mm',
        bold: true,
      );
      for (final pin in view.ends[b]!) {
        final run = runs[pin.wire]!;
        final other = pin.end == pin.wire.connection.from ? run.to : run.from;
        final label = [
          '${pin.address} → $other',
          if (run.core case final core?)
            '${index.resolver.fullDesignation(core.cable)} / ${core.core.name}',
        ].join('   ·   ');
        row('${b.id}/${pin.wire.wireId}', label);
      }
    }
    texts = List.unmodifiable(labels);
    omitted = List.unmodifiable(missing);
  }
  static const pinRadius = 1.5;
  late final int denominator;
  late final Vec2 centre;
  late final BoardLine rule;
  late final List<BoardLine> branches;
  late final List<BoardText> texts;
  late final List<String> omitted;
  Iterable<BoardLine> get lines => branches.followedBy([rule]);
  Iterable<Vec2> get pins sync* {
    yield centre;
    for (final b in branches) yield b.end;
  }

  List<Object> get printedParts => [
    for (final l in lines) (l.start, l.end, l.width),
    for (final t in texts) (t.baseline, t.run),
  ];
}

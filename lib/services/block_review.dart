// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

import '../l10n/language.dart';

final class BlockReview {
  BlockReview._(EcadProject before, EcadProject after)
    : changed = !identical(before, after);

  factory BlockReview(EcadProject before, EcadProject after) {
    final result = BlockReview._(before, after);
    for (final _ in result._compare(before, after)) {}
    return result;
  }

  static Future<BlockReview> prepare(
    EcadProject before,
    EcadProject after,
  ) async {
    final result = BlockReview._(before, after);
    await runBlockReviewSteps(result._compare(before, after));
    return result;
  }

  final bool changed;
  final materials = <BomChange>[];
  final members = <String>[], drawing = <String>[];

  final _members = <String>{};
  bool _valuesOnly = true;

  bool onlyParameterValues(
    BlockInstance instance,
    List<BlockTextEffect> effects,
  ) =>
      _valuesOnly &&
      instance.ids.values.toSet().containsAll(_members) &&
      effects.every(
        (effect) =>
            effect.kind == BlockTextEffectKind.output &&
            effect.instanceId == instance.id &&
            effect.templateId == null,
      );

  bool _componentValues(Component from, Component to) {
    final signals = {
      for (final t in to.electrical?.terminals ?? const <ComponentTerminal>[])
        t.id: t.signal,
    };
    final expected = from.copyWith(
      description: to.description,
      articleId: to.articleId,
      electrical: from.electrical?.copyWith(
        terminals: [
          for (final t in from.electrical!.terminals)
            t.copyWith(signal: signals[t.id]),
        ],
      ),
    );
    return _same(expected, to);
  }

  Iterable<void> _compare(EcadProject before, EcadProject after) sync* {
    for (final row in bomChangeSteps(before, after)) {
      if (row != null) materials.add(row);
      yield null;
    }
    final a = ProjectResolver(before), b = ProjectResolver(after);
    String member(Component? c, ProjectResolver resolver) =>
        c == null
            ? '—'
            : [
              c.designation ?? c.id,
              if (c.description.isNotEmpty) c.description,
              if (c.location.isNotEmpty) c.location,
              if (c.articleId case final key?)
                resolver.articles[key]?.name ?? key,
              for (final t in c.electrical?.terminals ?? <ComponentTerminal>[])
                if (t.signal.isNotEmpty) '${t.designation} ${t.signal}',
            ].join(' · ');
    for (final id in {...a.components.keys, ...b.components.keys}) {
      final old = a.components[id], next = b.components[id];
      if (!_same(old, next)) {
        _members.add(id);
        if (old == null || next == null || !_componentValues(old, next)) {
          _valuesOnly = false;
        }
        members.add('${member(old, a)} → ${member(next, b)}');
      }
      yield null;
    }
    for (final page in after.pages) {
      yield null;
      if (_valuesOnly && _members.isNotEmpty) {
        for (final d in page.devices) {
          if (_members.contains(d.componentId)) _members.add(d.id);
        }
      }
      final previous = a.sheets[page.id];
      if (previous == null || identical(previous, page)) continue;
      final old = _Drawing(previous, a), next = _Drawing(page, b);
      yield* old.prepare();
      yield* next.prepare();
      var work = 0;
      for (final id in {...old.objects.keys, ...next.objects.keys}) {
        if (++work % 32 == 0) yield null;
        final from = old.objects[id], to = next.objects[id];
        final routeChanged =
            from is Wire &&
            to is Wire &&
            !_same(old.route(from), next.route(to));
        if (!routeChanged && _same(from, to)) continue;
        if (from is DrawingElement &&
            to is DrawingElement &&
            _same(from.copyWith(text: to.text), to)) {
          _members.add(id);
        } else {
          _valuesOnly = false;
        }
        final left = old.describe(from), right = next.describe(to);
        final changes = <String>[];
        void field(String label, Object? x, Object? y) {
          if (x != y) changes.add('$label ${_format(x)} → ${_format(y)}');
        }

        if (from is DrawingElement && to is DrawingElement) {
          field(l10n.graphicFontSize, from.fontSize, to.fontSize);
          field(l10n.bold, from.bold, to.bold);
          field(l10n.width, from.width, to.width);
          field(l10n.height, from.height, to.height);
          field(l10n.rotation, from.rotation, to.rotation);
          field(l10n.lineWidth, from.strokeWidth, to.strokeWidth);
          field(l10n.graphicOpacity, from.opacity, to.opacity);
          field(l10n.strokeColour, from.stroke, to.stroke);
          field(l10n.fillColour, from.fill, to.fill);
          field(
            l10n.drawingLayer,
            previous.drawingLayer(from.layerId)?.name,
            page.drawingLayer(to.layerId)?.name,
          );
          if (changes.isEmpty && left == right) {
            changes.add(l10n.blockStyleChanged);
          }
        }
        if (from is Device &&
            to is Device &&
            !_same(from.snapshot, to.snapshot)) {
          changes.add(l10n.blockGeometryChanged);
          field(
            l10n.symbolScale,
            from.snapshot?.scale ?? 1,
            to.snapshot?.scale ?? 1,
          );
          field(l10n.width, geometryFor(from).width, geometryFor(to).width);
          field(l10n.height, geometryFor(from).height, geometryFor(to).height);
        }
        if (from is Wire && to is Wire) {
          if (routeChanged || !_same(from.waypoints, to.waypoints)) {
            String path(List<Vec2> points) =>
                points.isEmpty ? '—' : points.map(_point).join(' – ');
            field(
              l10n.blockRoute,
              path(routeChanged ? old.route(from) : from.waypoints),
              path(routeChanged ? next.route(to) : to.waypoints),
            );
          }
          if (changes.isEmpty && left == right) {
            changes.add(l10n.wirePropertiesChanged);
          }
        }
        if (changes.isEmpty && left == right) {
          changes.add(l10n.blockDrawingChanged);
        }
        drawing.add(
          [
            page.number,
            left == right ? left : '$left → $right',
            ...changes,
          ].join(' · '),
        );
      }
    }
  }
}

bool _same(Object? a, Object? b) =>
    identical(a, b) || sameJson(_fields(a), _fields(b));

Object? _fields(Object? item) => switch (item) {
  Device d => d.toJson(),
  Component c => c.toJson(),
  CustomSymbol s => s.toJson(),
  DrawingElement g => g.toJson(),
  ConnectionCorner c => c.toJson(),
  ContinuationMarker m => m.toJson(),
  Wire w => w.toJson(),
  _ => item,
};

String _format(Object? v) => switch (v) {
  null || '' => '—',
  bool b => b ? l10n.blockTrue : l10n.blockFalse,
  num n => localDecimal(n == n.toInt() ? n.toInt().toString() : n.toString()),
  _ => v.toString(),
};

String _point(Vec2 p) => '(${_format(p.x)}, ${_format(p.y)})';

class _Drawing {
  _Drawing(this.sheet, this.resolver);
  final Sheet sheet;
  final ProjectResolver resolver;
  final objects = <String, Object>{};
  Iterable<void> prepare() sync* {
    yield* routing.prepareRoutes();
    Iterable<void> add<T extends Object>(
      List<T> items,
      String Function(T) id,
    ) sync* {
      for (final item in items) {
        objects[id(item)] = item;
        if (objects.length % 64 == 0) yield null;
      }
    }

    yield* add(sheet.devices, (d) => d.id);
    yield* add(sheet.graphics, (g) => g.id);
    yield* add(sheet.corners, (c) => c.id);
    yield* add(sheet.continuations, (m) => m.id);
    yield* add(AutoConnect.wires(sheet), (w) => w.id);
  }

  late final routing = SheetRouting(sheet);
  List<Vec2> route(Wire w) => routing.route(w).points;

  String _tag(Device d) =>
      resolver.components[d.componentId]?.designation ?? d.componentId;
  String _end(WireEndpoint p) {
    final owner = objects[p.ownerId];
    if (p is TerminalRef && owner is Device) {
      return '${_tag(owner)} · ${p.portId}';
    }
    return describe(owner);
  }

  String describe(Object? item) => switch (item) {
    Device d =>
      '${_tag(d)} · ${d.kind == null ? l10n.blockWithTerminals : d.symbolDrawing.label} · ${_point(d.position)} · ${_format(d.rotation)}°${d.mirrored ? ' ↔' : ''}',
    DrawingElement g =>
      '${g.kind == DrawingKind.text ? g.text : l10n.drawing} · ${_point(g.position)}',
    Wire w => '${l10n.wire} · ${_end(w.from)} — ${_end(w.to)}',
    ConnectionCorner c => '${junctionLabel(c)} · ${_point(c.position)}',
    ContinuationMarker m => l10n.continuation(_point(m.position)),
    _ => '—',
  };
}

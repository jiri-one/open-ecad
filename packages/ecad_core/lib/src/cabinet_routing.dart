// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'cabinet_analysis.dart';
import 'cable_assignments.dart';
import 'model.dart';
import 'resolver.dart';
import 'sheet_routing.dart';
import 'validation.dart';
import 'wiring_reports.dart';

part 'cabinet_grid.dart';

final class CabinetLeg {
  CabinetLeg._(this.layoutId, _Path path)
    : points = path.points,
      ductIds = path.ducts;
  final String layoutId;
  final List<Vec2> points;
  final Set<String> ductIds;
  late final double lengthMm = _polylineMm(points);
  Map<String, Object> toJson() => {
    'layoutId': layoutId,
    'pointsMm': [for (final p in points) p.toJson()],
    'ductIds': ductIds.toList(),
    'lengthMm': lengthMm,
  };
}

double _polylineMm(List<Vec2> points) {
  var distance = 0.0;
  for (var i = 1; i < points.length; i++) {
    distance += points[i - 1].distanceTo(points[i]);
  }
  return distance;
}

final class CabinetRoute {
  CabinetRoute._(
    this.connection,
    this.owner,
    List<CabinetLeg> legs,
    this.reserveMm,
    this.loopMm,
  ) : legs = List.unmodifiable(legs);
  final WiringConnection connection;
  final CoreOwner? owner;
  String get wireId => connection.id;
  final List<CabinetLeg> legs;
  final double reserveMm, loopMm;
  late final double lengthMm = legs.fold<double>(
    reserveMm + loopMm,
    (sum, leg) => sum + leg.lengthMm,
  );
  Map<String, Object> toJson() => {
    'wireId': wireId,
    'sheetId': connection.sheet.id,
    'from': connection.from!.text,
    'to': connection.to!.text,
    if (owner case final o?) ...{'cableId': o.cable.id, 'coreId': o.core.id},
    'lengthMm': lengthMm,
    'reserveMm': reserveMm,
    'loopMm': loopMm,
    'legs': [for (final leg in legs) leg.toJson()],
  };
}

final class DuctFill {
  DuctFill._(this.layoutId, this.item, Map<String, double?> loads)
    : usedMm2 = _total(loads.values.whereType<double>()),
      unknown = loads.values.where((v) => v == null).length,
      count = loads.length;

  static double _total(Iterable<double> areas) {
    var sum = 0.0, error = 0.0;
    for (final area in areas) {
      final adjusted = area - error;
      final next = sum + adjusted;
      error = (next - sum) - adjusted;
      sum = next;
    }
    return sum;
  }

  final String layoutId;
  final InstalledDuct item;
  final double usedMm2;
  final int unknown, count;
  double get percent => 100 * usedMm2 / item.areaMm2;
  bool get full => percent > item.duct.limitPercent * (1 + 1e-14);
  String label(String language) {
    final value = Languages.decimal(percent.toStringAsFixed(1), language);
    return '${item.duct.name} · ${unknown > 0 ? '≥' : ''}$value %${full ? ' !' : ''}';
  }

  Map<String, Object> toJson() => {
    ...item.duct.toJson(),
    'layoutId': layoutId,
    'widthMm': item.widthMm,
    'depthMm': item.depthMm,
    'articleId': item.article.id,
    'areaMm2': item.areaMm2,
    'usedMm2': usedMm2,
    'count': count,
    'unknownCount': unknown,
    'percent': percent,
    'full': full,
  };
}

typedef _Mount = ({_Surface surface, MountingPlacement placement});
typedef _Job = ({_Surface surface, _Pin start, _Pin end, WiringEnd terminal});
typedef _Result =
    ({
      Map<String, CabinetRoute> routes,
      Map<String, DuctFill> fills,
      List<Diagnostic> diagnostics,
      Map<String, List<CabinetRoute>> byLayout,
    });

final class CabinetRouting {
  factory CabinetRouting(EcadProject project) =>
      _cache[project] ??= CabinetRouting._(project);
  CabinetRouting._(this._project);
  static final _cache = Expando<CabinetRouting>();
  final EcadProject _project;
  _Result? _result;
  _Result get _data {
    if (_result == null) {
      for (final _ in prepare()) {}
    }
    return _result!;
  }

  Map<String, CabinetRoute> get routes => _data.routes;
  Map<String, DuctFill> get fills => _data.fills;
  List<Diagnostic> get diagnostics => _data.diagnostics;
  List<CabinetRoute> forLayout(String id) => _data.byLayout[id] ?? const [];

  Iterable<void> prepare() sync* {
    if (_result != null) return;
    final build = _RoutingBuild(_project);
    for (final _ in build.run()) {
      yield null;
      if (_result != null) return;
    }
    _result ??= (
      routes: Map.unmodifiable(build.routes),
      fills: Map.unmodifiable(build.fills),
      diagnostics: List.unmodifiable(build.warnings),
      byLayout: {
        for (final e in build.byLayout.entries)
          e.key: List.unmodifiable(e.value),
      },
    );
  }
}

final class _RoutingBuild {
  _RoutingBuild(this.project);
  final EcadProject project;
  late final resolver = ProjectResolver(project);
  late final assignments = CableAssignments(project);
  final mounts = <String, _Mount>{};
  final routes = <String, CabinetRoute>{};
  final byLayout = <String, List<CabinetRoute>>{};
  final fills = <String, DuctFill>{};
  final warnings = <Diagnostic>[];
  final loads = <String, Map<String, double?>>{};

  Iterable<void> run() sync* {
    if (project.mountingLayouts.isEmpty) return;
    final surfaces = <_Surface>[];
    for (final layout in project.mountingLayouts) {
      final surface = _Surface(layout, resolver);
      surfaces.add(surface);
      for (final p in layout.placements) {
        mounts[p.componentId] = (surface: surface, placement: p);
        yield null;
      }
    }
    if (mounts.isNotEmpty &&
        project.pages.any((s) => s.type == SheetType.multiLine)) {
      yield* validateProjectStructure(project, forPrinting: true);
      final reports = WiringReports(project);
      yield* reports.prepareConnections();
      yield* assignments.prepare();
      final pending = <(WiringConnection, List<_Job>, double)>[];
      for (final row in reports.connections) {
        yield null;
        if (row.ends.isEmpty ||
            row.target.sheets.any((s) => s.type != SheetType.multiLine))
          continue;
        final a = row.ends.first, b = row.ends.last;
        if (a.point.node.componentId == null ||
            b.point.node.componentId == null)
          continue;
        final first = mounts[a.point.node.componentId],
            last = mounts[b.point.node.componentId];
        if (first == null && last == null) continue;
        if (first == null ||
            last == null ||
            a.point.pointId == null ||
            b.point.pointId == null) {
          _failure(
            first == null || a.point.pointId == null ? a : b,
            (first ?? last!).surface,
            Msg.routeMissingEnd,
          );
          continue;
        }
        final source = first.surface, dest = last.surface;
        final start = source.pin(first.placement, a.point.pointId!);
        final end = dest.pin(last.placement, b.point.pointId!);
        if (first.placement == last.placement) {
          final middle = first.placement.centerMm;
          final vertical = start.exit.x == start.point.x;
          Vec2 inside(Vec2 p) =>
              vertical ? Vec2(p.x, middle.y) : Vec2(middle.x, p.y);
          _store(
            row,
            [
              CabinetLeg._(source.layout.id, (
                points: _corners([
                  start.point,
                  inside(start.point),
                  inside(end.point),
                  end.point,
                ]),
                ducts: const {},
              )),
            ],
            source.layout.wiring.reserveMm,
            0,
          );
        } else if (source == dest) {
          pending.add((
            row,
            [(surface: source, start: start, end: end, terminal: a)],
            0,
          ));
        } else {
          final doorA = source.layout.wiring.hinge != DoorHinge.none;
          final doorB = dest.layout.wiring.hinge != DoorHinge.none;
          final box = source.layout.enclosureComponentId;
          if (box == null ||
              box != dest.layout.enclosureComponentId ||
              doorA == doorB) {
            _failure(b, dest, Msg.routeMissingHinge);
            continue;
          }
          final door = (doorA ? source : dest).layout.wiring;
          pending.add((
            row,
            [
              (
                surface: source,
                start: start,
                end: source.hinge(door.hinge),
                terminal: a,
              ),
              (
                surface: dest,
                start: dest.hinge(door.hinge),
                end: end,
                terminal: b,
              ),
            ],
            door.loopMm,
          ));
        }
      }
      for (final (row, jobs, loop) in pending) {
        yield null;
        final legs = <CabinetLeg>[];
        var reserve = 0.0;
        for (final job in jobs) {
          final s = job.surface;
          yield* s.route(job.start, job.end);
          final path = s.paths[(job.start, job.end)];
          if (path == null) {
            final terminal =
                jobs.length == 1 && s.blockedPins.contains(job.end)
                    ? row.ends.last
                    : job.terminal;
            _failure(terminal, s, Msg.routeBlocked);
            break;
          }
          legs.add(CabinetLeg._(s.layout.id, path));
          reserve = math.max(reserve, s.layout.wiring.reserveMm);
        }
        if (legs.length == jobs.length) _store(row, legs, reserve, loop);
      }
    }
    final views = <String, List<Sheet>>{};
    for (final page in project.pages) {
      if (page.mountingView case final v? when !v.projection.holesOnly) {
        (views[v.layoutId] ??= []).add(page);
      }
    }
    for (final s in surfaces) {
      final id = s.layout.id;
      for (final item in s.analysis.ducts) {
        yield null;
        final d = item.duct;
        final fill =
            fills[d.id] = DuctFill._(id, item, loads[d.id] ?? const {});
        if (!fill.full && fill.unknown == 0) continue;
        final sheet =
            views[id]
                ?.where((v) => visibleInMountingView(item.bounds, v))
                .firstOrNull;
        final label =
            sheet == null ? s.layout.name : fullPageDesignation(sheet);
        void warn(String code, CoreText text) => warnings.add(
          Diagnostic(
            severity: DiagnosticSeverity.warning,
            code: code,
            text: text,
            sheetId: sheet?.id,
            mechanicalId: d.id,
            layoutId: id,
            componentId: d.materialComponentId,
          ),
        );
        if (fill.full) warn('duct_full', Msg.ductFull(label, d.name));
        if (fill.unknown > 0)
          warn('duct_fill_unknown', Msg.ductUnknown(label, d.name));
      }
    }
  }

  void _failure(WiringEnd end, _Surface surface, CoreText reason) {
    final sheet = end.section.sheet;
    final ref = end.point.ref;
    warnings.add(
      Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: 'cabinet_route_failed',
        text: Msg.cabinetRouteFailed(end.point.text, reason),
        sheetId: sheet.id,
        layoutId: surface.layout.id,
        wireId: end.section.step.wire.id,
        componentId: end.point.node.componentId,
        deviceId: ref is TerminalRef ? ref.deviceId : null,
        portLabel: end.point.label,
        position: SheetRouting(sheet).ports[ref]?.point,
      ),
    );
  }

  void _store(
    WiringConnection row,
    List<CabinetLeg> legs,
    double reserve,
    double loop,
  ) {
    final owner = assignments.owner(row.id);
    final route =
        routes[row.id] = CabinetRoute._(row, owner, legs, reserve, loop);
    final diameter = resolver.articles[owner?.cable.articleId]?.cableDiameterMm;
    final key = diameter == null ? row.id : owner!.cable.id;
    final area =
        diameter == null
            ? row.crossSectionMm2
            : math.pi * diameter * diameter / 4;
    for (final leg in legs) {
      (byLayout[leg.layoutId] ??= []).add(route);
      for (final id in leg.ductIds) {
        (loads[id] ??= {})[key] = area;
      }
    }
  }
}

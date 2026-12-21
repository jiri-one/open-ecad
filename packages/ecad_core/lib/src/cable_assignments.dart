// SPDX-License-Identifier: GPL-3.0-or-later
import 'autoconnect.dart';
import 'commands.dart';
import 'graphics.dart';
import 'model.dart';
import 'physical_connections.dart';
import 'resolver.dart';
import 'printed_text.dart';
import 'wire_numbering.dart';

typedef CoreOwner = ({Component cable, CableCore core});
typedef CableCrossing = ({Vec2 point, String wireId, double fraction});

final class CopiedCableWires {
  CopiedCableWires(Sheet source, this._commands) {
    final attached = <String>{};
    for (final edit in _commands) {
      final cable = switch (edit) {
        AddComponent() => edit.component.cable,
        UpdateComponent() => edit.component.cable,
        _ => null,
      };
      if (cable == null) continue;
      for (final row in cable.rows) {
        if (row.connection case final link?) attached.add(link.wireId);
      }
    }
    if (attached.isEmpty) return;
    for (final wire in AutoConnect.wires(source)) {
      if (attached.contains(wire.id)) _contacts[wire.id] = wire.orderedEnds;
    }
  }

  final List<EcadCommand> _commands;
  final _contacts = <String, (WireEndpoint, WireEndpoint)>{};

  List<EcadCommand> commandsOn(Sheet Function() placed) =>
      _contacts.isEmpty ? _commands : rebindCommands(changesOn(placed()));

  Map<String, String> changesOn(Sheet placed) {
    if (_contacts.isEmpty) return const {};
    final ids = <(WireEndpoint, WireEndpoint), String?>{};
    for (final wire in AutoConnect.wires(placed)) {
      final pair = wire.orderedEnds;
      ids[pair] = ids.containsKey(pair) ? null : wire.id;
    }
    final changed = <String, String>{};
    for (final entry in _contacts.entries) {
      final id = ids[entry.value];
      if (id == null) throw CableAssignments._stale;
      if (id != entry.key) changed[entry.key] = id;
    }
    return changed;
  }

  static Component rebind(Component component, Map<String, String> changes) {
    final cable = component.cable;
    if (cable == null ||
        !cable.rows.any((row) => changes.containsKey(row.connection?.wireId))) {
      return component;
    }
    return component.copyWith(
      cable: cable.copyWith(
        cores: CableCores([
          for (final row in cable.rows)
            if (row.connection case final link?
                when changes.containsKey(link.wireId))
              row.assign(
                CoreConnection(changes[link.wireId]!, link.from, link.to),
              )
            else
              row,
        ]),
      ),
    );
  }

  List<EcadCommand> rebindCommands(Map<String, String> changes) =>
      changes.isEmpty
          ? _commands
          : [
            for (final command in _commands)
              switch (command) {
                AddComponent() => AddComponent(
                  rebind(command.component, changes),
                ),
                UpdateComponent() => UpdateComponent(
                  rebind(command.component, changes),
                ),
                _ => command,
              },
          ];
}

final class CableAssignments {
  factory CableAssignments(EcadProject project) =>
      _cache[project] ??= CableAssignments._(project);
  CableAssignments._(this.project) : wires = WireNumbering(project);

  static final _cache = Expando<CableAssignments>();
  final EcadProject project;
  final WireNumbering wires;
  Map<WireNumberTarget, CoreOwner>? _owners;

  static bool assignable(WireNumberTarget target) =>
      !target.path.closed && target.path.from != target.path.to;

  CoreConnection connection(String wireId) {
    final target = wires.targetFor(wireId);
    if (target == null || !assignable(target)) throw _stale;
    final path = target.path;
    return CoreConnection(wireId, path.from!, path.to!);
  }

  static const _stale = EcadException(
    Msg.cableStaleWire,
    code: 'stale_core_connection',
  );
  static const _taken = EcadException(
    Msg.cableWireTaken,
    code: 'wire_already_assigned',
  );

  WireNumberTarget _resolve(CoreConnection link) {
    final target = wires.targetFor(link.wireId);
    if (target == null || !assignable(target)) throw _stale;
    final path = target.path;
    if (!link.joins(path.from, path.to)) throw _stale;
    return target;
  }

  static void checkChangedPaths(
    EcadProject project,
    Map<String, CoreConnection> assigned,
    Set<Sheet> previous,
    Set<Sheet> changed,
  ) {
    if (assigned.isEmpty || changed.isEmpty) return;
    // A changed pair can also join two conductors on untouched sheets.
    if ([
      ...previous,
      ...changed,
    ].any((s) => s.continuations.any((m) => m.pairGroup != null))) {
      for (final _ in CableAssignments(project).prepare()) {}
      return;
    }
    final pending = <String>{};
    for (final s in previous) {
      for (final path in PhysicalConnections(s).connections) {
        for (final step in path.steps) {
          if (assigned.containsKey(step.wire.id)) pending.add(step.wire.id);
        }
      }
    }
    if (pending.isEmpty) return;
    for (final s in changed) {
      for (final path in PhysicalConnections(s).connections) {
        var used = false;
        for (final step in path.steps) {
          final id = step.wire.id;
          if (!pending.remove(id)) continue;
          if (!assigned[id]!.joins(path.from, path.to)) throw _stale;
          if (used) throw _taken;
          used = true;
        }
      }
    }
    if (pending.isNotEmpty) throw _stale;
  }

  Iterable<void> prepare() sync* {
    if (_owners != null) return;
    final owners = <WireNumberTarget, CoreOwner>{};
    var work = 0;
    for (final c in project.components) {
      if (++work % 128 == 0) yield null;
      if (c.cable case final spec?) {
        for (final row in spec.rows) {
          if (++work % 128 == 0) yield null;
          if (row.connection case final link?) {
            yield* wires.prepare();
            final target = _resolve(link);
            if (owners.containsKey(target)) throw _taken;
            owners[target] = (cable: c, core: row);
          }
        }
      }
    }
    _owners ??= owners;
  }

  CoreOwner? owner(String wireId) {
    if (_owners == null) {
      for (final _ in prepare()) {}
    }
    if (_owners!.isEmpty) return null;
    return _owners![wires.targetFor(wireId)];
  }

  Component _cable(String id) {
    final item = project.componentById(id);
    if (item == null || item.cable == null)
      throw const EcadException(Msg.cableUnknown, code: 'unknown_cable');
    return item;
  }

  CableEdit preview(
    String cableId,
    Iterable<CableCore> rows, {
    required ShieldTermination? shield,
  }) => _preview(_cable(cableId), rows, shield);

  CableEdit _preview(
    Component c,
    Iterable<CableCore> rows,
    ShieldTermination? shield,
  ) {
    final cableId = c.id;
    final spec = c.cable!;
    final cores = CableCores(rows);
    if (cores.rows.length != spec.coreCount)
      throw const EcadException(Msg.cableCapacity, code: 'cable_capacity');
    final names = <String>{}, ids = <String>{};
    final used = <WireNumberTarget>{};
    for (final row in cores.rows) {
      if (!ids.add(row.id) || !validName(row.name, names))
        throw const EcadException(
          Msg.cableCoreNames,
          code: 'invalid_core_name',
        );
      if (row.connection case final link?) {
        final target = _resolve(link);
        final current = owner(link.wireId);
        if (!used.add(target) || current != null && current.cable.id != cableId)
          throw _taken;
      }
    }
    if (!ids.containsAll(spec.rows.map((r) => r.id))) throw _stale;
    final next = spec.copyWith(
      cores: cores,
      shield:
          shield == null
              ? null
              : CableShield(spec.shield?.id ?? newId('shield'), shield),
    );
    return CableEdit._(project, c.copyWith(cable: next));
  }

  static bool validName(String name, Set<String> names) =>
      name.isNotEmpty &&
      name == name.trim() &&
      name.length <= 64 &&
      !RegExp(r'[\x00-\x1f\x7f]').hasMatch(name) &&
      printedTextKey(name).isNotEmpty &&
      names.add(printedTextKey(name));

  CableEdit across(String cableId, String sheetId, String graphicId) =>
      _across(_cable(cableId), sheetId, graphicId);

  CableEdit createAcross(Component cable, String sheetId, String graphicId) {
    if (cable.cable == null ||
        project.componentById(cable.id) != null ||
        cable.cable!.rows.any((r) => r.connection != null))
      throw const EcadException(
        Msg.cableLineInvalid,
        code: 'invalid_cable_line',
      );
    return _across(cable, sheetId, graphicId);
  }

  CableEdit _across(Component c, String sheetId, String graphicId) {
    final cableId = c.id;
    final sheet = project.sheetById(sheetId);
    final g = sheet?.graphicById(graphicId);
    if (sheet == null ||
        !project.analyses(sheet) ||
        g == null ||
        g.geometry?.shape != DrawingShape.line ||
        g.lineEnds != null ||
        g.cableId != null && g.cableId != cableId) {
      throw const EcadException(
        Msg.cableLineInvalid,
        code: 'invalid_cable_line',
      );
    }
    final resolver = ProjectResolver(project);
    final paths = {
      for (final w in resolver.wires(sheet)) w: resolver.wirePath(sheet, w),
    };
    final hits = intersections(g, paths);
    final rows = c.cable!.editableRows();
    final pending = <CoreConnection>[];
    final seen = <WireNumberTarget>{};
    final crossings = <CableCrossing>[];
    for (final hit in hits) {
      final wire = wires.targetFor(hit.wireId);
      if (wire == null || !assignable(wire)) throw _stale;
      if (!seen.add(wire)) continue;
      if (crossings.isNotEmpty &&
          crossings.last.point.distanceTo(hit.point) < 1e-6) {
        throw const EcadException(
          Msg.cableLineConflict,
          code: 'ambiguous_cable_line',
        );
      }
      crossings.add(hit);
      final current = owner(hit.wireId);
      if (current != null) {
        if (current.cable.id != cableId) throw _taken;
        continue;
      }
      pending.add(connection(hit.wireId));
    }
    if (crossings.isEmpty)
      throw const EcadException(Msg.cableLineEmpty, code: 'no_crossings');
    final assigned = fillFree(rows, pending);
    final next = _preview(c, assigned, c.cable!.shield?.termination);
    return CableEdit._(
      project,
      next.cable,
      mark: UpdateGraphic(sheetId, g.copyWith(cableId: cableId)),
      crossings: List.unmodifiable(crossings),
    );
  }

  static List<CableCore> fillFree(
    List<CableCore> rows,
    List<CoreConnection> links,
  ) {
    var i = 0;
    final result = [
      for (final row in rows)
        if (row.connection == null && i < links.length)
          row.assign(links[i++])
        else
          row,
    ];
    if (i != links.length)
      throw const EcadException(Msg.cableCapacity, code: 'cable_capacity');
    return result;
  }

  Sheet followWires(Sheet before, Sheet after) {
    if (before.locked || !before.graphics.any((g) => g.cableId != null))
      return after;
    final resolver = ProjectResolver(project);
    final moved = <String, DrawingElement>{};
    late final afterWires = {for (final w in resolver.wires(after)) w.id: w};
    final paired = before.continuations.any((m) => m.pairGroup != null);
    Iterable<PhysicalConnection> parts(String wireId) sync* {
      if (!paired) {
        if (PhysicalConnections(before).ofWire(wireId) case final path?)
          yield path;
        return;
      }
      final target = wires.targetFor(wireId);
      if (target == null) return;
      for (final part in target.parts) {
        if (part.sheet.id == before.id) yield part.path;
      }
    }

    for (final g in before.graphics) {
      if (g.cableId == null ||
          !identical(g, after.graphicById(g.id)) ||
          before.protectedGraphics.contains(g.id))
        continue;
      final spec = resolver.components[g.cableId]?.cable;
      if (spec == null) continue;
      final routes = <Wire, List<Vec2>>{};
      for (final row in spec.rows) {
        if (row.connection case final link?) {
          for (final path in parts(link.wireId)) {
            for (final step in path.steps) {
              routes[step.wire] = resolver.wirePath(before, step.wire);
            }
          }
        }
      }
      final hits = intersections(g, routes);
      if (hits.isEmpty) continue;
      final next = _follow(
        g,
        hits,
        {for (final entry in routes.entries) entry.key.id: entry.value},
        {
          for (final h in hits)
            if (afterWires[h.wireId] case final w?)
              w.id: resolver.wirePath(after, w),
        },
      );
      if (next != null) moved[g.id] = next;
    }
    return moved.isEmpty
        ? after
        : after.copyWith(
          graphics: [for (final g in after.graphics) moved[g.id] ?? g],
        );
  }

  DrawingElement? _follow(
    DrawingElement line,
    List<CableCrossing> hits,
    Map<String, List<Vec2>> before,
    Map<String, List<Vec2>> after,
  ) {
    final ends = line.geometry!.points.map(line.toSheet).toList();
    final vertical = (ends.first.x - ends.last.x).abs() < 1e-6;
    if (!vertical && (ends.first.y - ends.last.y).abs() >= 1e-6) return null;
    // Swapping axes lets both orientations share the same clearance test.
    Vec2 axes(Vec2 p) => vertical ? p : Vec2(p.y, p.x);
    final a = axes(ends.first), b = axes(ends.last);
    var left = double.negativeInfinity, right = double.infinity;
    var low = double.infinity, high = double.negativeInfinity;
    final shifts = <Vec2>{};
    for (final hit in hits) {
      final previous = before[hit.wireId]!, route = after[hit.wireId];
      if (route == null || route.length < 2) return null;
      shifts.add(axes(route.first - previous.first));
      shifts.add(axes(route.last - previous.last));
      final p = axes(hit.point);
      var best = double.infinity;
      Vec2? start, end;
      for (var i = 1; i < route.length; i++) {
        final u = axes(route[i - 1]), v = axes(route[i]);
        if ((u.y - v.y).abs() > 1e-6 || u.x == v.x) continue;
        final l = u.x < v.x ? u : v, r = u.x < v.x ? v : u;
        final distance = p.distanceTo(Vec2(p.x.clamp(l.x, r.x), l.y));
        if (distance < best) {
          best = distance;
          start = l;
          end = r;
        }
      }
      if (start == null || end == null) return null;
      if (start.x > left) left = start.x;
      if (end.x < right) right = end.x;
      if (start.y < low) low = start.y;
      if (start.y > high) high = start.y;
    }
    if (right <= left) return null;
    final inset = ((right - left) / 2).clamp(0.0, 12.0);
    final candidate = a.x + (shifts.singleOrNull?.x ?? 0);
    final x =
        candidate < left || candidate > right
            ? candidate.clamp(left + inset, right - inset)
            : candidate;
    final lower =
        low +
        (a.y < b.y
            ? a.y - axes(hits.first.point).y
            : b.y - axes(hits.last.point).y);
    final upper =
        high +
        (a.y < b.y
            ? b.y - axes(hits.last.point).y
            : a.y - axes(hits.first.point).y);
    if (upper <= lower) return null;
    final from = axes(Vec2(x, a.y < b.y ? lower : upper)),
        to = axes(Vec2(x, a.y < b.y ? upper : lower));
    if (from.distanceTo(ends.first) < 1e-6 && to.distanceTo(ends.last) < 1e-6)
      return null;
    return line.reshaped(
      DrawingGeometry(DrawingShape.line, [
        for (final point in [from, to])
          (point - line.position).rotated(-line.rotation),
      ]),
    );
  }

  static List<CableCrossing> intersections(
    DrawingElement line,
    Map<Wire, List<Vec2>> routes,
  ) {
    final ends = line.geometry!.points;
    final a = line.toSheet(ends.first);
    final d = line.toSheet(ends.last) - a;
    double cross(Vec2 u, Vec2 v) => u.x * v.y - u.y * v.x;
    final result = <CableCrossing>[];
    for (final MapEntry(key: wire, value: points) in routes.entries) {
      for (var i = 1; i < points.length; i++) {
        final p = points[i - 1];
        final v = points[i] - p;
        final determinant = cross(d, v);
        if (determinant.abs() < 1e-8) continue;
        final t = cross(p - a, v) / determinant;
        final u = cross(p - a, d) / determinant;
        if (t >= 0 && t <= 1 && u >= 0 && u <= 1) {
          result.add((point: a + d * t, wireId: wire.id, fraction: t));
        }
      }
    }
    return result..sort((a, b) => a.fraction.compareTo(b.fraction));
  }
}

final class CableEdit {
  CableEdit._(this._source, this.cable, {this.mark, this.crossings = const []});
  final EcadProject _source;
  final Component cable;
  final UpdateGraphic? mark;
  final List<CableCrossing> crossings;
  int get baseRevision => _source.revision;

  List<EcadCommand> commandsFor(EcadProject current) {
    if (!identical(current, _source))
      throw const EcadException(
        Msg.schematicPreviewChanged,
        code: 'stale_preview',
      );
    return [
      if (_source.componentById(cable.id) == null)
        AddComponent(cable)
      else
        UpdateComponent(cable),
      if (mark != null) mark!,
    ];
  }
}

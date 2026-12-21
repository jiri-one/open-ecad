// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'bom.dart';
import 'catalog.dart';
import 'commands.dart';
import 'engine.dart';
import 'model.dart';
import 'physical_connections.dart';
import 'resolver.dart';

typedef TerminalContact = ({String portId, String label, int wireEnds});

final class TerminalTier {
  TerminalTier._(
    this.function,
    this.node,
    this.key,
    List<TerminalContact> contacts,
    List<DeviceOccurrence> occurrences,
    this.inUse,
  ) : contacts = List.unmodifiable(contacts),
      occurrences = List.unmodifiable(occurrences);

  final ComponentFunction function;
  final ComponentTerminal node;
  final String key;
  final List<TerminalContact> contacts;
  final List<DeviceOccurrence> occurrences;
  final bool inUse;
  int get occupied => contacts.where((c) => c.wireEnds != 0).length;
  int get wireEnds => contacts.fold(0, (n, c) => n + c.wireEnds);
}

final class TerminalBody {
  TerminalBody._(
    this.component,
    this.article,
    this.widthMm,
    List<TerminalTier> levels,
  ) : levels = List.unmodifiable(levels);
  final Component component;
  final Article? article;
  final double? widthMm;
  final List<TerminalTier> levels;
  TerminalAssignment get assignment => component.terminal!;
  String get number => assignment.number;
  String get id => component.id;
}

final class TerminalStripLayout {
  TerminalStripLayout._(this.strip, this.designation, List<TerminalBody> bodies)
    : bodies = List.unmodifiable(_ordered(bodies));

  final TerminalStrip strip;
  final String designation;
  final List<TerminalBody> bodies;
  int get reserves => bodies.where((b) => b.assignment.installedReserve).length;
  int get unknownWidths => bodies.where((b) => b.widthMm == null).length;
  double get knownWidthMm => bodies.fold(0.0, (n, b) => n + (b.widthMm ?? 0));
  Iterable<TerminalTier> get levels => bodies.expand((body) => body.levels);

  Map<String, Object> get summary => {
    'stripId': strip.id,
    'designation': designation,
    'bodies': bodies.length,
    'levels': levels.length,
    'installedReserves': reserves,
    'knownWidthMm': knownWidthMm,
    'unknownWidths': unknownWidths,
    'contacts': levels.fold<int>(0, (n, l) => n + l.contacts.length),
    'occupied': levels.fold<int>(0, (n, l) => n + l.occupied),
    'wireEnds': levels.fold<int>(0, (n, l) => n + l.wireEnds),
  };
  Iterable<Map<String, Object>> get rows sync* {
    for (final (i, body) in bodies.indexed) {
      for (final tier in body.levels) {
        yield {
          'stripId': strip.id,
          'position': i + 1,
          'componentId': body.id,
          'number': body.number,
          if (body.assignment.order case final order?) 'order': order,
          'installedReserve': body.assignment.installedReserve,
          if (body.article case final article?) 'articleId': article.id,
          if (body.widthMm case final width?) 'widthMm': width,
          'key': tier.key,
          'level': tier.function.level,
          'functionId': tier.function.id,
          'terminalId': tier.node.id,
          'signal': tier.node.signal,
          'occurrences': tier.occurrences.length,
          'occupied': tier.occupied,
          'wireEnds': tier.wireEnds,
          'contacts': [
            for (final c in tier.contacts)
              {'portId': c.portId, 'label': c.label, 'wireEnds': c.wireEnds},
          ],
        };
      }
    }
  }
}

final _numeric = RegExp(r'^[1-9][0-9]*$');

List<TerminalBody> _ordered(List<TerminalBody> bodies) {
  bodies.sort((a, b) {
    final cmp = naturalCompare(a.number, b.number);
    return cmp != 0 ? cmp : a.number.compareTo(b.number);
  });
  final ordered =
      bodies.where((b) => b.assignment.order != null).toList()
        ..sort((a, b) => a.assignment.order!.compareTo(b.assignment.order!));
  if (ordered.isEmpty || ordered.length == bodies.length)
    return ordered.isEmpty ? bodies : ordered;

  // New numbers follow their natural predecessor without disturbing manual moves.
  final positions = {for (final (i, body) in ordered.indexed) body.id: i};
  final insert = <int, List<TerminalBody>>{};
  final prefix = RegExp(r'^[^0-9]*');
  String groupOf(TerminalBody b) =>
      prefix.firstMatch(b.number)![0]!.toLowerCase();
  final next = <String, int>{};
  for (final (i, body) in ordered.indexed) {
    next.putIfAbsent(groupOf(body), () => i);
  }
  for (final body in bodies) {
    final group = groupOf(body);
    if (positions[body.id] case final i?) {
      next[group] = i + 1;
    } else {
      (insert[next[group] ?? ordered.length] ??= []).add(body);
    }
  }
  return [
    for (final (i, body) in ordered.indexed) ...[...?insert[i], body],
    ...?insert[ordered.length],
  ];
}

const _targetError = EcadException(
  Msg.invalidStripTarget,
  code: 'invalid_strip_target',
);

extension TerminalLevels on Component {
  Component withTerminalLevel(String functionId, int level) {
    final model = electrical;
    if (terminal == null ||
        model == null ||
        model.functionById(functionId) == null)
      throw _targetError;
    return copyWith(
      electrical: model.copyWith(
        functions: [
          for (final f in model.functions)
            f.id == functionId
                ? f.copyWith(terminalLevel: level == 1 ? null : level)
                : f,
        ],
      ),
    );
  }
}

final class TerminalStripEdit {
  TerminalStripEdit._(this._source, Iterable<EcadCommand> commands)
    : _commands = List.unmodifiable(commands) {
    if (_commands.isNotEmpty)
      ProjectEngine(_source, prepareIndex: false).execute(_commands);
  }
  final EcadProject _source;
  final List<EcadCommand> _commands;
  List<TerminalPosition> get positions => switch (_commands) {
    [ArrangeTerminals(:final assignments)] => assignments,
    _ => const [],
  };
  List<EcadCommand> commandsFor(EcadProject project) {
    if (!identical(project, _source))
      throw const EcadException(
        Msg.terminalEditStale,
        code: 'stale_terminal_edit',
      );
    return _commands;
  }
}

final class TerminalStripIndex {
  TerminalStripIndex(this.project) {
    final resolver = ProjectResolver(project);
    final appearances = <String, List<DeviceOccurrence>>{};
    final ends = <TerminalRef, int>{};
    final used = <String>{};
    final bridged = {
      for (final b in project.electricalLinks.bridges) ...[
        b.a.terminalId,
        b.b.terminalId,
      ],
    };
    for (final sheet in project.pages) {
      final analysed = project.analyses(sheet);
      var wired = false;
      for (final d in sheet.devices) {
        if (resolver.components[d.componentId]?.terminal == null) continue;
        used.add(d.functionId);
        if (!analysed) continue;
        (appearances[d.functionId] ??= []).add((sheet: sheet, device: d));
        if (d.mode == OccurrenceMode.wiring) wired = true;
      }
      if (!wired) continue;
      for (final path in PhysicalConnections(sheet).connections) {
        for (final end in [path.from, path.to]) {
          if (end is TerminalRef)
            ends.update(end, (n) => n + 1, ifAbsent: () => 1);
        }
      }
    }
    TerminalTier tier(Component c, ComponentFunction f) {
      final occurrences = appearances[f.id] ?? const <DeviceOccurrence>[];
      final contacts = <String, TerminalContact>{};
      for (final o in occurrences) {
        if (o.device.mode != OccurrenceMode.wiring) continue;
        for (final p in resolver.ports(o.device)) {
          final id = p.ref.portId;
          contacts[id] = (
            portId: id,
            label: p.label,
            wireEnds: (contacts[id]?.wireEnds ?? 0) + (ends[p.ref] ?? 0),
          );
        }
      }
      return TerminalTier._(
        f,
        c.electrical!.terminalById(f.terminalIds.single)!,
        resolver.printedTerminalKey(c, f.id),
        contacts.values.toList()
          ..sort((a, b) => naturalCompare(a.label, b.label)),
        occurrences,
        used.contains(f.id) || bridged.contains(f.terminalIds.single),
      );
    }

    final grouped = <String, List<TerminalBody>>{};
    for (final c in project.components) {
      if (c.terminal case final t?) {
        final functions =
            c.electrical!.functions.toList()
              ..sort((a, b) => a.level.compareTo(b.level));
        final item = TerminalBody._(
          c,
          resolver.articles[c.articleId],
          resolver.dimensionsFor(c).width,
          [for (final f in functions) tier(c, f)],
        );
        _bodies[c.id] = item;
        (grouped[t.stripId] ??= []).add(item);
      }
    }
    final strips =
        project.terminalStrips.toList()
          ..sort((a, b) => naturalCompare(a.reference.full, b.reference.full));
    layouts = List.unmodifiable([
      for (final s in strips)
        TerminalStripLayout._(
          s,
          resolver.addresses.stripLabel(s),
          grouped[s.id] ?? <TerminalBody>[],
        ),
    ]);
  }

  final EcadProject project;
  final _bodies = <String, TerminalBody>{};
  late final List<TerminalStripLayout> layouts;
  TerminalStripLayout layout(String id) => layouts.firstWhere(
    (s) => s.strip.id == id,
    orElse: () => throw _targetError,
  );
  TerminalBody body(String id) => _bodies[id] ?? (throw _targetError);
  TerminalStripEdit _update(Component component) =>
      TerminalStripEdit._(project, [UpdateComponent(component)]);

  TerminalStripEdit _arrange(String stripId, List<TerminalPosition> changes) =>
      TerminalStripEdit._(project, [
        if (changes.isNotEmpty)
          ArrangeTerminals(
            projectId: project.id,
            baseRevision: project.revision,
            stripId: stripId,
            assignments: changes,
          ),
      ]);

  TerminalStripEdit moveBefore(String id, String? beforeId) {
    final moved = body(id);
    final items = layout(moved.assignment.stripId).bodies.toList();
    final old = items.indexOf(moved);
    if (beforeId == id) return TerminalStripEdit._(project, []);
    items.removeAt(old);
    final next =
        beforeId == null ? items.length : items.indexOf(body(beforeId));
    if (next < 0) throw _targetError;
    if (next == old) return TerminalStripEdit._(project, []);
    items.insert(next, moved);
    final orders = _orders(items, moved: moved);
    return _arrange(moved.assignment.stripId, [
      for (final b in items)
        if (orders[b.id] case final order?)
          (componentId: b.id, number: b.number, order: order),
    ]);
  }

  Map<String, int> _orders(List<TerminalBody> items, {TerminalBody? moved}) {
    final changes = <String, int>{};
    void assign(TerminalBody item, int order) {
      if (item.assignment.order != order) changes[item.id] = order;
    }

    var lower = 0;
    for (var i = 0; i < items.length;) {
      final start = i;
      while (i < items.length &&
          (items[i] == moved || items[i].assignment.order == null)) {
        i++;
      }
      final upper =
          i < items.length
              ? items[i].assignment.order!
              : ProjectLimits.maxRevision;
      final step = (upper - lower) ~/ (i - start + 1);
      if (step < 1) {
        changes.clear();
        final stride = ProjectLimits.maxRevision ~/ (items.length + 1);
        for (final (j, item) in items.indexed) {
          assign(item, (j + 1) * stride);
        }
        break;
      }
      for (var j = start; j < i; j++) {
        assign(items[j], lower + (j - start + 1) * step);
      }
      lower = upper;
      i++;
    }
    return changes;
  }

  TerminalStripEdit renumber(String stripId, {int start = 1, int step = 1}) {
    final row = layout(stripId);
    final numeric = row.bodies.where((b) => _numeric.hasMatch(b.number));
    final names = LocalDesignationSequence(
      project,
      excluding: {for (final b in numeric) b.id},
      start: start,
      step: step,
    );
    final numbers = <String, String>{};
    for (final b in numeric) {
      final number = names.takeTerminal(
        row.strip,
        levels: b.levels.map((t) => t.function.level),
      );
      if (number != b.number) numbers[b.id] = number;
    }
    if (numbers.isEmpty) return TerminalStripEdit._(project, []);
    final orders =
        row.bodies.any((b) => b.assignment.order != null)
            ? _orders(row.bodies)
            : const <String, int>{};
    return _arrange(stripId, [
      for (final b in row.bodies)
        if (numbers.containsKey(b.id) || orders.containsKey(b.id))
          (
            componentId: b.id,
            number: numbers[b.id] ?? b.number,
            order: orders[b.id] ?? b.assignment.order,
          ),
    ]);
  }

  TerminalStripEdit addReserves(
    String stripId, {
    required int count,
    String? articleId,
  }) {
    final row = layout(stripId);
    if (count < 1 || count > ProjectLimits.maxCommands)
      throw const EcadException(
        Msg.terminalReserveCount,
        code: 'invalid_reserve_count',
      );
    if (row.reserves + count > TerminalAssignment.maxInstalledReserves) {
      throw const EcadException(
        Msg.terminalReserveLimit,
        code: 'terminal_reserve_limit',
      );
    }
    var number = BigInt.zero;
    for (final body in row.bodies) {
      if (!_numeric.hasMatch(body.number)) continue;
      final n = BigInt.parse(body.number);
      if (n > number) number = n;
    }
    final names = LocalDesignationSequence(project);
    final commands = <EcadCommand>[];
    for (var i = 0; i < count; i++) {
      number = BigInt.parse(names.takeTerminal(row.strip, after: number));
      final c =
          createTerminalComponent(
            componentId: newId('component'),
            deviceId: newId('device'),
            stripId: stripId,
            articleId: articleId,
            number: number.toString(),
            position: Vec2.zero,
          ).component;
      commands.add(
        AddComponent(
          c.copyWith(terminal: c.terminal!.copyWith(installedReserve: true)),
        ),
      );
    }
    return TerminalStripEdit._(project, commands);
  }

  TerminalStripEdit updateBody(
    String id, {
    String? number,
    String? stripId,
    bool? installedReserve,
  }) {
    final b = body(id);
    return _update(
      b.component.copyWith(
        terminal: b.assignment.copyWith(
          number: number,
          stripId: stripId,
          installedReserve: installedReserve,
        ),
      ),
    );
  }

  TerminalStripEdit changeLevel(String id, String functionId, int level) {
    final component = body(id).component;
    final function =
        component.electrical!.functionById(functionId) ?? (throw _targetError);
    if (function.level == level) return TerminalStripEdit._(project, []);
    return _update(component.withTerminalLevel(functionId, level));
  }

  TerminalStripEdit addLevel(String id, int level) {
    final c = body(id).component;
    final model = c.electrical!;
    final node = ComponentTerminal(
      id: newId('terminal'),
      designation: ElectricalModel.nextTerminalDesignation(
        model.terminals.map((t) => t.designation),
      ),
    );
    final f = ComponentFunction.fromSymbol(
      id: newId('function'),
      kind: model.functions.first.symbolKind ?? DeviceKind.terminal,
      terminalIds: [node.id],
      terminalLevel: level == 1 ? null : level,
    );
    return _update(
      c.copyWith(
        electrical: model.copyWith(
          terminals: [...model.terminals, node],
          functions: [...model.functions, f],
        ),
      ),
    );
  }

  TerminalStripEdit removeLevel(String id, String functionId) {
    final item = body(id);
    final c = item.component;
    final model = c.electrical!;
    final tier = item.levels.firstWhere(
      (l) => l.function.id == functionId,
      orElse: () => throw _targetError,
    );
    final f = tier.function;
    if (model.functions.length == 1 || tier.inUse) {
      throw const EcadException(
        Msg.terminalLevelInUse,
        code: 'terminal_level_in_use',
      );
    }
    return _update(
      c.copyWith(
        electrical: model.copyWith(
          terminals:
              model.terminals
                  .where((t) => !f.terminalIds.contains(t.id))
                  .toList(),
          functions: model.functions.where((x) => x.id != functionId).toList(),
        ),
      ),
    );
  }
}

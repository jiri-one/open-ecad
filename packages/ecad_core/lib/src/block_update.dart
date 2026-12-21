// SPDX-License-Identifier: GPL-3.0-or-later
part of 'linked_blocks.dart';

typedef _Json = Map<String, Object?>;

Object? _merge(String id, Object? base, Object? local, Object? next) {
  if (sameJson(base, local)) return next;
  if (sameJson(base, next) || sameJson(local, next)) return local;
  if (base is List &&
      local is List &&
      next is List &&
      base.length == local.length &&
      base.length == next.length) {
    final result = <Object?>[];
    for (final (i, item) in base.indexed) {
      final original = item is _Json ? item['id'] : null;
      if (original is! String ||
          local[i] is! _Json ||
          next[i] is! _Json ||
          local[i]['id'] != original ||
          next[i]['id'] != original)
        throw blockConflict(id);
      result.add(_merge(original, item, local[i], next[i]));
    }
    return result;
  }
  if (base is _Json && local is _Json && next is _Json) {
    final result = <String, Object?>{};
    for (final key in {...base.keys, ...local.keys, ...next.keys}) {
      final v = _merge(id, base[key], local[key], next[key]);
      if (v != null) result[key] = v;
    }
    return result;
  }
  throw blockConflict(id);
}

Iterable<Null> _mergeMembers<T>(
  List<T> result,
  List<T> base,
  List<T> local,
  List<T> next,
  String Function(T) id,
  _Json Function(T) encode,
  T Function(Object?) decode, {
  T Function(T, T)? localize,
}) sync* {
  final original = <String, T>{}, incoming = <String, T>{};
  var work = 0;
  for (final item in base) {
    original[id(item)] = item;
    if (++work % 32 == 0) yield null;
  }
  for (final item in next) {
    incoming[id(item)] = item;
    if (++work % 32 == 0) yield null;
  }
  for (final item in local) {
    if (++work % 32 == 0) yield null;
    final key = id(item);
    final from = original.remove(key);
    if (from == null) {
      if (incoming.containsKey(key)) throw blockConflict(key);
      result.add(item);
      continue;
    }
    final target = incoming.remove(key);
    _Json normalize(T value) => encode(localize?.call(value, item) ?? value);
    final current = encode(item);
    final merged = _merge(
      key,
      normalize(from),
      current,
      target == null ? null : normalize(target),
    );
    if (merged != null)
      result.add(sameJson(merged, current) ? item : decode(merged));
  }
  for (final e in original.entries) {
    if (++work % 32 == 0) yield null;
    final n = incoming.remove(e.key);
    if (n != null && !sameJson(encode(e.value), encode(n)))
      throw blockConflict(e.key);
  }
  result.addAll(incoming.values);
}

Component _keepTag(Component next, Component local) => next.copyWith(
  designation: local.legacyDesignation,
  reference: local.reference,
  terminal: next.terminal?.copyWith(
    number: local.terminal?.number,
    stripId: local.terminal?.stripId,
    order: local.terminal?.order,
  ),
);

Iterable<Null> _refresh(
  List<EcadCommand> batch,
  EcadProject project,
  Sheet sheet,
  BlockInstance instance,
  UpdateBlock request,
) sync* {
  final old = project.blockRevision(instance.revisionId);
  final next = project.latestBlocks[old.variantId]!;
  final pose = instance.transform;
  Iterable<LinkedPlacement?> projectRevision(
    BlockDefinition d,
    Map<String, Object> values, {
    String? language,
  }) => _placementSteps(
    project,
    sheet,
    d,
    pose: pose,
    previous: instance,
    renderLanguage: language,
    values: values,
  );
  yield null;
  late final LinkedPlacement before, after;
  yield* _collect(
    projectRevision(old, instance.values, language: instance.language),
    (value) => before = value,
  );
  yield null;
  for (final key in request.defaults) {
    if (request.values.containsKey(key) ||
        !next.parameters.any((p) => p.key == key)) {
      throw EcadException(Msg.blockParameter(key), code: 'block_parameter');
    }
  }
  yield* _collect(
    projectRevision(next, {
      for (final p in next.parameters)
        if (!request.defaults.contains(p.key))
          if (instance.values[p.key] case final v?) p.key: v,
      ...request.values,
    }),
    (value) => after = value,
  );
  yield null;
  for (final _ in AutoConnect.prepare(after.sheet)) {
    yield null;
  }
  if (!after.wiring.matches(after.sheet)) throw _wiring;
  final a = before.sheet, b = after.sheet;
  final seeded = {
    for (final entry in old.initialOverrides.entries)
      instance.ids[entry.key]!: entry.value,
  };
  final devices = <Device>[];
  yield* _mergeMembers<Device>(
    devices,
    a.devices,
    sheet.devices,
    b.devices,
    (d) => d.id,
    (d) => d.toJson(),
    Device.fromJson,
  );
  final graphics = <DrawingElement>[];
  yield* _mergeMembers<DrawingElement>(
    graphics,
    a.graphics,
    sheet.graphics,
    b.graphics,
    (g) => g.id,
    (g) => g.toJson(),
    DrawingElement.fromJson,
    localize:
        seeded.isEmpty
            ? null
            : (g, local) =>
                seeded[local.id] == local.text
                    ? g.copyWith(text: local.text)
                    : g,
  );
  final markers = <ContinuationMarker>[];
  yield* _mergeMembers<ContinuationMarker>(
    markers,
    a.continuations,
    sheet.continuations,
    b.continuations,
    (m) => m.id,
    (m) => m.toJson(),
    ContinuationMarker.fromJson,
    localize: (m, local) => m.copyWith(pairGroup: local.pairGroup),
  );
  final corners = <ConnectionCorner>[];
  yield* _mergeMembers<ConnectionCorner>(
    corners,
    a.corners,
    sheet.corners,
    b.corners,
    (c) => c.id,
    (c) => c.toJson(),
    ConnectionCorner.fromJson,
  );
  final originals = ProjectResolver(project).components;
  final localComponents = [
    for (final item in before.preview.components)
      if (originals[item.id] case final c?) c,
  ];
  final components = <Component>[];
  yield* _mergeMembers<Component>(
    components,
    before.preview.components,
    localComponents,
    after.preview.components,
    (c) => c.id,
    (c) => c.toJson(),
    Component.fromJson,
    localize: (c, local) {
      final tagged = _keepTag(c, local);
      return seeded[local.id] == local.description
          ? tagged.copyWith(description: local.description)
          : tagged;
    },
  );
  final wires = <Wire>[];
  yield* _mergeMembers<Wire>(
    wires,
    a.wires,
    sheet.wires,
    b.wires,
    (w) => w.id,
    (w) => w.toJson(),
    Wire.fromJson,
  );
  final previousPins = instance.interface(old),
      newPins = after.instance.interface(next);
  for (final e in request.ports.entries) {
    if (!previousPins.containsKey(e.key) || !newPins.containsKey(e.value))
      throw blockPinConflict(e.key);
  }
  final pinNames = {for (final e in previousPins.entries) e.value: e.key};
  Set<String> owners(Sheet page) => {
    for (final d in page.devices) d.id,
    for (final m in page.continuations) m.id,
    for (final c in page.corners) c.id,
  };
  final originalObjects = owners(a), newObjects = owners(b);
  final originalWires = {for (final w in a.wires) w.id};
  final targetWires = {for (final w in b.wires) w.id};
  final assigned = <WireEndpoint, String>{};
  WireEndpoint resolve(WireEndpoint ref) {
    if (!originalObjects.contains(ref.ownerId)) return ref;
    final key = pinNames[ref] ?? (throw blockPinConflict(ref.ownerId));
    final confirmed = request.ports[key];
    final to = newPins[confirmed ?? key];
    if (to == null ||
        confirmed == null && to != ref ||
        assigned.putIfAbsent(to, () => key) != key)
      throw blockPinConflict(key);
    return to;
  }

  late final oldDevices = {for (final d in sheet.devices) d.id: d};
  late final newDevices = {for (final d in devices) d.id: d};
  Wire outside(Wire w) {
    if (targetWires.contains(w.id) ||
        originalWires.contains(w.id) ||
        !originalObjects.contains(w.from.ownerId) &&
            !originalObjects.contains(w.to.ownerId))
      return w;
    final from = resolve(w.from), to = resolve(w.to);
    return WireRouter.follow(
      w,
      oldDevices,
      newDevices,
      newFrom: from,
      newTo: to,
      beforeMarkers: {for (final m in sheet.continuations) m.id: m},
      afterMarkers: {for (final m in markers) m.id: m},
      beforeCorners: {for (final c in sheet.corners) c.id: c},
      afterCorners: {for (final c in corners) c.id: c},
    ).copyWith(from: from, to: to);
  }

  for (var i = 0; i < wires.length; i++) {
    wires[i] = outside(wires[i]);
    if (i % 16 == 15) yield null;
  }
  final updated = sheet.copyWith(
    devices: devices,
    graphics: graphics,
    continuations: markers,
    corners: corners,
    wires: wires,
    blocks: [
      for (final s in sheet.blocks)
        if (s.id == instance.id) after.instance else s,
    ],
  );
  yield null;
  for (final _ in AutoConnect.prepare(updated, previous: sheet)) {
    yield null;
  }
  final expected =
      AutoConnect.automaticWires(b).map((w) => w.orderedEnds).toSet();
  final actual =
      AutoConnect.automaticWires(updated)
          .where(
            (w) =>
                newObjects.contains(w.from.ownerId) ||
                newObjects.contains(w.to.ownerId),
          )
          .map((w) => w.orderedEnds)
          .toSet();
  if (expected.length != actual.length || !expected.containsAll(actual))
    throw _wiring;

  final kept = components.map((c) => c.id).toSet();
  final existingWires = {for (final w in sheet.wires) w.id: w};
  final keptWires = updated.wires.map((w) => w.id).toSet();
  final removed = originalObjects.difference(newObjects);
  final oldOwned = {for (final c in before.preview.components) c.id};
  final oldLinks = before.preview.electricalLinks;
  final newLinks = after.preview.electricalLinks;
  final localLinks = project.electricalLinks.selected(localComponents);
  final linksChanged = !sameJson(oldLinks.toJson(), newLinks.toJson());
  if (linksChanged && !sameJson(localLinks.toJson(), oldLinks.toJson()))
    throw blockConflict(instance.id);
  for (final id in oldOwned.difference(kept)) {
    if (project.electricalLinks.bridges.any(
          (b) =>
              b.touches(id) &&
              !(oldOwned.contains(b.a.componentId) &&
                  oldOwned.contains(b.b.componentId)),
        ) ||
        project.electricalLinks.pairs.any(
          (p) => p.other(id) != null && !oldOwned.contains(p.other(id)),
        ))
      throw blockConflict(id);
  }
  yield null;
  batch.addAll([
    for (final command in after.dependencies)
      if (command is InstallSymbol ||
          command is AddArticles ||
          command is AddTerminalStrip ||
          command is AddContinuationLink &&
              project.continuationLinkById(command.link.id) == null)
        command,
    if (linksChanged) ...[
      for (final bridge in localLinks.bridges) RemoveTerminalBridge(bridge),
      for (final pair in localLinks.pairs) UnpairConnector(pair.plugId),
    ],
    for (final c in components)
      if (!originals.containsKey(c.id))
        AddComponent(c)
      else if (!identical(c, originals[c.id]))
        UpdateComponent(c),
    if (linksChanged) ...[
      for (final bridge in newLinks.bridges) AddTerminalBridge(bridge),
      for (final pair in newLinks.pairs) PairConnectors(pair),
    ],
    for (final c in before.preview.components)
      if (!kept.contains(c.id) && originals.containsKey(c.id))
        DeleteComponent(c.id),
    for (final w in sheet.wires)
      if (!keptWires.contains(w.id)) DeleteWire(sheet.id, w.id),
    if (sheet.devices.any((d) => removed.contains(d.id)))
      DeleteDevices(sheet.id, {
        for (final d in sheet.devices)
          if (removed.contains(d.id)) d.id,
      }),
    for (final m in sheet.continuations)
      if (removed.contains(m.id)) DeleteContinuationMarker(sheet.id, m.id),
    for (final c in sheet.corners)
      if (removed.contains(c.id)) DeleteConnectionCorner(sheet.id, c.id),
    UpdateSheet(updated),
    for (final wire in updated.wires)
      if (existingWires[wire.id]?.joins(wire.from, wire.to) != true)
        UpdateWire(sheet.id, wire),
  ]);
}

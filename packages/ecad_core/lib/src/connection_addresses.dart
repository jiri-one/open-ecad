// SPDX-License-Identifier: GPL-3.0-or-later
part of 'resolver.dart';

typedef WiringPointId = ({String terminalId, String? sideId});
typedef ContactOccurrence = ({Sheet sheet, Device device, ResolvedPort port});

int comparePrintedSheets(Sheet a, Sheet b) {
  final order = naturalCompare(fullPageDesignation(a), fullPageDesignation(b));
  return order != 0 ? order : a.id.compareTo(b.id);
}

String scopedName(String name, String scope) =>
    scope.isEmpty ? name : '$name [$scope]';

final class _Address {
  _Address(this.id, String label, {this.qualifier, this.secondary = false})
    : natural = printedText(label);
  final String id, natural;
  final String? qualifier;
  final bool secondary;
  late final String text;
  final refs = <(String, WireEndpoint)>[];
}

typedef _AddressHit =
    ({_Address owner, String text, String sheetId, WireEndpoint ref});

final class PhysicalPoint {
  PhysicalPoint._(String terminalId, String? sideId, this._label)
    : identity = (terminalId: terminalId, sideId: sideId);

  final WiringPointId identity;
  final String _label;
  late final _Address _assigned;
  String get address => _assigned.text;
  late final String label;
  final _occurrences = <ContactOccurrence>[];
  Iterable<ContactOccurrence> get occurrences => _occurrences;
}

final class ConnectionAddresses {
  ConnectionAddresses._(this._resolver);
  final ProjectResolver _resolver;
  final _sides = <String, Map<String, PhysicalPoint>>{};
  final _unknown = <String, PhysicalPoint>{};
  final _ports = <TerminalRef, PhysicalPoint>{};
  final _leads = <String, int>{};
  final _devices = <String, String>{};
  final _names = <String, _Address>{};
  final _renamed = <_Address>[];
  final _strips = <String, _Address>{};
  final _numbers = <String, _Address>{};
  final _tiers = <String, Map<String, _Address>>{};
  final _terminals = <String, _Address>{};
  final _links = <String, _Address>{};
  final _endpoints = <WireEndpoint, _Address>{};
  final _issued = <String, _Address>{};
  final _portOwners = <String, List<_Address>>{};
  final _aliases = <String, List<_AddressHit>>{};
  final _markerAliases = <String, List<(_Address, String)>>{};
  final _short = <_Address, (StructureContext, String)>{};

  Iterable<PhysicalPoint> sides(String id) => _sides[id]!.values;
  PhysicalPoint? unassigned(String id) => _unknown[id];
  PhysicalPoint? point(WireEndpoint ref) => _ports[ref];
  String device(String id) => _devices[id]!;
  String componentName(String id) => _names[id]?.text ?? '';
  String terminal(String id) => _terminals[id]!.text;
  String? endpoint(WireEndpoint ref) => _endpoints[ref]?.text;
  String? continuation(String id) => _links[id]?.text;
  String stripLabel(TerminalStrip strip) => _strips[strip.id]!.text;
  String terminalNumber(String id) => _numbers[id]!.text;
  String printedDesignation(String query) {
    final text = printedText(query);
    return _issued[text.toLowerCase()]?.text ?? text;
  }

  Iterable<
    ({
      String name,
      String printed,
      String? sheetId,
      WireEndpoint? ref,
      String? componentId,
    })
  >
  get conflicts sync* {
    for (final item in _renamed) {
      final site = item.refs.firstOrNull;
      yield (
        name: item.natural,
        printed: item.text,
        sheetId: site?.$1,
        ref: site?.$2,
        componentId: _names[item.id] == item ? item.id : null,
      );
    }
  }

  String relativeDevice(Device device, Sheet source) {
    final component = _resolver.components[device.componentId]!;
    final name = _resolver.fullDesignation(
      component,
      functionId: device.functionId,
    );
    final owner = _issued[printedTextKey(name)];
    if (owner == null) return name;
    final short = _short[owner];
    if (short != null && short.$1 == source.structure) {
      final hits = _lookup(short.$2, source.id, forNet: true);
      if (hits.isNotEmpty && hits.every((hit) => hit.ref.ownerId == device.id))
        return short.$2;
    }
    return owner.text;
  }

  String? relativePort(TerminalRef ref, Sheet source) {
    final owner = _endpoints[ref];
    if (owner == null) return null;
    final short = _short[owner];
    if (short != null && short.$1 == source.structure) {
      final hit = _lookup(short.$2, source.id, forNet: true).singleOrNull;
      if (hit?.ref == ref) return short.$2;
    }
    return owner.text;
  }

  void _registerAliases(ContactOccurrence site, _Address address) {
    final (:sheet, :device, :port) = site;
    final c = _resolver.components[device.componentId]!;
    final context = _resolver.contextFor(c);
    final base = _devices[port.node.terminalId]!;
    void add(String text, _Address owner) {
      for (final form in {text, csvCellText(text)}) {
        final key = _portKey(form);
        if (_issued.containsKey(printedTextKey(form)) ||
            _portOwners.containsKey(key))
          continue;
        (_aliases[key] ??= []).add((
          owner: owner,
          text: form,
          sheetId: sheet.id,
          ref: port.ref,
        ));
      }
    }

    final byId = '$base:${port.ref.portId}';
    if (byId != address.text) add(byId, address);
    if (context.isEmpty || context != sheet.structure) return;
    final prefix = printedText(context.prefix);
    if (prefix.isEmpty || !address.text.startsWith(prefix)) return;
    void shorten(_Address owner) {
      final short = owner.text.substring(prefix.length);
      _short[owner] = (context, short);
      add(short, owner);
    }

    shorten(address);
    final name = _names[c.id] ?? _terminals[port.node.terminalId]!;
    if (name != address && name.text.startsWith(prefix)) shorten(name);
    if (byId != address.text && byId.startsWith(prefix)) {
      add(byId.substring(prefix.length), address);
    }
  }

  int leads(String id) => _leads[id] ?? 0;

  Iterable<({String text, Sheet sheet, WireEndpoint ref})> occurrences(
    String text,
  ) sync* {
    for (final hit in _lookup(text, null)) {
      yield (
        text: hit.text,
        sheet: _resolver.requireSheet(hit.sheetId),
        ref: hit.ref,
      );
    }
  }

  static final _dashes = RegExp(r'^-+');
  static String _labelKey(String label) =>
      printedTextKey(label).replaceFirst(_dashes, '');
  static String _portKey(String address) =>
      designationKey(printedText(address)).replaceFirst(_dashes, '');

  List<_Address> _globalOwners(String text) {
    final printed = _issued[printedTextKey(text)];
    if (printed != null) return [printed];
    final port = _portKey(text);
    final aliases = _portOwners[port];
    if (aliases == null) return const [];
    if (aliases.length == 1) return aliases;
    final key = designationKey(printedText(text));
    final exact = aliases.where((a) => designationKey(a.text) == key).toList();
    return exact.isEmpty ? aliases : exact;
  }

  Iterable<_AddressHit> _candidates(String text) sync* {
    final key = printedTextKey(text);
    final owners = <_Address, String>{
      for (final owner in _globalOwners(text)) owner: owner.text,
      for (final tier in _tiers[key]?.values ?? const <_Address>[])
        tier: terminalNumber(tier.id),
    };
    // An unplaced or excluded owner still reserves its full printed address.
    if (owners.isNotEmpty) {
      for (final MapEntry(key: owner, value: name) in owners.entries) {
        final csv = csvCellText(name);
        final label = printedTextKey(csv) == key ? csv : name;
        for (final (sheetId, ref) in owner.refs) {
          yield (owner: owner, text: label, sheetId: sheetId, ref: ref);
        }
      }
      return;
    }
    yield* _aliases[_portKey(text)] ?? const [];
    for (final (owner, label)
        in _markerAliases[_labelKey(text)] ?? const <(_Address, String)>[]) {
      for (final (sheetId, ref) in owner.refs) {
        yield (owner: owner, text: label, sheetId: sheetId, ref: ref);
      }
    }
  }

  List<_AddressHit> _lookup(
    String text,
    String? sheetId, {
    String? stripId,
    bool forNet = false,
    bool localOnly = false,
  }) {
    final local = <WireEndpoint, _AddressHit>{};
    final remote = <WireEndpoint, _AddressHit>{};
    final source = sheetId == null ? null : _resolver.requireSheet(sheetId);
    late final linked = {
      for (final marker in source!.continuations)
        for (final target in _resolver.continuations.drawingTargets(marker))
          target.sheet.id,
    };
    for (final hit in _candidates(text)) {
      final sheet = _resolver.requireSheet(hit.sheetId);
      if (forNet && !_resolver.project.analyses(sheet)) continue;
      final ref = hit.ref;
      if (stripId != null &&
          (ref is! TerminalRef ||
              _resolver
                      .components[sheet.deviceById(ref.deviceId)?.componentId]
                      ?.terminal
                      ?.stripId !=
                  stripId))
        continue;
      if (source == null || source.id == hit.sheetId) {
        local[ref] = hit;
      } else if (!localOnly &&
          (hit.text == hit.owner.text || _short[hit.owner]?.$2 == hit.text)) {
        remote[ref] = hit;
      }
    }
    if (local.isNotEmpty || remote.isEmpty) return local.values.toList();
    // Only a continuation can introduce a remote printed address on this sheet.
    return remote.values.any((hit) => linked.contains(hit.sheetId))
        ? remote.values.toList()
        : const [];
  }

  Set<WireEndpoint> _matching(
    String text,
    String? sheetId,
    String? stripId,
    bool forNet,
    bool localOnly,
  ) {
    final hits = _lookup(
      text,
      sheetId,
      stripId: stripId,
      forNet: forNet,
      localOnly: localOnly,
    );
    final matches = hits.map((hit) => hit.ref).toSet();
    if (hits.any((hit) => hit.owner != hits.first.owner))
      throw AmbiguousPort(text, matches);
    return matches;
  }

  void _declare(Component c, ComponentTerminal t, DeviceKind? kind) {
    final sides = _sides[t.id] ??= {};
    if (kind == null || kind == DeviceKind.terminal && c.terminal != null)
      return;
    final symbol = definitionFor(kind);
    if (!symbol.isFeedthrough) return;
    for (final (i, port) in symbol.ports.indexed) {
      final label =
          c.terminal?.connectionPoints[port.id] ??
          (kind == DeviceKind.plugPair
              ? '${t.designation}.${i + 1}'
              : port.label);
      sides.putIfAbsent(port.id, () => PhysicalPoint._(t.id, port.id, label));
    }
  }

  Iterable<void> _build() sync* {
    final other = <_Address>[];
    final occurrences = <ContactOccurrence>[];
    yield* _declareComponents();
    yield* _collectSites(occurrences, other);
    yield* _bindSites(occurrences);
    yield* _allocateContacts(other);
    yield* _indexSites(occurrences);
  }

  Iterable<void> _declareComponents() sync* {
    for (final c in _resolver.project.components) {
      final model = c.electrical;
      if (model == null) {
        yield null;
        continue;
      }
      for (final f in model.functions) {
        if (f.terminalIds.length != 1) continue;
        final t = model.terminalById(f.terminalIds.single);
        if (t != null) _declare(c, t, f.symbolKind);
      }
      yield null;
    }
  }

  Iterable<void> _collectSites(
    List<ContactOccurrence> occurrences,
    List<_Address> other,
  ) sync* {
    final project = _resolver.project;
    final language = project.documentLanguage;
    final scoped = <String>{};
    for (final link in project.continuationLinks) {
      if (link.scope.isNotEmpty && link.label.trim().isNotEmpty) {
        scoped.add(printedTextKey(link.label));
      }
      yield null;
    }
    for (final link in project.continuationLinks) {
      if (link.label.trim().isEmpty) continue;
      final scope =
          link.scope.isEmpty && scoped.contains(printedTextKey(link.label))
              ? Msg.projectCaption.render(language)
              : link.scope;
      final a = _Address('link:${link.id}', scopedName(link.label, scope));
      other.add(a);
      _links[link.id] = a;
      for (final key in {_labelKey(link.label), _labelKey(a.natural)}) {
        (_markerAliases[key] ??= []).add((a, link.label));
      }
      yield null;
    }
    final sheets = project.pages.toList();
    yield null;
    yield* sortInSteps(sheets, comparePrintedSheets);
    for (final sheet in sheets) {
      final devices = sheet.devices.toList();
      yield* sortInSteps(devices, (a, b) {
        final y = a.position.y.compareTo(b.position.y);
        if (y != 0) return y;
        final x = a.position.x.compareTo(b.position.x);
        return x != 0 ? x : a.id.compareTo(b.id);
      });
      for (final device in devices) {
        final c = _resolver.components[device.componentId];
        if (c == null) continue;
        for (final port in _resolver._resolvedPorts(device)) {
          final id = port.node.terminalId!;
          final t = c.electrical!.terminalById(id)!;
          _declare(c, t, device.kind);
          if (device.kind == DeviceKind.terminal) {
            final key = port.ref.portId;
            _sides[id]!.putIfAbsent(
              key,
              () => PhysicalPoint._(id, key, port.rawLabel),
            );
          }
          occurrences.add((sheet: sheet, device: device, port: port));
          yield null;
        }
      }
      for (final marker in sheet.continuations) {
        final a = _links[marker.linkId];
        if (a == null) continue;
        final ref = ContinuationRef(markerId: marker.id);
        a.refs.add((sheet.id, ref));
        _endpoints[ref] = a;
        yield null;
      }
      if (sheet.corners.isNotEmpty) {
        yield* AutoConnect.prepare(sheet);
        for (final wire in _resolver.wires(sheet)) {
          for (final ref in [wire.from, wire.to]) {
            if (ref is CornerRef)
              _leads[ref.cornerId] = leads(ref.cornerId) + 1;
          }
          yield null;
        }
        for (final corner in sheet.corners) {
          final kind =
              leads(corner.id) < 2 ? Msg.reportOpenEnd : Msg.reportJunction;
          for (final arm in corner.arms) {
            final ref = CornerRef(cornerId: corner.id, portId: arm);
            final a = _Address(
              'corner:${ref.orderKey}',
              '${kind.render(language)} (${corner.id}:$arm)',
            );
            a.refs.add((sheet.id, ref));
            _endpoints[ref] = a;
            other.add(a);
          }
          yield null;
        }
      }
      yield null;
    }
  }

  Iterable<void> _bindSites(List<ContactOccurrence> occurrences) sync* {
    final project = _resolver.project;
    for (final occurrence in occurrences) {
      final (:sheet, :device, :port) = occurrence;
      final id = port.node.terminalId!;
      final c = _resolver.components[device.componentId]!;
      final t = c.electrical!.terminalById(id)!;
      final sides = _sides[id]!;
      final PhysicalPoint point;
      if (device.symbol is PortBlockSpec &&
          (c.terminal != null || sides.keys.any((key) => key.isNotEmpty))) {
        // A block binds the terminal without identifying one of its physical sides.
        point =
            _unknown[id] ??= PhysicalPoint._(
              id,
              null,
              c.terminal == null ? t.designation : '',
            );
      } else {
        point =
            sides[port.ref.portId] ??
            (sides[''] ??= PhysicalPoint._(id, '', t.designation));
      }
      _ports[port.ref] = point;
      if (port.connectable && project.analyses(sheet))
        point._occurrences.add(occurrence);
      yield null;
    }
  }

  Iterable<void> _allocateNames() sync* {
    final project = _resolver.project;
    for (final c in project.components) {
      if (c.terminal == null && (c.designation?.trim().isNotEmpty ?? false)) {
        _names[c.id] = _Address(
          c.id,
          _resolver.sourceDesignation(c),
          secondary: c.kind == ComponentKind.material,
        );
      }
      yield null;
    }
    for (final strip in project.terminalStrips) {
      _strips[strip.id] = _Address(strip.id, strip.reference.full);
      yield null;
    }
    yield* _allocate(_strips.values.followedBy(_names.values), _issued);
    final groups = <String, List<_Address>>{};
    for (final c in project.components) {
      final stripId = c.terminal?.stripId;
      if (stripId == null || !_strips.containsKey(stripId)) {
        yield null;
        continue;
      }
      for (final f in c.electrical!.functions) {
        final id = f.terminalIds.single;
        final number = _Address(id, _resolver.terminalKey(c, f.id));
        _numbers[id] = number;
        (groups[stripId] ??= []).add(number);
        yield null;
      }
    }
    for (final MapEntry(key: stripId, value: numbers) in groups.entries) {
      final local = <String, _Address>{};
      yield* _allocate(numbers, local);
      for (final number in numbers) {
        final base = '${_strips[stripId]!.text}:${number.text}';
        _terminals[number.id] = _Address(number.id, base);
        yield null;
      }
      for (final entry in local.entries) {
        (_tiers[entry.key] ??= {})[stripId] = _terminals[entry.value.id]!;
        yield null;
      }
    }
    yield* _allocate(_terminals.values, _issued);
  }

  Iterable<void> _allocateContacts(List<_Address> other) sync* {
    final project = _resolver.project;
    final language = project.documentLanguage;
    final unknown = Msg.reportUnassignedSide.render(language);
    final pin = Msg.reportPin.render(language);
    yield null;
    final ports = <_Address>[];
    for (final c in project.components) {
      final model = c.electrical;
      if (model == null) continue;
      for (final t in model.terminals) {
        final id = t.id;
        final tier = _terminals[id];
        final base = _devices[id] = tier?.text ?? _names[c.id]?.text ?? '';
        final sides = _sides[id] ??= {};
        if (c.terminal case final assignment?) {
          for (final entry in assignment.connectionPoints.entries) {
            if (!sides.containsKey(entry.key)) {
              ports.add(
                _Address(
                  'unplaced:${id.length}:$id:${entry.key}',
                  '$base:${entry.value}',
                ),
              );
            }
          }
        }
        if (sides.isEmpty) {
          sides[''] = PhysicalPoint._(
            id,
            '',
            c.terminal == null ? t.designation : '',
          );
        }
        for (final side in [
          ...sides.values,
          if (_unknown[id] case final point?) point,
        ]) {
          final raw = side._label.isEmpty ? base : '$base:${side._label}';
          final key = side.identity.sideId;
          if (tier != null && key == '') {
            side._assigned = tier;
            continue;
          }
          side._assigned = _Address(
            key == null ? 'block:$id' : 'contact:${id.length}:$id:$key',
            key == null ? '$raw [$unknown]' : raw,
          );
          ports.add(side._assigned);
        }
        if (tier == null) {
          if (sides[''] case final point?) {
            _terminals[id] = point._assigned;
          } else {
            final a = _Address(
              'terminal:$id',
              '$base:${t.designation}',
              qualifier: pin,
            );
            _terminals[id] = a;
            ports.add(a);
          }
        }
        yield null;
      }
    }

    yield* _allocate(other.followedBy(ports), _issued);
    for (final address in ports.followedBy(
      _numbers.keys.map((id) => _terminals[id]!),
    )) {
      (_portOwners[_portKey(address.text)] ??= []).add(address);
      yield null;
    }
    for (final entry in _sides.entries) {
      final base = _devices[entry.key]!;
      for (final side in [
        ...entry.value.values,
        if (_unknown[entry.key] case final point?) point,
      ]) {
        final text = side.address;
        side.label =
            text == base
                ? ''
                : text.startsWith('$base:')
                ? text.substring(base.length + 1)
                : text;
      }
      yield null;
    }
  }

  Iterable<void> _indexSites(List<ContactOccurrence> occurrences) sync* {
    for (final occurrence in occurrences) {
      final port = occurrence.port;
      final address = _ports[port.ref]!._assigned;
      _endpoints[port.ref] = address;
      if (port.connectable) {
        final site = (occurrence.sheet.id, port.ref);
        address.refs.add(site);
        _registerAliases(occurrence, address);
        final terminal = _terminals[port.node.terminalId]!;
        if (!identical(terminal, address)) terminal.refs.add(site);
        final c = _resolver.components[occurrence.device.componentId]!;
        (_names[c.id] ?? _strips[c.terminal?.stripId])?.refs.add(site);
      }
      yield null;
    }
  }

  Iterable<void> _allocate(
    Iterable<_Address> requests,
    Map<String, _Address> issued,
  ) sync* {
    bool issue(_Address item, String text) {
      final key = text.toLowerCase();
      final csv = csvCellText(key);
      if (issued.containsKey(key) || issued.containsKey(csv)) return false;
      issued[key] = issued[csv] = item;
      item.text = text;
      return true;
    }

    final ordered = <_Address>[];
    for (final item in requests) {
      ordered.add(item);
      if (ordered.length % 32 == 0) yield null;
    }
    yield* sortInSteps(ordered, (a, b) {
      if (a.secondary != b.secondary) return a.secondary ? 1 : -1;
      if ((a.qualifier == null) != (b.qualifier == null)) {
        return a.qualifier == null ? -1 : 1;
      }
      return a.id.compareTo(b.id);
    });
    final collisions = <_Address>[];
    // Reserve all literal names before allocating suffixes that may themselves be pin names.
    for (final item in ordered) {
      if (item.natural.isEmpty || !issue(item, item.natural)) {
        collisions.add(item);
        if (item.natural.isNotEmpty &&
            item.qualifier == null &&
            issued[printedTextKey(item.natural)]?.natural.toLowerCase() ==
                item.natural.toLowerCase()) {
          _renamed.add(item);
        }
      }
      yield null;
    }
    final next = <String, int>{};
    for (final item in collisions) {
      final base =
          item.natural.isEmpty
              ? '[1]'
              : item.qualifier == null
              ? item.natural
              : '${item.natural} [${item.qualifier}]';
      final key = printedTextKey(base);
      var text = base;
      while (!issue(item, text)) {
        final n = next[key] ?? 2;
        next[key] = n + 1;
        text = '$base [$n]';
        yield null;
      }
      yield null;
    }
  }
}

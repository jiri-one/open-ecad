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
  _Address(
    this.id,
    String label, {
    this.qualifier,
    this.secondary = false,
    this.componentId,
    this.stripId,
  }) : natural = printedText(label);
  final String id, natural;
  final String? qualifier, componentId, stripId;
  final bool secondary;
  late final String text;
  final refs = <(String, WireEndpoint)>[];
}

enum _FormKind { full, tier, relative, local, label }

enum _FormKey { printed, designation, label }

typedef _Site = (String, WireEndpoint);
typedef _AddressForm =
    ({_Address owner, _FormKind kind, String text, _Site? site});

typedef _AddressHit = ({_Address owner, String text, _Site? site});

final class PhysicalPoint {
  PhysicalPoint._(String terminalId, String? sideId, this._label)
    : identity = (terminalId: terminalId, sideId: sideId);

  final WiringPointId identity;
  final String _label;
  late final _Address _assigned;
  String get address => _assigned.text;
  late final String label;
  final _occurrences = <(String, Device, String)>[];
}

final class _AddressData {
  final sides = <String, Map<String, PhysicalPoint>>{};
  final unknown = <String, PhysicalPoint>{};
  final ports = <TerminalRef, PhysicalPoint>{};
  final leads = <String, int>{};
  final devices = <String, String>{};
  final names = <String, _Address>{};
  final renamed = <_Address>[];
  final strips = <String, _Address>{};
  final numbers = <String, _Address>{};
  final terminals = <String, _Address>{};
  final links = <String, _Address>{};
  final endpoints = <WireEndpoint, _Address>{};
  final issued = <String, _Address>{};
  final forms = <(String, _FormKey), List<_AddressForm>>{};
  final short = <_Address, (StructureContext, String)>{};
}

final class ConnectionAddresses {
  ConnectionAddresses._(this._resolver, [_AddressData? data])
    : _data = data ?? _AddressData();
  final _AddressData _data;
  final ProjectResolver _resolver;
  Iterable<PhysicalPoint> sides(String id) => _data.sides[id]!.values;
  PhysicalPoint? unassigned(String id) => _data.unknown[id];
  PhysicalPoint? point(WireEndpoint ref) => _data.ports[ref];
  String device(String id) => _data.devices[id]!;
  String componentName(String id) => _data.names[id]?.text ?? '';
  String terminal(String id) => _data.terminals[id]!.text;
  String? endpoint(WireEndpoint ref) => _data.endpoints[ref]?.text;
  String? continuation(String id) => _data.links[id]?.text;
  String stripLabel(TerminalStrip strip) => _data.strips[strip.id]!.text;
  String terminalNumber(String id) => _data.numbers[id]!.text;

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
    for (final item in _data.renamed) {
      final site = item.refs.firstOrNull;
      yield (
        name: item.natural,
        printed: item.text,
        sheetId: site?.$1,
        ref: site?.$2,
        componentId: _data.names[item.id] == item ? item.id : null,
      );
    }
  }

  String deviceReference(
    TerminalRef ref,
    Sheet source, {
    required bool shorten,
  }) {
    final owner =
        _data.names[_data.endpoints[ref]!.componentId] ??
        _data.terminals[_data.ports[ref]!.identity.terminalId]!;
    bool identifies(String name) {
      final hits = _lookup(name, source.id, forNet: true);
      return hits.isNotEmpty &&
          hits.every((h) => h.site?.$2.ownerId == ref.deviceId);
    }

    final short = _data.short[owner];
    if (shorten &&
        short != null &&
        short.$1 == source.structure &&
        identifies(short.$2)) {
      return short.$2;
    }
    return identifies(owner.text) ? owner.text : endpoint(ref)!;
  }

  String? relativePort(TerminalRef ref, Sheet source) {
    final owner = _data.endpoints[ref];
    if (owner == null) return null;
    final short = _data.short[owner];
    if (short != null && short.$1 == source.structure) {
      final hit = _lookup(short.$2, source.id, forNet: true).singleOrNull;
      if (hit?.site?.$2 == ref) return short.$2;
    }
    return owner.text;
  }

  static final _dashes = RegExp(r'^-+');

  void _register(_Address owner, String value, _FormKind kind, {_Site? site}) {
    for (final text in {value, csvCellText(value)}) {
      final key = printedTextKey(text);
      final form = (owner: owner, kind: kind, text: text, site: site);
      if (kind != _FormKind.label) {
        if (site != null && _data.issued.containsKey(key)) continue;
        (_data.forms[(key, _FormKey.printed)] ??= []).add(form);
      }
      final label = owner.componentId == null && owner.stripId == null;
      final alias = (label ? key : designationKey(key)).replaceFirst(
        _dashes,
        '',
      );
      final type = label ? _FormKey.label : _FormKey.designation;
      (_data.forms[(alias, type)] ??= []).add(form);
    }
  }

  Iterable<_AddressForm> _find(String text) {
    final key = printedTextKey(text);
    final exact = _data.forms[(key, _FormKey.printed)];
    if (exact != null) return exact;
    final normalized = designationKey(key);
    final plain = key.replaceFirst(_dashes, '');
    final alias = normalized.replaceFirst(_dashes, '');
    final matches = [
      ...?_data.forms[(alias, _FormKey.designation)],
      ...?_data.forms[(plain, _FormKey.label)],
    ];
    final same =
        matches
            .where((f) => designationKey(printedTextKey(f.text)) == normalized)
            .toList();
    return same.isEmpty ? matches : same;
  }

  void _registerAliases(ContactOccurrence occurrence, _Address address) {
    final (:sheet, :device, :port) = occurrence;
    final c = _resolver.components[device.componentId]!;
    final context = _resolver.contextFor(c);
    final base = _data.devices[port.node.terminalId]!;
    final site = (sheet.id, port.ref);
    final byId = '$base:${port.ref.portId}';
    if (byId != address.text)
      _register(address, byId, _FormKind.local, site: site);
    if (context.isEmpty || context != sheet.structure) return;
    final prefix = printedText(context.prefix);
    if (prefix.isEmpty || !address.text.startsWith(prefix)) return;
    void shorten(_Address owner) {
      final short = owner.text.substring(prefix.length);
      _data.short[owner] = (context, short);
      _register(owner, short, _FormKind.relative, site: site);
    }

    shorten(address);
    final name = _data.names[c.id] ?? _data.terminals[port.node.terminalId]!;
    if (name != address && name.text.startsWith(prefix)) shorten(name);
    if (byId != address.text && byId.startsWith(prefix)) {
      _register(
        address,
        byId.substring(prefix.length),
        _FormKind.local,
        site: site,
      );
    }
  }

  int leads(String id) => _data.leads[id] ?? 0;

  Iterable<ContactOccurrence> placements(PhysicalPoint point) sync* {
    for (final (id, device, port) in point._occurrences) {
      yield (
        sheet: _resolver.requireSheet(id),
        device: device,
        port: _resolver.port(device, port)!,
      );
    }
  }

  Set<String> componentIds(String text) => {
    for (final form in _find(text))
      if (form.kind == _FormKind.full &&
          form.owner.componentId != null &&
          (_data.names[form.owner.componentId] == form.owner ||
              _data.numbers.containsKey(form.owner.id)))
        form.owner.componentId!,
  };

  Iterable<
    ({
      String text,
      Sheet? sheet,
      WireEndpoint? ref,
      String? componentId,
      String? unplacedDesignation,
    })
  >
  search(String text) sync* {
    for (final hit in _lookup(text, null)) {
      final site = hit.site;
      if (site == null && hit.owner.componentId == null) continue;
      yield (
        text: hit.text,
        sheet: site == null ? null : _resolver.requireSheet(site.$1),
        ref: site?.$2,
        componentId: hit.owner.componentId,
        unplacedDesignation:
            site == null && _data.numbers.containsKey(hit.owner.id)
                ? hit.owner.text
                : null,
      );
    }
  }

  Iterable<({String text, Sheet sheet, WireEndpoint ref})> occurrences(
    String text,
  ) sync* {
    for (final hit in search(text)) {
      if (hit.ref != null)
        yield (text: hit.text, sheet: hit.sheet!, ref: hit.ref!);
    }
  }

  List<_AddressHit> _lookup(
    String text,
    String? sheetId, {
    String? stripId,
    bool forNet = false,
    bool localOnly = false,
  }) {
    final local = <Object, _AddressHit>{};
    final remote = <WireEndpoint, _AddressHit>{};
    final source = sheetId == null ? null : _resolver.requireSheet(sheetId);
    late final linked = {
      for (final marker in source!.continuations)
        for (final target in _resolver.continuations.drawingTargets(marker))
          target.sheet.id,
    };
    for (final form in _find(text)) {
      final owner = form.owner;
      if (stripId != null && stripId != owner.stripId) continue;
      if (source == null && owner.refs.isEmpty) {
        local[owner] = (owner: owner, text: form.text, site: null);
      }
      for (final site in form.site == null ? owner.refs : [form.site!]) {
        final (id, ref) = site;
        if (forNet && !_resolver.project.analyses(_resolver.requireSheet(id)))
          continue;
        final hit = (owner: owner, text: form.text, site: site);
        if (source == null || source.id == id) {
          local[ref] = hit;
        } else if (!localOnly &&
            (form.kind == _FormKind.full || form.kind == _FormKind.relative)) {
          remote[ref] = hit;
        }
      }
    }
    if (local.isNotEmpty || remote.isEmpty) return local.values.toList();
    // Only a continuation can introduce a remote printed address on this sheet.
    return remote.values.any((hit) => linked.contains(hit.site!.$1))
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
    final matches = hits.map((hit) => hit.site?.$2).nonNulls.toSet();
    if (hits.any((hit) => hit.owner != hits.first.owner)) {
      throw AmbiguousPort._fromHits(text, hits);
    }
    return matches;
  }

  void _declare(Component c, ComponentTerminal t, DeviceKind? kind) {
    final sides = _data.sides[t.id] ??= {};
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
      _data.links[link.id] = a;
      for (final label in {link.label, a.natural}) {
        _register(a, label, _FormKind.label);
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
            _data.sides[id]!.putIfAbsent(
              key,
              () => PhysicalPoint._(id, key, port.rawLabel),
            );
          }
          occurrences.add((sheet: sheet, device: device, port: port));
          yield null;
        }
      }
      for (final marker in sheet.continuations) {
        final a = _data.links[marker.linkId];
        if (a == null) continue;
        final ref = ContinuationRef(markerId: marker.id);
        a.refs.add((sheet.id, ref));
        _data.endpoints[ref] = a;
        yield null;
      }
      if (sheet.corners.isNotEmpty) {
        yield* AutoConnect.prepare(sheet);
        for (final wire in _resolver.wires(sheet)) {
          for (final ref in [wire.from, wire.to]) {
            if (ref is CornerRef)
              _data.leads[ref.cornerId] = leads(ref.cornerId) + 1;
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
            _data.endpoints[ref] = a;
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
      final sides = _data.sides[id]!;
      final PhysicalPoint point;
      if (device.symbol is PortBlockSpec &&
          (c.terminal != null || sides.keys.any((key) => key.isNotEmpty))) {
        // A block binds the terminal without identifying one of its physical sides.
        point =
            _data.unknown[id] ??= PhysicalPoint._(
              id,
              null,
              c.terminal == null ? t.designation : '',
            );
      } else {
        point =
            sides[port.ref.portId] ??
            (sides[''] ??= PhysicalPoint._(id, '', t.designation));
      }
      _data.ports[port.ref] = point;
      if (port.connectable && project.analyses(sheet))
        point._occurrences.add((sheet.id, device, port.ref.portId));
      yield null;
    }
  }

  Iterable<void> _allocateNames() sync* {
    final project = _resolver.project;
    for (final c in project.components) {
      if (c.terminal == null && (c.designation?.trim().isNotEmpty ?? false)) {
        _data.names[c.id] = _Address(
          c.id,
          _resolver.sourceDesignation(c),
          secondary: c.kind == ComponentKind.material,
          componentId: c.id,
        );
      }
      yield null;
    }
    for (final strip in project.terminalStrips) {
      _data.strips[strip.id] = _Address(
        strip.id,
        strip.reference.full,
        stripId: strip.id,
      );
      yield null;
    }
    yield* _allocate(
      _data.strips.values.followedBy(_data.names.values),
      _data.issued,
    );
    final groups = <String, List<_Address>>{};
    for (final c in project.components) {
      final stripId = c.terminal?.stripId;
      if (stripId == null || !_data.strips.containsKey(stripId)) {
        yield null;
        continue;
      }
      for (final f in c.electrical!.functions) {
        final id = f.terminalIds.single;
        final number = _Address(
          id,
          _resolver.terminalKey(c, f.id),
          componentId: c.id,
          stripId: stripId,
        );
        _data.numbers[id] = number;
        (groups[stripId] ??= []).add(number);
        yield null;
      }
    }
    for (final MapEntry(key: stripId, value: numbers) in groups.entries) {
      yield* _allocate(numbers, {});
      for (final number in numbers) {
        final base = '${_data.strips[stripId]!.text}:${number.text}';
        final owner = _Address(
          number.id,
          base,
          componentId: number.componentId,
          stripId: stripId,
        );
        _data.terminals[number.id] = owner;
        _register(owner, number.text, _FormKind.tier);
        yield null;
      }
    }
    yield* _allocate(_data.terminals.values, _data.issued);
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
        final tier = _data.terminals[id];
        final base =
            _data.devices[id] = tier?.text ?? _data.names[c.id]?.text ?? '';
        final sides = _data.sides[id] ??= {};
        if (c.terminal case final assignment?) {
          for (final entry in assignment.connectionPoints.entries) {
            if (!sides.containsKey(entry.key)) {
              ports.add(
                _Address(
                  'unplaced:${id.length}:$id:${entry.key}',
                  '$base:${entry.value}',
                  componentId: c.id,
                  stripId: assignment.stripId,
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
          if (_data.unknown[id] case final point?) point,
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
            componentId: c.id,
            stripId: c.terminal?.stripId,
          );
          ports.add(side._assigned);
        }
        if (tier == null) {
          if (sides[''] case final point?) {
            _data.terminals[id] = point._assigned;
          } else {
            final a = _Address(
              'terminal:$id',
              '$base:${t.designation}',
              qualifier: pin,
              componentId: c.id,
            );
            _data.terminals[id] = a;
            ports.add(a);
          }
        }
        yield null;
      }
    }

    yield* _allocate(other.followedBy(ports), _data.issued);
    for (final entry in _data.sides.entries) {
      final base = _data.devices[entry.key]!;
      for (final side in [
        ...entry.value.values,
        if (_data.unknown[entry.key] case final point?) point,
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
      final address = _data.ports[port.ref]!._assigned;
      _data.endpoints[port.ref] = address;
      if (port.connectable) {
        final site = (occurrence.sheet.id, port.ref);
        address.refs.add(site);
        _registerAliases(occurrence, address);
        final terminal = _data.terminals[port.node.terminalId]!;
        if (!identical(terminal, address)) terminal.refs.add(site);
        final c = _resolver.components[occurrence.device.componentId]!;
        (_data.names[c.id] ?? _data.strips[c.terminal?.stripId])?.refs.add(
          site,
        );
      }
      yield null;
    }
  }

  Iterable<void> _allocate(
    Iterable<_Address> requests,
    Map<String, _Address> issued,
  ) sync* {
    bool issue(_Address item, String text) {
      final key = printedTextKey(text);
      final csv = csvCellText(key);
      if (issued.containsKey(key) || issued.containsKey(csv)) return false;
      issued[key] = issued[csv] = item;
      item.text = text;
      if (identical(issued, _data.issued))
        _register(item, text, _FormKind.full);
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
            printedTextKey(
                  issued[printedTextKey(item.natural)]?.natural ?? '',
                ) ==
                printedTextKey(item.natural)) {
          _data.renamed.add(item);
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

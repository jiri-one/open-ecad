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
  _Address(this.id, String label, {this.qualifier})
    : natural = printedText(label);
  final String id, natural;
  final String? qualifier;
  late final String text;
  final refs = <(Sheet, WireEndpoint)>[];
}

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
  final _strips = <String, _Address>{};
  final _numbers = <String, _Address>{};
  final _tiers = <String, Map<String, _Address>>{};
  final _terminals = <String, _Address>{};
  final _links = <String, _Address>{};
  final _endpoints = <WireEndpoint, _Address>{};
  final _issued = <String, _Address>{};
  final _portOwners = <String, List<_Address>>{};
  final _shortOwners = <String, _Address?>{};
  final _short = <_Address, (StructureContext, String)>{};

  Iterable<PhysicalPoint> sides(String id) => _sides[id]!.values;
  PhysicalPoint? unassigned(String id) => _unknown[id];
  PhysicalPoint? point(WireEndpoint ref) => _ports[ref];
  String device(String id) => _devices[id]!;
  String terminal(String id) => _terminals[id]!.text;
  String? endpoint(WireEndpoint ref) => _endpoints[ref]?.text;
  String? continuation(String id) => _links[id]?.text;
  String stripLabel(TerminalStrip strip) => _strips[strip.id]!.text;
  String terminalNumber(String id) => _numbers[id]!.text;

  String? relativePort(TerminalRef ref, StructureContext context) {
    final owner = _endpoints[ref];
    if (owner == null) return null;
    final short = _short[owner];
    if (short != null &&
        short.$1 == context &&
        _shortOwners[_portKey(short.$2)] == owner) {
      return short.$2;
    }
    return owner.text;
  }

  void _registerShort(ContactOccurrence site, _Address address) {
    final context = site.sheet.structure;
    if (context.isEmpty) return;
    final c = _resolver.components[site.device.componentId]!;
    final owner = _resolver.contextFor(c);
    if (owner != context) return;
    final prefix = printedText(owner.prefix);
    if (prefix.isEmpty || !address.text.startsWith(prefix)) return;
    final text = address.text.substring(prefix.length);
    final forms = {text, csvCellText(text)};
    // Even an unplaced port reserves its full address.
    if (forms.any(
      (form) =>
          _issued.containsKey(printedTextKey(form)) ||
          _portOwners.containsKey(_portKey(form)),
    ))
      return;
    _short[address] = (context, text);
    for (final form in forms) {
      _shortOwners.update(
        _portKey(form),
        (known) => known == address ? address : null,
        ifAbsent: () => address,
      );
    }
  }

  int leads(String id) => _leads[id] ?? 0;

  Iterable<({String text, Sheet sheet, WireEndpoint ref})> occurrences(
    String text,
  ) sync* {
    final key = printedTextKey(text);
    for (final MapEntry(key: address, value: name) in _owners(text).entries) {
      final csv = csvCellText(name);
      final label = printedTextKey(csv) == key ? csv : name;
      for (final (sheet, ref) in address.refs) {
        yield (text: label, sheet: sheet, ref: ref);
      }
    }
  }

  Map<_Address, String> _owners(String text, {bool includeShort = true}) {
    final owners = <_Address, String>{};
    for (final owner in _globalOwners(text)) {
      owners[owner] = owner.text;
    }
    if (includeShort) {
      final short = _shortOwners[_portKey(text)];
      if (short != null) owners[short] = _short[short]!.$2;
    }
    for (final tier
        in _tiers[printedTextKey(text)]?.values ?? const <_Address>[]) {
      owners[tier] = terminalNumber(tier.id);
    }
    return owners;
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

  Set<WireEndpoint> _matching(
    String text,
    String? sheetId,
    String? stripId,
    bool forNet,
  ) {
    final project = _resolver.project;
    final target = _portKey(text);
    final owners = _owners(text, includeShort: sheetId == null);
    bool onStrip(Sheet sheet, WireEndpoint ref) =>
        stripId == null ||
        ref is TerminalRef &&
            _resolver
                    .components[sheet.deviceById(ref.deviceId)?.componentId]
                    ?.terminal
                    ?.stripId ==
                stripId;
    Set<WireEndpoint> resolve(Iterable<_Address> owners) {
      final matches = <WireEndpoint>{};
      var candidates = 0;
      for (final owner in owners) {
        final before = matches.length;
        for (final (sheet, ref) in owner.refs) {
          if ((sheetId == null || sheet.id == sheetId) &&
              (!forNet || project.analyses(sheet)) &&
              onStrip(sheet, ref)) {
            matches.add(ref);
          }
        }
        if (matches.length > before || sheetId == null && stripId == null) {
          candidates++;
        }
      }
      if (candidates > 1) throw AmbiguousPort(text, matches);
      return matches;
    }

    // An unplaced or excluded owner still reserves its full printed address.
    if (owners.isNotEmpty) return resolve(owners.keys);
    final markerLabel = _labelKey(text);
    final matches = <WireEndpoint>{};
    for (final sheet
        in sheetId == null
            ? project.pages
            : [_resolver.requireSheet(sheetId)]) {
      if (forNet && !project.analyses(sheet)) continue;
      for (final device in sheet.devices) {
        if (device.mode != OccurrenceMode.wiring) continue;
        final c = _resolver.components[device.componentId]!;
        if (stripId != null && c.terminal?.stripId != stripId) continue;
        final names = {
          _resolver.fullDesignation(c, functionId: device.functionId),
          _resolver.relativeDesignation(
            c,
            sheet.structure,
            functionId: device.functionId,
          ),
        };
        for (final p in _resolver.ports(device)) {
          if (names.any(
            (name) =>
                _portKey('$name:${p.label}') == target ||
                _portKey('$name:${p.ref.portId}') == target,
          )) {
            matches.add(p.ref);
          }
        }
      }
      if (stripId != null) continue;
      for (final marker in sheet.continuations) {
        final address = _links[marker.linkId];
        if (address != null &&
            (_labelKey(_resolver.links[marker.linkId]!.label) == markerLabel ||
                _labelKey(address.text) == markerLabel)) {
          matches.add(ContinuationRef(markerId: marker.id));
        }
      }
    }
    final short = _shortOwners[target];
    if (matches.isEmpty && short != null) return resolve([short]);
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
    final project = _resolver.project;
    final language = project.documentLanguage;
    final unknown = Msg.reportUnassignedSide.render(language);
    final pin = Msg.reportPin.render(language);
    final other = <_Address>[];
    for (final c in project.components) {
      final model = c.electrical;
      if (model == null) continue;
      for (final f in model.functions) {
        if (f.terminalIds.length != 1) continue;
        final t = model.terminalById(f.terminalIds.single);
        if (t != null) _declare(c, t, f.symbolKind);
      }
      yield null;
    }
    final scoped = {
      for (final link in project.continuationLinks)
        if (link.scope.isNotEmpty && link.label.trim().isNotEmpty)
          printedTextKey(link.label),
    };
    for (final link in project.continuationLinks) {
      if (link.label.trim().isEmpty) continue;
      final scope =
          link.scope.isEmpty && scoped.contains(printedTextKey(link.label))
              ? Msg.projectCaption.render(language)
              : link.scope;
      final a = _Address('link:${link.id}', scopedName(link.label, scope));
      other.add(a);
      _links[link.id] = a;
      yield null;
    }
    final occurrences = <ContactOccurrence>[];
    final sheets = project.pages.toList();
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
        for (final port in _resolver.ports(device)) {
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
        }
        yield null;
      }
      for (final marker in sheet.continuations) {
        final a = _links[marker.linkId];
        if (a == null) continue;
        final ref = ContinuationRef(markerId: marker.id);
        a.refs.add((sheet, ref));
        _endpoints[ref] = a;
      }
      if (sheet.corners.isNotEmpty) {
        for (final wire in _resolver.wires(sheet)) {
          for (final ref in [wire.from, wire.to]) {
            if (ref is CornerRef)
              _leads[ref.cornerId] = leads(ref.cornerId) + 1;
          }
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
            a.refs.add((sheet, ref));
            _endpoints[ref] = a;
            other.add(a);
          }
          yield null;
        }
      }
      yield null;
    }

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

    for (final strip in project.terminalStrips) {
      _strips[strip.id] = _Address(strip.id, strip.reference.full);
      yield null;
    }
    yield* _allocate(_strips.values, _issued);
    final groups = <String, List<_Address>>{};
    for (final c in project.components) {
      final stripId = c.terminal?.stripId;
      if (stripId == null || !_strips.containsKey(stripId)) continue;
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
    final ports = <_Address>[];
    for (final c in project.components) {
      final model = c.electrical;
      if (model == null) continue;
      for (final t in model.terminals) {
        final id = t.id;
        final tier = _terminals[id];
        final base =
            _devices[id] =
                tier?.text ?? printedText(_resolver.sourceDesignation(c));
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
    for (final occurrence in occurrences) {
      final port = occurrence.port;
      final address = _ports[port.ref]!._assigned;
      _endpoints[port.ref] = address;
      if (port.connectable) {
        final site = (occurrence.sheet, port.ref);
        address.refs.add(site);
        _registerShort(occurrence, address);
        final terminal = _terminals[port.node.terminalId]!;
        if (!identical(terminal, address)) terminal.refs.add(site);
        final c = _resolver.components[occurrence.device.componentId]!;
        _strips[c.terminal?.stripId]?.refs.add(site);
      }
      yield null;
    }
  }

  static Iterable<void> _allocate(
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

    final ordered = requests.toList();
    yield* sortInSteps(ordered, (a, b) {
      if ((a.qualifier == null) != (b.qualifier == null)) {
        return a.qualifier == null ? -1 : 1;
      }
      return a.id.compareTo(b.id);
    });
    final collisions = <_Address>[];
    // Reserve all literal names before allocating suffixes that may themselves be pin names.
    for (final item in ordered) {
      if (item.natural.isEmpty || !issue(item, item.natural))
        collisions.add(item);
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

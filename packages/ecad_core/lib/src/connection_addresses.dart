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
  String stripLabel(TerminalStrip strip) => printedText(strip.reference.full);

  String terminalNumber(String id, TerminalStrip strip) {
    final text = terminal(id);
    final prefix = '${stripLabel(strip)}:';
    return text.startsWith(prefix) ? text.substring(prefix.length) : text;
  }

  String? relativePort(TerminalRef ref, StructureContext context) {
    final owner = _endpoints[ref];
    if (owner == null) return null;
    final short = _short[owner];
    if (short != null &&
        short.$1 == context &&
        _owners(short.$2).singleOrNull == owner) {
      return short.$2;
    }
    return owner.text;
  }

  void _registerShort(ContactOccurrence site, _Address address) {
    final context = site.sheet.structure;
    if (context.isEmpty) return;
    final c = _resolver.components[site.device.componentId]!;
    if (_resolver.contextFor(c) != context) return;
    final base = device(site.port.node.terminalId!);
    if (!address.text.startsWith(base)) return;
    final local = _resolver.relativeDesignation(
      c,
      context,
      functionId: site.device.functionId,
    );
    final text = printedText(local + address.text.substring(base.length));
    final key = _portKey(text);
    // Even an unplaced port reserves its full address.
    if (_issued.containsKey(printedTextKey(text)) ||
        _portOwners.containsKey(key)) {
      return;
    }
    _short[address] = (context, text);
    _shortOwners.update(
      key,
      (known) => known == address ? address : null,
      ifAbsent: () => address,
    );
  }

  int leads(String id) => _leads[id] ?? 0;

  Iterable<({String text, Sheet sheet, WireEndpoint ref})> occurrences(
    String text,
  ) sync* {
    for (final address in _owners(text)) {
      final short = _short[address]?.$2;
      final name =
          short != null && printedTextKey(short) == printedTextKey(text)
              ? short
              : address.text;
      for (final (sheet, ref) in address.refs) {
        yield (text: name, sheet: sheet, ref: ref);
      }
    }
  }

  static final _dashes = RegExp(r'^-+');
  static String _labelKey(String label) =>
      printedTextKey(label).replaceFirst(_dashes, '');
  static String _portKey(String address) =>
      designationKey(printedText(address)).replaceFirst(_dashes, '');

  List<_Address> _owners(String text) {
    final printed = _issued[printedTextKey(text)];
    if (printed != null) return [printed];
    final port = _portKey(text);
    final aliases = _portOwners[port];
    if (aliases == null) {
      final owner = _shortOwners[port];
      return owner == null ? const [] : [owner];
    }
    if (aliases.length == 1) return aliases;
    final key = designationKey(printedText(text));
    final exact = aliases.where((a) => designationKey(a.text) == key).toList();
    return exact.isEmpty ? aliases : exact;
  }

  Set<WireEndpoint> _matching(String text, String? sheetId, bool forNet) {
    final project = _resolver.project;
    final owners = _owners(text);
    // An unplaced or excluded owner still reserves its full printed address.
    if (owners.isNotEmpty) {
      return {
        for (final owner in owners)
          for (final (sheet, ref) in owner.refs)
            if ((sheetId == null || sheet.id == sheetId) &&
                (!forNet || project.analyses(sheet)))
              ref,
      };
    }
    final target = _portKey(text);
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
      for (final marker in sheet.continuations) {
        final address = _links[marker.linkId];
        if (address != null &&
            (_labelKey(_resolver.links[marker.linkId]!.label) == markerLabel ||
                _labelKey(address.text) == markerLabel)) {
          matches.add(ContinuationRef(markerId: marker.id));
        }
      }
    }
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

    final ports = <_Address>[];
    for (final c in project.components) {
      final model = c.electrical;
      if (model == null) continue;
      final functions = {
        if (c.terminal != null)
          for (final f in model.functions)
            for (final id in f.terminalIds) id: f.id,
      };
      for (final t in model.terminals) {
        final id = t.id;
        final base =
            _devices[id] = printedText(
              _resolver.fullDesignation(c, functionId: functions[id]),
            );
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
          side._assigned = _Address(
            key == null ? 'block:$id' : 'contact:${id.length}:$id:$key',
            key == null ? '$raw [$unknown]' : raw,
          );
          ports.add(side._assigned);
        }
        if (sides[''] case final point?) {
          _terminals[id] = point._assigned;
        } else {
          final text = c.terminal == null ? '$base:${t.designation}' : base;
          final a = _Address(
            'terminal:$id',
            text,
            qualifier:
                c.terminal == null ? pin : Msg.reportTerminal.render(language),
          );
          _terminals[id] = a;
          ports.add(a);
        }
        yield null;
      }
    }

    yield* _allocate(other.followedBy(ports));
    for (final address in ports) {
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
      }
      yield null;
    }
  }

  Iterable<void> _allocate(Iterable<_Address> requests) sync* {
    final collisions = <_Address>[];
    int compare(_Address a, _Address b) {
      if ((a.qualifier == null) != (b.qualifier == null))
        return a.qualifier == null ? -1 : 1;
      return a.id.compareTo(b.id);
    }

    // Reserve all literal names before allocating suffixes that may themselves be pin names.
    for (final item in requests) {
      if (item.natural.isEmpty) {
        collisions.add(item);
        yield null;
        continue;
      }
      final key = printedTextKey(item.natural);
      final previous = _issued[key];
      if (previous == null || compare(item, previous) < 0) {
        _issued[key] = item;
        if (previous != null) collisions.add(previous);
      } else {
        collisions.add(item);
      }
      yield null;
    }
    for (final item in _issued.values) {
      item.text = item.natural;
      yield null;
    }
    yield* sortInSteps(collisions, compare);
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
      while (_issued.containsKey(printedTextKey(text))) {
        final n = next[key] ?? 2;
        next[key] = n + 1;
        text = '$base [$n]';
        yield null;
      }
      item.text = text;
      _issued[printedTextKey(text)] = item;
      yield null;
    }
  }
}

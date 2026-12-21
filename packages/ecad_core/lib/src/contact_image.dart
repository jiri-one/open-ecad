// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'resolver.dart';

typedef ContactRow =
    ({
      String functionId,
      DeviceKind symbol,
      String left,
      String right,
      DeviceOccurrence? target,
    });

typedef ContactColumn = ({DeviceKind symbol, List<ContactRow> rows});

bool _contact(DeviceKind symbol) => switch (symbol.function) {
  SymbolFunction.mainContact ||
  SymbolFunction.normallyOpen ||
  SymbolFunction.normallyClosed ||
  SymbolFunction.changeover => true,
  _ => false,
};

ContactRow _row(
  String id,
  DeviceKind symbol,
  List<String?> pins,
  DeviceOccurrence? target,
) {
  final split =
      symbol.function == SymbolFunction.mainContact ? pins.length ~/ 2 : 1;
  return (
    functionId: id,
    symbol: symbol,
    left: pins.take(split).nonNulls.join(' '),
    right: pins.skip(split).nonNulls.join(' '),
    target: target,
  );
}

typedef ReferenceDisplay =
    ({
      List<DeviceOccurrence> text,
      List<ContactRow> contacts,
      ContactImageSettings? image,
    });

extension ContactImages on ProjectResolver {
  bool referencesVisible(Device d) {
    final component = components[d.componentId];
    return d.showReferences ??
        component?.electrical?.functionById(d.functionId)?.showReferences ??
        component?.showReferences ??
        project.referenceSettings.showReferences;
  }

  ContactImageSettings? imageSettings(Device d) {
    if (!isMainFunction(d) || d.symbol is TerminalSymbolSpec) return null;
    if (d.labels.contactImage case final settings?) return settings;
    return automaticImageFor(d) ? const ContactImageSettings() : null;
  }

  bool automaticImageFor(Device d) {
    final component = components[d.componentId];
    if (!(component?.automaticContactImages ??
            project.referenceSettings.automaticContactImages) ||
        d.symbol is TerminalSymbolSpec ||
        !isMainFunction(d))
      return false;
    final kind =
        d.kind?.function ??
        component?.electrical?.functionById(d.functionId)?.functionKind;
    return kind == SymbolFunction.coil || kind == SymbolFunction.overload;
  }

  List<DeviceOccurrence> _drawingTargets(Device source) {
    final settings = project.referenceSettings;
    final all = otherOccurrences(source);
    if (all.isEmpty) return all;
    final symbol =
        source.kind ??
        components[source.componentId]?.electrical
            ?.functionById(source.functionId)
            ?.symbolKind;
    final contact = symbol != null && _contact(symbol);
    final targets = all.where(
      (o) =>
          (settings.includeDrafts || project.analyses(o.sheet)) &&
          (!contact ||
              o.device.functionId == source.functionId ||
              isMainFunction(o.device)),
    );
    if (!settings.firstOnly) return targets.toList();
    final selected = <(String, SheetType, OccurrenceMode), DeviceOccurrence>{};
    for (final o in targets) {
      final d = o.device;
      final key = (d.functionId, o.sheet.type, d.mode);
      final first = selected[key];
      if (first == null ||
          d.preferred ||
          !first.device.preferred && _wiringRank(o) < _wiringRank(first)) {
        selected[key] = o;
      }
    }
    return [
      for (final o in targets)
        if (selected[(o.device.functionId, o.sheet.type, o.device.mode)] == o)
          o,
    ];
  }

  ReferenceDisplay referenceDisplay(Device source) {
    final image = imageSettings(source);
    final visible = referencesVisible(source);
    final targets =
        visible || image != null
            ? _drawingTargets(source)
            : const <DeviceOccurrence>[];
    final rows =
        image == null ? const <ContactRow>[] : _contactRows(source, targets);
    final contacts =
        image?.form == ContactImageForm.cross
            ? rows.where((r) => r.target != null).toList()
            : rows;
    final represented = {for (final row in contacts) row.target?.device.id};
    return (
      text:
          visible
              ? [
                for (final o in targets)
                  if (!represented.contains(o.device.id)) o,
              ]
              : const [],
      contacts: contacts,
      image: contacts.isEmpty ? null : image,
    );
  }

  String crossReferences(Device device) {
    final sheet = sheetOf(device);
    return referenceDisplay(
      device,
    ).text.map((o) => referenceText(o, from: sheet)).join(', ');
  }

  List<ContactRow> contactRows(Device source) =>
      !isMainFunction(source)
          ? const []
          : _contactRows(source, _drawingTargets(source));

  List<ContactRow> _contactRows(Device source, List<DeviceOccurrence> targets) {
    if (source.symbol is TerminalSymbolSpec || !isMainFunction(source)) {
      return const [];
    }
    final model = components[source.componentId]?.electrical;
    if (model == null) return const [];
    List<String?> designations(
      ComponentFunction function, [
      Set<String>? mapped,
    ]) => [
      for (final id in function.terminalIds)
        if (mapped == null || mapped.contains(id))
          model.terminalById(id)?.designation
        else
          null,
    ];

    // A hidden draft still uses its contact.
    final used = {
      for (final o in occurrencesOf(source.componentId)) o.device.functionId,
    };
    final groups = <String, List<DeviceOccurrence>>{};
    for (final o in targets) {
      if (o.device.functionId == source.functionId) continue;
      (groups[o.device.functionId] ??= []).add(o);
    }
    final chosen = {
      for (final group in groups.values) _preferred(group).device.id,
    };
    final rows = <ContactRow>[];
    for (final target in targets) {
      final device = target.device;
      if (!chosen.contains(device.id)) continue;
      if (device.symbol case PortBlockSpec(:final ports)) {
        final function = model.functionById(device.functionId);
        final symbol = function?.symbolKind;
        if (function != null && symbol != null && _contact(symbol)) {
          // Block ports can be reordered or omitted without changing pole sides.
          final mapped = {for (final port in ports) port.terminalId};
          rows.add(
            _row(function.id, symbol, designations(function, mapped), target),
          );
        }
        continue;
      }
      final kind = device.kind;
      if (kind == null || !_contact(kind)) continue;
      rows.add(
        _row(device.functionId, kind, [
          for (final p in ports(device)) p.label,
        ], target),
      );
    }
    for (final f in model.functions) {
      final kind = f.symbolKind;
      if (used.contains(f.id) || kind == null || !_contact(kind)) continue;
      rows.add(_row(f.id, kind, designations(f), null));
    }
    return List.unmodifiable(rows);
  }

  bool sameReferenceDisplay(Device source, ProjectResolver other, Sheet sheet) {
    final before = referenceDisplay(source),
        after = other.referenceDisplay(source);
    bool sameTarget(DeviceOccurrence x, DeviceOccurrence y) =>
        x.sheet.id == y.sheet.id &&
        x.device.id == y.device.id &&
        referenceText(x, from: sheet) == other.referenceText(y, from: sheet);
    if (before.text.length != after.text.length) return false;
    for (final (i, o) in before.text.indexed) {
      if (!sameTarget(o, after.text[i])) return false;
    }
    final settings = before.image;
    if (settings?.form != after.image?.form) return false;
    if (settings == null) return true;
    final a = before.contacts, b = after.contacts;
    bool sameLink(ContactRow left, ContactRow right) {
      final x = left.target, y = right.target;
      if (x == null || y == null) {
        return x == y &&
            project.documentLanguage == other.project.documentLanguage;
      }
      return sameTarget(x, y);
    }

    if (settings.form == ContactImageForm.mirror) {
      if (a.length != b.length) return false;
      for (final (i, row) in a.indexed) {
        if (row.left != b[i].left ||
            row.right != b[i].right ||
            row.symbol != b[i].symbol ||
            !sameLink(row, b[i]))
          return false;
      }
      return true;
    }
    final left = contactColumns(a), right = contactColumns(b);
    if (left.length != right.length) return false;
    for (final (i, column) in left.indexed) {
      final next = right[i];
      if (column.symbol != next.symbol ||
          column.rows.length != next.rows.length)
        return false;
      for (final (j, row) in column.rows.indexed) {
        if (!sameLink(row, next.rows[j])) return false;
      }
    }
    return true;
  }
}

List<ContactColumn> contactColumns(List<ContactRow> rows) {
  final main = <ContactRow>[], mainNc = <ContactRow>[];
  final open = <ContactRow>[], closed = <ContactRow>[];
  for (final row in rows) {
    if (row.target == null) continue;
    switch (row.symbol.function) {
      case SymbolFunction.mainContact:
        (row.symbol == DeviceKind.main3Nc ? mainNc : main).add(row);
      case SymbolFunction.normallyOpen:
        open.add(row);
      case SymbolFunction.normallyClosed:
        closed.add(row);
      case SymbolFunction.changeover:
        open.add(row);
        closed.add(row);
      default:
        break;
    }
  }
  if (main.isEmpty && mainNc.isEmpty && open.isEmpty && closed.isEmpty)
    return const [];
  return [
    if (main.isNotEmpty) (symbol: DeviceKind.contactor, rows: main),
    if (mainNc.isNotEmpty) (symbol: DeviceKind.main3Nc, rows: mainNc),
    (symbol: DeviceKind.contactNo, rows: open),
    (symbol: DeviceKind.contactNc, rows: closed),
  ];
}

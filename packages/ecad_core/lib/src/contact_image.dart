// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'model.dart';
import 'resolver.dart';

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

extension ContactImages on ProjectResolver {
  List<ContactRow> contactRows(Device source) {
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

    final used = {source.functionId};
    final rows = <ContactRow>[];
    for (final target in otherOccurrences(source)) {
      final device = target.device;
      used.add(device.functionId);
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

  bool sameContactImage(Device source, ProjectResolver other) {
    final settings = source.labels.contactImage;
    if (settings == null) return true;
    final a = contactRows(source), b = other.contactRows(source);
    bool sameLink(ContactRow left, ContactRow right) {
      final x = left.target, y = right.target;
      if (x == null || y == null) {
        return x == y &&
            project.documentLanguage == other.project.documentLanguage;
      }
      return x.sheet.id == y.sheet.id &&
          x.device.id == y.device.id &&
          referenceText(x) == other.referenceText(y);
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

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
  List<String> pins,
  DeviceOccurrence? target,
) {
  final split =
      symbol.function == SymbolFunction.mainContact ? pins.length ~/ 2 : 1;
  return (
    functionId: id,
    symbol: symbol,
    left: pins.take(split).join(' '),
    right: pins.skip(split).join(' '),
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
    List<String> designations(ComponentFunction function) => [
      for (final id in function.terminalIds)
        if (model.terminalById(id) case final terminal?) terminal.designation,
    ];

    final used = {source.functionId};
    final rows = <ContactRow>[];
    for (final target in otherOccurrences(source)) {
      final device = target.device;
      used.add(device.functionId);
      if (device.symbol is PortBlockSpec) {
        // Block ports can be reordered for layout.
        final function = model.functionById(device.functionId);
        final symbol = function?.symbolKind;
        if (function != null && symbol != null && _contact(symbol)) {
          rows.add(_row(function.id, symbol, designations(function), target));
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
}

List<ContactColumn> contactColumns(List<ContactRow> rows) {
  final main = <ContactRow>[], open = <ContactRow>[], closed = <ContactRow>[];
  for (final row in rows) {
    if (row.target == null) continue;
    switch (row.symbol.function) {
      case SymbolFunction.mainContact:
        main.add(row);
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
  if (main.isEmpty && open.isEmpty && closed.isEmpty) return const [];
  return [
    if (main.isNotEmpty) (symbol: DeviceKind.contactor, rows: main),
    (symbol: DeviceKind.contactNo, rows: open),
    (symbol: DeviceKind.contactNc, rows: closed),
  ];
}

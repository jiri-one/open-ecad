// SPDX-License-Identifier: GPL-3.0-or-later
import 'article_assignment.dart';
import 'catalog.dart';
import 'model.dart';
import 'resolver.dart';

enum FunctionPlacement { missing, referenceOnly, draftOnly, wired, template }

final class FunctionEntry {
  const FunctionEntry(this.component, this.function, this.placement)
    : template = null;
  const FunctionEntry.template(this.component, this.template)
    : function = null,
      placement = FunctionPlacement.template;

  final Component component;
  final ComponentFunction? function;
  final ArticleFunctionTemplate? template;
  final FunctionPlacement placement;
  bool get reserve =>
      component.usage == ComponentUsage.spare ||
      component.terminal?.installedReserve == true;
}

extension FunctionInventory on ProjectResolver {
  Iterable<FunctionEntry> unplacedFunctions({bool includeReserves = false}) =>
      unplacedFunctionSteps(includeReserves: includeReserves).nonNulls;

  Iterable<FunctionEntry?> unplacedFunctionSteps({
    bool includeReserves = false,
  }) sync* {
    final states = <String, FunctionPlacement>{};
    for (final sheet in project.pages) {
      final analysed = project.analyses(sheet);
      yield null;
      for (final d in sheet.devices) {
        yield null;
        if (!analysed) {
          states.putIfAbsent(d.functionId, () => FunctionPlacement.draftOnly);
        } else if (d.mode == OccurrenceMode.wiring) {
          states[d.functionId] = FunctionPlacement.wired;
        } else if (states[d.functionId] != FunctionPlacement.wired) {
          states[d.functionId] = FunctionPlacement.referenceOnly;
        }
      }
    }
    for (final c in project.components) {
      yield null;
      if (c.kind != ComponentKind.physical) continue;
      if (!includeReserves &&
          (c.usage == ComponentUsage.spare ||
              c.terminal?.installedReserve == true))
        continue;
      for (final f in c.electrical?.functions ?? const <ComponentFunction>[]) {
        final state = states[f.id] ?? FunctionPlacement.missing;
        yield state == FunctionPlacement.wired
            ? null
            : FunctionEntry(c, f, state);
      }
      if (includeReserves && c.articleId != null) {
        for (final t in ArticleFit(articles[c.articleId], c).unused) {
          yield FunctionEntry.template(c, t);
        }
      }
    }
  }
}

bool isBlockCutout(Device d, ComponentFunction function) =>
    d.symbol is PortBlockSpec &&
    boundTerminals(d).toSet().length < function.terminalIds.length;

bool needsExplicitBinding(ComponentFunction function, DeviceKind kind) =>
    function.symbolKind != kind && function.terminalIds.length > 1;

BuiltinSymbolSpec occurrenceSymbol(
  ComponentFunction function,
  DeviceKind kind,
  Map<String, String>? bindings,
) {
  final definition = definitionFor(kind);
  final ports = definition.ports;
  final ids = function.terminalIds;
  if ((definition.isFeedthrough ? 1 : ports.length) != ids.length) {
    throw const EcadException(
      Msg.explicitPortMapping,
      code: 'invalid_port_binding',
    );
  }
  if (bindings != null || needsExplicitBinding(function, kind)) {
    if (bindings == null ||
        bindings.length != ports.length ||
        !ports.every((p) => bindings.containsKey(p.id)) ||
        bindings.values.toSet().length != ids.length ||
        !ids.toSet().containsAll(bindings.values)) {
      throw const EcadException(
        Msg.explicitPortMapping,
        code: 'invalid_port_binding',
      );
    }
    return BuiltinSymbolSpec(kind: kind, bindings: bindings);
  }
  return BuiltinSymbolSpec(
    kind: kind,
    bindings: {
      for (final (i, p) in ports.indexed)
        p.id: ids[definition.isFeedthrough ? 0 : i],
    },
  );
}

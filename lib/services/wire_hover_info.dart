// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';

import 'canvas_hover_info.dart';

class WireHoverEndpointInfo {
  const WireHoverEndpointInfo({required this.label, this.detail});

  final String label;
  final String? detail;
}

typedef WireHoverEndpointResolver =
    WireHoverEndpointInfo? Function({
      required ProjectResolver resolver,
      required Sheet sheet,
      required Wire wire,
      required WireEndpoint endpoint,
    });

typedef WireHoverWireResolver =
    Wire? Function({
      required ProjectResolver resolver,
      required Sheet sheet,
      required String wireId,
    });

class WireHoverInfo implements CanvasHoverInfo {
  const WireHoverInfo({
    required this.project,
    required this.sheetId,
    required this.wireId,
    required this.from,
    required this.to,
  });

  @override
  final EcadProject project;
  @override
  final String sheetId;
  final String wireId;
  final WireHoverEndpointInfo from;
  final WireHoverEndpointInfo to;

  @override
  Object get targetIdentity => ('wire', wireId);

  @override
  String get label => '${from.label} → ${to.label}';

  @override
  String get detail => [
    if (_text(from.detail) case final text?) l10n.labelFrom(text),
    if (_text(to.detail) case final text?) l10n.to(text),
  ].join('\n');

  @override
  String get tooltip => [label, if (detail.isNotEmpty) detail].join('\n');

  @override
  String get semanticsLabel => [
    l10n.connectionFromTo(from.label, to.label),
    if (detail.isNotEmpty) detail,
  ].join('\n');
}

WireHoverInfo? resolveWireHoverInfo({
  required ProjectResolver resolver,
  required String sheetId,
  required String wireId,
  WireHoverEndpointResolver? endpointResolver,
  WireHoverWireResolver? wireResolver,
}) {
  final sheet = resolver.sheets[sheetId];
  if (sheet == null) return null;
  final wire =
      findById(sheet.wires, wireId, (wire) => wire.id) ??
      wireResolver?.call(resolver: resolver, sheet: sheet, wireId: wireId);
  if (wire == null || wire.id != wireId) return null;

  WireHoverEndpointInfo describe(WireEndpoint endpoint) =>
      endpointResolver?.call(
        resolver: resolver,
        sheet: sheet,
        wire: wire,
        endpoint: endpoint,
      ) ??
      describeWireHoverEndpoint(
        resolver: resolver,
        sheet: sheet,
        endpoint: endpoint,
      );

  return WireHoverInfo(
    project: resolver.project,
    sheetId: sheet.id,
    wireId: wire.id,
    from: describe(wire.from),
    to: describe(wire.to),
  );
}

String wireSelectionLabel(ProjectResolver resolver, Sheet sheet, Wire wire) {
  String label(WireEndpoint endpoint) =>
      describeWireHoverEndpoint(
        resolver: resolver,
        sheet: sheet,
        endpoint: endpoint,
      ).label;
  return '${l10n.wire} · ${label(wire.from)} → ${label(wire.to)}';
}

WireHoverEndpointInfo describeWireHoverEndpoint({
  required ProjectResolver resolver,
  required Sheet sheet,
  required WireEndpoint endpoint,
}) {
  if (endpoint is TerminalRef) {
    final device = sheet.deviceById(endpoint.deviceId);
    if (device == null) {
      return WireHoverEndpointInfo(label: l10n.missingDevice);
    }
    final component = resolver.components[device.componentId];
    if (component == null) {
      return WireHoverEndpointInfo(label: l10n.missingComponent);
    }
    final designation = _text(
      resolver.fullDesignation(component, functionId: device.functionId),
    );
    final port = resolver.port(device, endpoint.portId);
    final fallback =
        port == null
            ? l10n.terminalNotFound
            : _text(port.rawLabel) ?? l10n.unnamedTerminal;
    final function = _text(
      component.electrical?.functionById(device.functionId)?.name,
    );
    final signal = _text(port?.signal);
    final description = _text(component.description);
    return WireHoverEndpointInfo(
      label:
          designation == null || port == null || _text(port.rawLabel) == null
              ? '${designation ?? l10n.deviceWithoutDesignation}:$fallback'
              : port.address,
      detail: _detail([
        if (designation == null && description != null)
          l10n.description(description),
        if (function != null) l10n.function(function),
        if (signal != null) l10n.signal(signal),
        if (device.mode == OccurrenceMode.reference)
          l10n.referenceViewWithoutElectricalConnections,
      ]),
    );
  }

  if (endpoint is ContinuationRef) {
    final marker = sheet.continuationById(endpoint.markerId);
    if (marker == null) {
      return WireHoverEndpointInfo(label: l10n.missingContinuation);
    }
    final link = resolver.project.continuationLinkById(marker.linkId);
    final name = _text(resolver.addresses.continuation(marker.linkId));
    final targets =
        <String, Sheet>{
          for (final target in ContinuationIndex(
            resolver.project,
          ).targets(sheetId: sheet.id, markerId: marker.id))
            target.sheet.id: target.sheet,
        }.values.toList();
    return WireHoverEndpointInfo(
      label: name == null ? l10n.unnamedContinuation : l10n.continuation(name),
      detail: _detail([
        if (link == null) l10n.missingContinuationDefinition,
        if (targets.isEmpty)
          l10n.targetSheetUnspecified
        else
          '${targets.length == 1 ? l10n.targetSheet : l10n.targetSheets}: '
              '${targets.map(_sheetLabel).join(', ')}',
      ]),
    );
  }

  return WireHoverEndpointInfo(
    label: l10n.junction,
    detail: l10n.nextEndpointUnspecified,
  );
}

String _sheetLabel(Sheet sheet) {
  final number = _text(fullPageDesignation(sheet));
  final name = _text(sheet.name);
  return [number ?? l10n.unnumbered, name ?? l10n.untitled].join(' — ');
}

String? _detail(List<String> parts) => parts.isEmpty ? null : parts.join(' · ');

String? _text(String? value) {
  final text = value?.replaceAll(RegExp(r'\s+'), ' ').trim();
  return text == null || text.isEmpty ? null : text;
}

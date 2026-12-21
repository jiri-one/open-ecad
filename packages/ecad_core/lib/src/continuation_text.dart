// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'continuations.dart';
import 'model.dart';
import 'resolver.dart';
import 'printed_text.dart';

class ContinuationText {
  static final _cache = Expando<ContinuationText>();
  factory ContinuationText(ProjectResolver resolver) =>
      _cache[resolver.project] ??= ContinuationText._(resolver);
  ContinuationText._(this.resolver);

  final ProjectResolver resolver;
  final _landings = <Sheet, Map<String, TerminalRef>>{};

  final _addresses = Expando<FrameAddress>();
  FrameAddress? _address(ContinuationTarget target) =>
      _addresses[target] ??= frameAddress(
        resolver.project,
        target.sheet,
        target.marker.position,
        clamp: false,
      );

  String column(ContinuationTarget target) =>
      _address(target)?.column.toString() ?? '';

  bool sameReferences(Sheet sheet, ContinuationText other) {
    for (final marker in sheet.continuations) {
      if (resolver.addresses.continuation(marker.linkId) !=
          other.resolver.addresses.continuation(marker.linkId))
        return false;
      final before = resolver.continuations.drawingTargets(marker);
      final after = other.resolver.continuations.drawingTargets(marker);
      if (before.length != after.length) return false;
      for (final (i, target) in before.indexed) {
        if (reference(sheet, marker, target) !=
            other.reference(sheet, marker, after[i]))
          return false;
      }
    }
    return true;
  }

  String reference(
    Sheet source,
    ContinuationMarker marker,
    ContinuationTarget target,
  ) => referenceSteps(source, marker, target).last!;

  Iterable<String?> referenceSteps(
    Sheet source,
    ContinuationMarker marker,
    ContinuationTarget target,
  ) sync* {
    final format =
        marker.referenceFormat.isEmpty
            ? resolver.project.continuationFormat
            : marker.referenceFormat;
    final sheet = target.sheet;
    final zone = _address(target);
    yield null;
    final ref =
        fullPageDesignation(sheet) + (zone == null ? '' : ' · ${zone.label}');
    late final landing =
        _landings.putIfAbsent(sheet, () => _trace(sheet))[target.marker.id];
    late final device =
        landing == null ? null : sheet.deviceById(landing.deviceId);
    late final component = resolver.components[device?.componentId];
    late final relativeDevice =
        component == null
            ? ''
            : resolver.relativeDesignation(
              component,
              source.structure,
              functionId: device?.functionId,
            );
    late final address =
        landing == null ? '' : resolver.addresses.endpoint(landing) ?? '';
    late final relativeAddress =
        landing == null
            ? ''
            : resolver.addresses.relativePort(landing, source.structure) ?? '';
    final text = printedText(
      format.replaceAllMapped(_field, (match) {
        final value = switch (match[2]) {
          'device}:{pin' => address,
          'address' => address,
          'device.short}:{pin' => relativeAddress,
          'address.short' => relativeAddress,
          'ref' => ref,
          'page' => sheet.number,
          'column' => column(target),
          'label' => resolver.addresses.continuation(marker.linkId) ?? '',
          'device' =>
            component == null
                ? ''
                : resolver.fullDesignation(
                  component,
                  functionId: device?.functionId,
                ),
          'device.short' => relativeDevice,
          'pin' =>
            device == null
                ? ''
                : resolver.port(device, landing!.portId)?.label ?? '',
          _ => null,
        };
        if (value == null) return match[0]!;
        return value.isEmpty ? '' : '${match[1]}$value';
      }),
    );
    yield text.isEmpty ? ref : text;
  }

  static final _field = RegExp(
    r'([.:/]?)\{(device(?:\.short)?\}:\{pin|[a-z.]+)\}',
  );

  // Trace only local conductors. A logical net may have a different landing on each sheet.
  Map<String, TerminalRef> _trace(Sheet sheet) {
    final neighbours = <String, List<WireEndpoint>>{};
    final queue = <(WireEndpoint, TerminalRef)>[];
    for (final w in resolver.wires(sheet)) {
      for (final (a, b) in [(w.from, w.to), (w.to, w.from)]) {
        if (a is TerminalRef) {
          queue.add((b, a));
        } else {
          (neighbours[a.ownerId] ??= []).add(b);
        }
      }
    }
    final result = <String, TerminalRef>{};
    for (var i = 0; i < queue.length; i++) {
      final (end, pin) = queue[i];
      if (end is TerminalRef || result.containsKey(end.ownerId)) continue;
      result[end.ownerId] = pin;
      if (end is CornerRef) {
        for (final next in neighbours[end.ownerId]!) {
          queue.add((next, pin));
        }
      }
    }
    return result;
  }
}

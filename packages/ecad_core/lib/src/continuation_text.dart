// SPDX-License-Identifier: GPL-3.0-or-later
import 'continuations.dart';
import 'model.dart';
import 'resolver.dart';

class ContinuationText {
  static final _cache = Expando<ContinuationText>();
  factory ContinuationText(ProjectResolver resolver) =>
      _cache[resolver.project] ??= ContinuationText._(resolver);
  ContinuationText._(this.resolver);

  final ProjectResolver resolver;
  final _frames = <Sheet, FrameGeometry>{};
  final _landings = <Sheet, Map<String, TerminalRef>>{};

  final _columns = Expando<String>();
  String column(ContinuationTarget target) =>
      _columns[target] ??= _column(target);

  String _column(ContinuationTarget target) {
    final sheet = target.sheet;
    final geometry = _frames.putIfAbsent(
      sheet,
      () => layoutFrameGeometry(
        sheet.paperSizeMm,
        resolveSheetFrame(resolver.project, sheet),
      ),
    );
    final p = SheetTransform(sheet).toPaperMm(target.marker.position);
    final border = geometry.borderRectMm;
    if (border == null ||
        p.x < border.x ||
        p.x > border.right ||
        p.y < border.y ||
        p.y > border.bottom)
      return '';
    for (final slot in geometry.zoneLabelSlots) {
      if (slot.id.startsWith('zone.top.') &&
          p.x >= slot.rectMm.x &&
          (p.x < slot.rectMm.right ||
              p.x == border.right &&
                  (slot.rectMm.right - border.right).abs() < 1e-8))
        return slot.text;
    }
    return '';
  }

  String reference(
    Sheet source,
    ContinuationMarker marker,
    ContinuationTarget target,
  ) {
    final format =
        marker.referenceFormat.isEmpty
            ? resolver.project.continuationFormat
            : marker.referenceFormat;
    final sheet = target.sheet;
    final zone = column(target);
    final ref = fullPageDesignation(sheet) + (zone.isEmpty ? '' : '.$zone');
    late final landing =
        _landings.putIfAbsent(sheet, () => _trace(sheet))[target.marker.id];
    late final device =
        landing == null ? null : sheet.deviceById(landing.deviceId);
    late final component = resolver.components[device?.componentId];
    final text =
        format
            .replaceAllMapped(_field, (match) {
              final value = switch (match[2]) {
                'ref' => ref,
                'page' => sheet.number,
                'column' => zone,
                'label' => resolver.links[marker.linkId]?.label ?? '',
                'device' =>
                  component == null ? '' : resolver.fullDesignation(component),
                'device.short' =>
                  component == null
                      ? ''
                      : resolver.relativeDesignation(
                        component,
                        source.structure,
                      ),
                'pin' =>
                  device == null
                      ? ''
                      : resolver.port(device, landing!.portId)?.label ?? '',
                _ => null,
              };
              if (value == null) return match[0]!;
              return value.isEmpty ? '' : '${match[1]}$value';
            })
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
    return text.isEmpty ? ref : text;
  }

  static final _field = RegExp(r'([.:/]?)\{([a-z.]+)\}');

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

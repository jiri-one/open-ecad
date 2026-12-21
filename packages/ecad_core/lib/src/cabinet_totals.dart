// SPDX-License-Identifier: GPL-3.0-or-later
import 'model.dart';
import 'resolver.dart';

enum CabinetItemKind { enclosure, surface, rail, device, busbar }

final class CabinetItem {
  const CabinetItem(
    this.kind,
    this.layoutId,
    this.id,
    this.componentId,
    this.massKg, {
    this.massIncludedInId,
    this.lengthMm,
    this.lossWatts,
  });
  final CabinetItemKind kind;
  final String layoutId, id;
  final String? componentId, massIncludedInId;
  final double? massKg, lengthMm, lossWatts;
  bool get heatSource =>
      kind == CabinetItemKind.device || kind == CabinetItemKind.busbar;
  Map<String, Object> toJson() => {
    'kind': kind.name,
    'layoutId': layoutId,
    'id': id,
    if (componentId != null) 'componentId': componentId!,
    if (massKg != null) 'massKg': massKg!,
    if (massIncludedInId != null) 'massIncludedInId': massIncludedInId!,
    if (lengthMm != null) 'lengthMm': lengthMm!,
    if (lossWatts != null) 'lossWatts': lossWatts!,
  };
}

final class CabinetTotals {
  CabinetTotals._(Iterable<CabinetItem> source)
    : items = List.unmodifiable(source);
  final List<CabinetItem> items;
  late final missingMass = List<CabinetItem>.unmodifiable(
    items.where((i) => i.massKg == null && i.massIncludedInId == null),
  );
  late final missingLoss = List<CabinetItem>.unmodifiable(
    items.where((i) => i.heatSource && i.lossWatts == null),
  );
  late final double knownMassKg = items.fold(
    0.0,
    (sum, i) => sum + (i.massIncludedInId == null ? i.massKg ?? 0 : 0),
  );
  late final double knownLossWatts = items.fold(
    0.0,
    (sum, i) => sum + (i.lossWatts ?? 0),
  );
  double? get massKg => missingMass.isEmpty ? knownMassKg : null;
  double? get lossWatts => missingLoss.isEmpty ? knownLossWatts : null;
  Map<String, Object> toJson() => {
    'knownMassKg': knownMassKg,
    'knownLossWatts': knownLossWatts,
    'unknownMassCount': missingMass.length,
    'unknownLossCount': missingLoss.length,
    if (massKg != null) 'massKg': massKg!,
    if (lossWatts != null) 'lossWatts': lossWatts!,
  };

  factory CabinetTotals.forLayout(
    ProjectResolver resolver,
    MountingLayout layout, {
    bool wholeEnclosure = true,
  }) {
    final box = layout.enclosureComponentId;
    final surfaces =
        wholeEnclosure && box != null
            ? resolver.project.mountingLayouts.where(
              (l) => l.enclosureComponentId == box,
            )
            : [layout];
    final pieces = {
      if (wholeEnclosure && box != null) box,
      for (final face in surfaces) ...[
        if (face.surfaceComponentId case final id?) id,
        for (final p in face.placements) p.componentId,
      ],
    };
    final consumed = <(String, String), int>{};
    String? includedMass(Component c) {
      final parent = c.procurement.includedInComponentId;
      if (parent == null || !pieces.contains(parent)) return null;
      final assembly =
          resolver.articles[resolver.components[parent]?.articleId];
      if (assembly?.massKg == null) return null;
      for (final member in assembly!.composition.parts) {
        if (member.role != ArticlePartRole.assemblyMember ||
            member.articleId != c.articleId)
          continue;
        final key = (parent, member.articleId);
        final count = consumed[key] ?? 0;
        if (count >= member.count) return null;
        consumed[key] = count + 1;
        return parent;
      }
      return null;
    }

    final seen = <String>{};
    final result = <CabinetItem>[];
    for (final l in surfaces) {
      void include(
        CabinetItemKind kind,
        String id,
        String? componentId, {
        double? length,
        double? loss,
      }) {
        if (length == null && !seen.add(componentId!)) return;
        final c = resolver.components[componentId];
        final a = resolver.articles[c?.articleId];
        final mass = a?.massKg;
        final expected =
            length == null ? QuantityUnit.piece : QuantityUnit.metre;
        result.add(
          CabinetItem(
            kind,
            l.id,
            id,
            componentId,
            mass == null || a?.unit != expected
                ? null
                : mass * (length == null ? 1 : length / 1000),
            massIncludedInId:
                length == null && c != null ? includedMass(c) : null,
            lengthMm: length,
            lossWatts: loss,
          ),
        );
      }

      if (wholeEnclosure && box != null)
        include(CabinetItemKind.enclosure, box, box);
      if (l.surfaceComponentId case final id?)
        include(CabinetItemKind.surface, id, id);
      for (final p in l.placements)
        include(
          CabinetItemKind.device,
          p.id,
          p.componentId,
          loss: p.requirements.lossWatts,
        );
      for (final r in l.rails)
        include(
          CabinetItemKind.rail,
          r.id,
          r.materialComponentId,
          length: r.lengthMm,
        );
      for (final b in l.busbars)
        include(
          CabinetItemKind.busbar,
          b.id,
          b.materialComponentId,
          length: b.lengthMm,
          loss: b.lossWatts,
        );
    }
    return CabinetTotals._(result);
  }
}

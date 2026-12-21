// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'bom.dart';

typedef CableEndRow =
    ({
      CableEnd end,
      ComponentRow? target,
      String? designation,
      ComponentRow? gland,
    });

typedef CableRow =
    ({ComponentRow source, CableSpec cable, CableEndRow from, CableEndRow to});

typedef PlacementRow =
    ({
      int position,
      ComponentRow source,
      MountingPlacement placement,
      RectUnits boundsMm,
    });

typedef LayoutReport =
    ({
      MountingLayout layout,
      ComponentRow? surface,
      List<PlacementRow> placements,
      List<CableRow> outgoing,
    });

final class InstallationReports {
  InstallationReports._(this._bom);

  final BomProjection _bom;
  EcadProject get _project => _bom._project;
  late final _resolver = ProjectResolver(_project);
  late final _components = _bom.componentsById;

  late final List<BomArticleRow> materials = List.unmodifiable(
    _groupArticles(
      _resolver,
      _billItems(_project).where((c) => c.kind == ComponentKind.material),
    ),
  );

  // Accessories may already have their own material rows. Never add the two totals.
  late final List<ArticleRequirement> installedParts = List.unmodifiable(
    ArticleRelations(_project).requirements(
      _billItems(_project).where((c) => c.usage == ComponentUsage.installed),
    )..sort(_compareRequirements),
  );

  late final List<CableRow> cables = List.unmodifiable([
    for (final row in _bom.components)
      if (row.component.cable case final cable?)
        (source: row, cable: cable, from: _end(cable.from), to: _end(cable.to)),
  ]);

  CableEndRow _end(CableEnd end) {
    final target = _components[end.componentId];
    return (
      end: end,
      target: target,
      designation:
          target == null
              ? end.externalTarget
              : _resolver.fullDesignation(target.component),
      gland: _components[end.glandComponentId],
    );
  }

  late final List<LayoutReport> layouts = List.unmodifiable(_layouts());

  Iterable<LayoutReport> _layouts() sync* {
    final outgoing = <String, List<CableRow>>{};
    for (final row in cables) {
      void add(CableEndRow here, CableEndRow other) {
        final layout = here.target?.layoutId;
        if (layout == null) return;
        final there = other.target?.layoutId;
        if (other.end.externalTarget != null ||
            there != null && there != layout) {
          (outgoing[layout] ??= []).add(row);
        }
      }

      add(row.from, row.to);
      add(row.to, row.from);
    }
    for (final layout in _project.mountingLayouts) {
      final placements =
          layout.placements.toList()..sort((a, b) {
            final y = a.centerMm.y.compareTo(b.centerMm.y);
            if (y != 0) return y;
            final x = a.centerMm.x.compareTo(b.centerMm.x);
            return x != 0 ? x : a.id.compareTo(b.id);
          });
      yield (
        layout: layout,
        surface: _components[layout.surfaceComponentId],
        placements: List<PlacementRow>.unmodifiable([
          for (final (i, placement) in placements.indexed)
            (
              position: i + 1,
              source: _components[placement.componentId]!,
              placement: placement,
              boundsMm: _resolver.mountingBounds(placement)!,
            ),
        ]),
        outgoing: List<CableRow>.unmodifiable(outgoing[layout.id] ?? const []),
      );
    }
  }
}

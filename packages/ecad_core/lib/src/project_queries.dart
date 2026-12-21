// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'article_catalog.dart';
import 'article_relations.dart';
import 'bom.dart';
import 'cabinet_analysis.dart';
import 'cabinet_totals.dart';
import 'findings.dart';
import 'line_wiring.dart';
import 'model.dart';
import 'physical_connections.dart';
import 'potentials.dart';
import 'printed_text.dart';
import 'resolver.dart';
import 'validation.dart';
import 'wire_properties.dart';

final class QueryWindow {
  const QueryWindow({this.offset = 0, this.limit = 50});
  static const maxLimit = 100;
  final int offset;
  final int limit;
}

final class QueryPage<T> {
  QueryPage.fromRows(EcadProject project, QueryWindow window, Iterable<T> rows)
    : projectId = project.id,
      revision = project.revision,
      offset = window.offset {
    RangeError.checkNotNegative(offset, 'offset');
    final limit = RangeError.checkValueInInterval(
      window.limit,
      1,
      QueryWindow.maxLimit,
      'limit',
    );
    // A filtered iterable may keep skipping even after the source is exhausted.
    final batch = <T>[];
    var remaining = offset;
    for (final row in rows) {
      if (remaining > 0) {
        remaining--;
        continue;
      }
      batch.add(row);
      if (batch.length > limit) break;
    }
    nextOffset = batch.length > limit ? offset + limit : null;
    items = List.unmodifiable(batch.take(limit));
  }

  final String projectId;
  final int revision;
  final int offset;
  late final int? nextOffset;
  late final List<T> items;
}

typedef ComponentUse =
    ({
      String componentId,
      String designation,
      String? stripId,
      String? terminalNumber,
      String? articleId,
      String? rowKey,
      bool auxiliaryOnly,
      ComponentKind kind,
      ComponentUsage usage,
      Quantity quantity,
      Procurement procurement,
      CableSpec? cable,
      int glandHoles,
      int occurrences,
      int mountingViews,
      String? placementId,
    });

typedef BomItemUse =
    ({
      String rowKey,
      String? articleId,
      QuantityUnit unit,
      int knownBaseUnits,
      int unknownQuantities,
      int purchaseKnownBaseUnits,
      int purchaseUnknownQuantities,
      int? packsToPurchase,
      int? orderBaseUnits,
      int? surplusBaseUnits,
      int components,
      int represented,
    });

typedef ArticleUse =
    ({
      String articleId,
      String? rowKey,
      int components,
      QuantityUnit unit,
      bool incomplete,
      bool duplicate,
      int attachments,
      double? massKg,
      int? packBaseUnits,
      int? packsToPurchase,
    });

typedef SchematicOccurrence =
    ({
      String sheetId,
      String componentId,
      String deviceId,
      String functionId,
      Vec2 position,
      OccurrenceMode mode,
      bool isMain,
      bool isPreferred,
    });

typedef MountingOccurrence =
    ({
      String componentId,
      String layoutId,
      String designation,
      DimensionsMm? dimensionsMm,
      CableEntry? entry,
      String? placementId,
      String? railId,
      MountingRequirements? requirements,
      Vec2? centerMm,
      double? rotation,
      String? sheetId,
    });

final class BusbarUse {
  BusbarUse(this.bar, Map<String, double> cuts, ProjectResolver resolver)
    : requiredStockMm = cuts[bar.materialComponentId],
      stockMm =
          resolver.components[bar.materialComponentId]?.quantity.baseUnits;
  final Busbar bar;
  final double? requiredStockMm;
  final int? stockMm;
  RailStockStatus get stockStatus =>
      RailStockStatus.compare(requiredStockMm, stockMm);
}

final class RailUse {
  RailUse._(this._analysis, this.rail, this.requiredStockMm, this.stockMm);
  final CabinetAnalysis _analysis;
  String get layoutId => _analysis.layout.id;
  final DinRail rail;
  final double? requiredStockMm;
  final int? stockMm;
  late final space = _analysis.space(rail);
  RailStockStatus get stockStatus =>
      RailStockStatus.compare(requiredStockMm, stockMm);
}

typedef TerminalConnection =
    ({
      String componentId,
      String terminalId,
      String designation,
      String? netId,
    });

typedef WiringPort =
    ({
      String componentId,
      String terminalId,
      String sheetId,
      TerminalRef ref,
      String label,
      bool wired,
    });

typedef NetWire =
    ({
      String netId,
      String sheetId,
      String wireId,
      WireProperties properties,
      NetPotential? potential,
      WireEndpoint from,
      WireEndpoint to,
      ElectricalNode fromNode,
      ElectricalNode toNode,
      bool automatic,
    });

extension NetWireValues on NetWire {
  double? get effectiveCrossSectionMm2 => properties.crossSectionMm2?.value;
}

typedef PhysicalWire =
    ({
      String netId,
      String sheetId,
      String firstWireId,
      NetPotential? potential,
      int stepIndex,
      int stepCount,
      PhysicalStep step,
      WireProperties properties,
      bool closed,
      WireEndpoint? from,
      WireEndpoint? to,
      ElectricalNode? fromNode,
      ElectricalNode? toNode,
    });

typedef ConnectionTarget =
    ({
      String netId,
      String sheetId,
      WireSide side,
      WireEndpoint endpoint,
      ElectricalNode node,
      String reachingWireId,
    });

typedef MarkerOccurrence =
    ({
      String linkId,
      String sheetId,
      String markerId,
      Vec2 position,
      ContinuationGlyph glyph,
      PotentialSource? source,
      String scope,
      ContinuationMode mode,
      ContinuationFlow flow,
      bool wired,
      String? netId,
    });

/// Unknown IDs are tolerated because editor selections can outlive an edit.
class ProjectQueries {
  ProjectQueries(this._project) {
    requireValidProject(_project);
  }

  final EcadProject _project;
  String get projectId => _project.id;
  int get revision => _project.revision;

  ProjectQueries updated(EcadProject next) {
    if (next.id != projectId) throw ArgumentError.value(next.id, 'next.id');
    // Two proposals may share a revision number but have different contents.
    return identical(next, _project) ? this : ProjectQueries(next);
  }

  late final _findings = ProjectFindings(_project);

  QueryPage<ProjectFinding> findings({
    String? sheetId,
    String? code,
    DiagnosticSeverity? severity,
    QueryWindow window = const QueryWindow(),
  }) {
    try {
      return QueryPage.fromRows(
        _project,
        window,
        _findings.items.where(
          (f) =>
              (sheetId == null || f.sheetId == sheetId) &&
              (code == null || f.key.code == code) &&
              (severity == null || f.severity == severity),
        ),
      );
    } on OverlapLimitExceeded catch (error) {
      throw EcadException(
        Msg.tooManyOverlaps(error.layoutId),
        code: 'limit_exceeded',
      );
    }
  }

  late final _index = ConnectivityIndex.build(_project);
  late final _lines = LineWiring(_project);
  late final _wireProperties = WirePropertyIndex(_project);
  late final _resolver = ProjectResolver(_project);
  late final _devices = {
    for (final s in _project.pages)
      for (final d in s.devices) d.id: (sheet: s, device: d),
  };
  late final _markers = {
    for (final s in _project.pages)
      for (final m in s.continuations) m.id: (sheet: s, marker: m),
  };
  late final _bom = buildBom(_project);
  late final _components = _bom.componentsById;
  late final _byComponent = {
    for (final row in _bom.articles)
      for (final id in row.componentIds) id: row,
  };
  late final _byArticle = {
    for (final row in _bom.articles)
      if (row.articleId != null) row.articleId!: row,
  };

  bool hasBomRow(String rowKey) =>
      _bom.articles.any((row) => row.rowKey == rowKey);
  bool hasNet(String netId) => _nets.wires.containsKey(netId);
  bool hasMarker(String markerId) => _markers.containsKey(markerId);
  Device? deviceById(String deviceId) => _devices[deviceId]?.device;

  QueryPage<ComponentUse> components({
    String? componentId,
    String? designation,
    String? stripId,
    String? terminalNumber,
    String? articleId,
    String? rowKey,
    bool? cable,
    bool? represented,
    QueryWindow window = const QueryWindow(),
  }) {
    if (designation != null && printedText(designation).isEmpty) {
      throw const EcadException(
        Msg.designationRequired,
        code: 'invalid_schema',
      );
    }
    final owners =
        designation == null
            ? null
            : _resolver.addresses.componentIds(designation);
    final rows = _components.values.where((row) {
      final c = row.component;
      return (componentId == null || c.id == componentId) &&
          (cable == null || (c.cable != null) == cable) &&
          (owners == null || owners.contains(c.id)) &&
          (stripId == null || c.terminal?.stripId == stripId) &&
          (terminalNumber == null || c.terminal?.number == terminalNumber) &&
          (articleId == null || c.articleId == articleId) &&
          (rowKey == null || _byComponent[c.id]?.rowKey == rowKey) &&
          (represented == null || row.hasRepresentation == represented);
    });
    return QueryPage.fromRows(
      _project,
      window,
      rows.map((row) {
        final c = row.component;
        return (
          componentId: c.id,
          designation: _resolver.fullDesignation(c),
          stripId: c.terminal?.stripId,
          terminalNumber: c.terminal?.number,
          articleId: c.articleId,
          rowKey: _byComponent[c.id]?.rowKey,
          auxiliaryOnly: c.auxiliaryOnly,
          kind: c.kind,
          usage: c.usage,
          quantity: c.quantity,
          procurement: c.procurement,
          cable: c.cable,
          glandHoles: c.glandHoles,
          occurrences: row.occurrences.length,
          mountingViews: row.mountingSheetIds.length,
          placementId: row.placementId,
        );
      }),
    );
  }

  QueryPage<BomItemUse> bomItems({
    bool? represented,
    QueryWindow window = const QueryWindow(),
  }) {
    final items = _bom.articles.map(
      (row) => (
        rowKey: row.rowKey,
        articleId: row.articleId,
        unit: row.unit,
        knownBaseUnits: row.requiredTotal.knownBaseUnits,
        unknownQuantities: row.requiredTotal.unknownComponentIds.length,
        purchaseKnownBaseUnits: row.toPurchase.knownBaseUnits,
        purchaseUnknownQuantities: row.toPurchase.unknownComponentIds.length,
        packsToPurchase: row.packsToPurchase,
        orderBaseUnits: row.orderBaseUnits,
        surplusBaseUnits: row.surplusBaseUnits,
        components: row.componentIds.length,
        represented:
            row.componentIds
                .where((id) => _components[id]!.hasRepresentation)
                .length,
      ),
    );
    return QueryPage.fromRows(
      _project,
      window,
      items.where(
        (r) => represented == null || (r.represented > 0) == represented,
      ),
    );
  }

  QueryPage<ArticleRequirement> bomParts({
    QueryWindow window = const QueryWindow(),
  }) => QueryPage.fromRows(_project, window, _bom.breakdown);

  QueryPage<ArticleUse> articles({
    bool? assigned,
    ArticleFilter filter = const ArticleFilter(),
    QueryWindow window = const QueryWindow(),
  }) {
    final catalog = ArticleCatalog(_project);
    return QueryPage.fromRows(
      _project,
      window,
      catalog
          .search(filter)
          .where(
            (a) => assigned == null || _byArticle.containsKey(a.id) == assigned,
          )
          .map((a) {
            final row = _byArticle[a.id];
            return (
              articleId: a.id,
              rowKey: row?.rowKey,
              components: row?.componentIds.length ?? 0,
              unit: a.unit,
              incomplete: !a.complete,
              duplicate: catalog.isDuplicate(a),
              attachments: a.attachments.files.length,
              massKg: a.massKg,
              packBaseUnits: a.packSize?.baseUnits,
              packsToPurchase: row?.packsToPurchase,
            );
          }),
    );
  }

  QueryPage<ArticlePartTotal> articleParts(
    String articleId, {
    QueryWindow window = const QueryWindow(),
  }) => QueryPage.fromRows(
    _project,
    window,
    _project.articleById(articleId) == null
        ? const <ArticlePartTotal>[]
        : ArticleRelations(_project).partsFor(articleId),
  );

  SchematicOccurrence _occurrence(DeviceOccurrence item) {
    final device = item.device;
    return (
      sheetId: item.sheet.id,
      componentId: device.componentId,
      deviceId: device.id,
      functionId: device.functionId,
      position: device.position,
      mode: device.mode,
      isMain: _resolver.isMainFunction(device),
      isPreferred:
          _resolver
              .preferredOccurrence(device.componentId, device.functionId)
              ?.device
              .id ==
          device.id,
    );
  }

  QueryPage<FunctionUse> functions(
    String componentId, {
    bool? represented,
    QueryWindow window = const QueryWindow(),
  }) => QueryPage.fromRows(
    _project,
    window,
    _resolver
        .functionsOf(componentId)
        .where(
          (row) =>
              represented == null ||
              (row.wiringOccurrences + row.referenceOccurrences > 0) ==
                  represented,
        ),
  );

  QueryPage<SchematicOccurrence> occurrences(
    String componentId, {
    String? exceptDeviceId,
    QueryWindow window = const QueryWindow(),
  }) {
    final matches = [
      for (final entry in _devices.values)
        if (entry.device.componentId == componentId &&
            entry.device.id != exceptDeviceId)
          entry,
    ]..sort((a, b) => a.device.id.compareTo(b.device.id));
    return QueryPage.fromRows(_project, window, matches.map(_occurrence));
  }

  QueryPage<SchematicOccurrence> crossReferences(
    String deviceId, {
    QueryWindow window = const QueryWindow(),
  }) {
    final source = _devices[deviceId];
    if (source == null) return QueryPage.fromRows(_project, window, const []);
    return QueryPage.fromRows(
      _project,
      window,
      _resolver.otherOccurrences(source.device).map(_occurrence),
    );
  }

  QueryPage<MountingLayout> mountingLayouts({
    QueryWindow window = const QueryWindow(),
  }) => QueryPage.fromRows(_project, window, _project.mountingLayouts);

  QueryPage<RectUnits> mountingZones(
    String layoutId, {
    QueryWindow window = const QueryWindow(),
  }) => QueryPage.fromRows(
    _project,
    window,
    _resolver.layouts[layoutId]?.keepoutsMm ?? const [],
  );

  final _totals = <String, CabinetTotals>{};
  CabinetTotals cabinetTotals(String layoutId) {
    final layout = _resolver.layouts[layoutId];
    if (layout == null)
      throw EcadException(Msg.missingId(layoutId), code: 'missing_layout');
    return _totals.putIfAbsent(
      layout.enclosureComponentId ?? layout.id,
      () => CabinetTotals.forLayout(_resolver, layout),
    );
  }

  QueryPage<CabinetItem> cabinetItems(
    String layoutId, {
    QueryWindow window = const QueryWindow(),
  }) => QueryPage.fromRows(_project, window, cabinetTotals(layoutId).items);

  QueryPage<DrillingPoint> drilling(
    String layoutId, {
    QueryWindow window = const QueryWindow(),
  }) {
    final layout = _resolver.layouts[layoutId];
    return QueryPage.fromRows(
      _project,
      window,
      layout == null ? const [] : MountingGeometry(layout).holes,
    );
  }

  QueryPage<MountingMeasure> measures(
    String layoutId, {
    QueryWindow window = const QueryWindow(),
  }) => QueryPage.fromRows(
    _project,
    window,
    _resolver.layouts[layoutId]?.measures ?? const [],
  );

  late final _barCuts = CabinetAnalysis.barLengths(_project);

  QueryPage<BusbarUse> busbars(
    String layoutId, {
    QueryWindow window = const QueryWindow(),
  }) => QueryPage.fromRows(
    _project,
    window,
    _resolver.layouts[layoutId]?.busbars.map(
          (b) => BusbarUse(b, _barCuts, _resolver),
        ) ??
        const [],
  );

  late final _cuts = CabinetAnalysis.cutLengths(_project);

  QueryPage<RailUse> dinRails({
    String? layoutId,
    QueryWindow window = const QueryWindow(),
  }) {
    Iterable<RailUse> rows() sync* {
      for (final layout in _project.mountingLayouts) {
        if (layoutId != null && layout.id != layoutId) continue;
        final analysis = CabinetAnalysis(_resolver, layout);
        for (final rail in layout.rails) {
          final id = rail.materialComponentId;
          yield RailUse._(
            analysis,
            rail,
            _cuts[id],
            _resolver.components[id]?.quantity.baseUnits,
          );
        }
      }
    }

    return QueryPage.fromRows(_project, window, rows());
  }

  Iterable<Map<String, Object?>> referenceRows(String deviceId) sync* {
    final source = _devices[deviceId];
    if (source == null)
      throw EcadException(Msg.missingId(deviceId), code: 'missing_device');
    final display = _resolver.referenceDisplay(source.device);
    Map<String, Object?> target(DeviceOccurrence o) => {
      'deviceId': o.device.id,
      'sheetId': o.sheet.id,
      'reference': _resolver.referenceText(o, from: source.sheet),
    };
    for (final o in display.text) {
      yield {'kind': 'text', 'functionId': o.device.functionId, ...target(o)};
    }
    for (final row in display.contacts) {
      final form = display.image!.form;
      yield {
        'kind': form.name,
        'functionId': row.functionId,
        'symbol': row.symbol.name,
        if (form == ContactImageForm.mirror) ...{
          'left': row.left,
          'right': row.right,
        },
        if (row.target case final o?) ...target(o),
      };
    }
  }

  QueryPage<MountingOccurrence> mounting(
    String componentId, {
    QueryWindow window = const QueryWindow(),
  }) {
    final row = _components[componentId];
    if (row == null) return QueryPage.fromRows(_project, window, const []);
    final views = <String, List<String>>{};
    for (final id in row.mountingSheetIds) {
      final layoutId = _resolver.sheets[id]!.mountingView!.layoutId;
      (views[layoutId] ??= []).add(id);
    }
    final layouts =
        _project.mountingLayouts
            .where(
              (l) => l.supportIds.contains(componentId) || l.id == row.layoutId,
            )
            .toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    return QueryPage.fromRows(
      _project,
      window,
      layouts.expand((layout) {
        final placement =
            layout.placements.where((p) => p.id == row.placementId).firstOrNull;
        final sheetIds = views[layout.id]?..sort();
        // A cropped or absent view does not remove a physical placement.
        return (sheetIds ?? <String?>[null]).map(
          (id) => (
            componentId: componentId,
            layoutId: layout.id,
            designation: _resolver.fullDesignation(row.component),
            dimensionsMm:
                placement == null
                    ? null
                    : _resolver.dimensionsFor(row.component),
            entry:
                placement == null ? null : _resolver.mountingEntry(placement),
            placementId: placement?.id,
            railId: placement?.railId,
            requirements: placement?.requirements,
            centerMm: placement?.centerMm,
            rotation: placement?.rotation,
            sheetId: id,
          ),
        );
      }),
    );
  }

  late final _wired = {
    for (final w in _index.wires) ...[w.from, w.to],
  };
  late final _nets = _Networks(_index);
  late final _potentials = PotentialIndex(_project);

  TerminalConnection _terminal(
    String componentId,
    ComponentTerminal terminal,
  ) => (
    componentId: componentId,
    terminalId: terminal.id,
    designation: terminal.designation,
    netId: _index.netId(ElectricalNode.terminal(componentId, terminal.id)),
  );

  QueryPage<TerminalConnection> terminals(
    String componentId, {
    QueryWindow window = const QueryWindow(),
  }) {
    final terminals = [
      ...?_resolver.components[componentId]?.electrical?.terminals,
    ]..sort((a, b) => a.id.compareTo(b.id));
    return QueryPage.fromRows(
      _project,
      window,
      terminals.map((t) => _terminal(componentId, t)),
    );
  }

  QueryPage<WiringPort> ports(
    String componentId, {
    String? terminalId,
    QueryWindow window = const QueryWindow(),
  }) {
    final refs = [
      for (final MapEntry(key: ref, value: node) in _index.portNodes.entries)
        if (ref is TerminalRef &&
            node.componentId == componentId &&
            (terminalId == null || node.terminalId == terminalId))
          ref,
    ]..sort((a, b) {
      final order = a.deviceId.compareTo(b.deviceId);
      return order != 0 ? order : a.portId.compareTo(b.portId);
    });
    return QueryPage.fromRows(
      _project,
      window,
      refs.map((ref) {
        final item = _devices[ref.deviceId]!;
        return (
          componentId: componentId,
          terminalId: _index.portNodes[ref]!.terminalId!,
          sheetId: item.sheet.id,
          ref: ref,
          label: _resolver.port(item.device, ref.portId)!.label,
          wired: _wired.contains(ref),
        );
      }),
    );
  }

  QueryPage<TerminalConnection> netTerminals(
    String netId, {
    String? exceptTerminalId,
    QueryWindow window = const QueryWindow(),
  }) {
    final pins = _nets.terminals[netId] ?? const <ElectricalNode>[];
    return QueryPage.fromRows(
      _project,
      window,
      pins.where((node) => node.terminalId != exceptTerminalId).map((node) {
        final componentId = node.componentId!;
        final model = _resolver.components[componentId]!.electrical!;
        return _terminal(componentId, model.terminalById(node.terminalId!)!);
      }),
    );
  }

  late final _ownerSheets = {
    for (final sheet in _project.pages) ...{
      for (final device in sheet.devices) device.id: sheet.id,
      for (final marker in sheet.continuations) marker.id: sheet.id,
      for (final corner in sheet.corners) corner.id: sheet.id,
    },
  };

  QueryPage<NetWire> netWires(
    String netId, {
    String? terminalId,
    QueryWindow window = const QueryWindow(),
  }) {
    final group = _nets.wires[netId] ?? const <Wire>[];
    final wires = group.where(
      (w) =>
          terminalId == null ||
          _index.portNodes[w.from]!.terminalId == terminalId ||
          _index.portNodes[w.to]!.terminalId == terminalId,
    );
    return QueryPage.fromRows(
      _project,
      window,
      wires.map(
        (w) => (
          netId: netId,
          sheetId: _ownerSheets[w.from.ownerId]!,
          wireId: w.id,
          properties: _wireProperties.ofWire(w.id),
          potential: _potentials.forNet(netId),
          from: w.from,
          to: w.to,
          fromNode: _index.portNodes[w.from]!,
          toNode: _index.portNodes[w.to]!,
          automatic: w.isAutomatic,
        ),
      ),
    );
  }

  late final _wireSheets = {
    for (final sheet in _project.pages)
      if (_project.analyses(sheet))
        for (final wire in _resolver.wires(sheet)) wire.id: sheet,
  };

  bool hasWire(String id) => _wireSheets.containsKey(id);

  QueryPage<PhysicalWire> physicalConnections({
    String? sheetId,
    String? netId,
    String? terminalId,
    String? wireId,
    QueryWindow window = const QueryWindow(),
  }) {
    Iterable<(Sheet, PhysicalConnection)> paths() sync* {
      if (wireId != null) {
        final sheet = _wireSheets[wireId];
        if (sheet != null && (sheetId == null || sheet.id == sheetId)) {
          yield (sheet, PhysicalConnections(sheet).ofWire(wireId)!);
        }
        return;
      }
      if (netId != null) {
        final seen = <String>{};
        for (final w in _nets.wires[netId] ?? const <Wire>[]) {
          if (!seen.add(w.id)) continue;
          final sheet = _wireSheets[w.id]!;
          if (sheetId != null && sheetId != sheet.id) continue;
          final path = PhysicalConnections(sheet).ofWire(w.id)!;
          // All steps are on this net. Emit each path once, at its first wire.
          if (path.steps.first.wire.id == w.id) yield (sheet, path);
        }
        return;
      }
      for (final sheet in _project.pages) {
        if (!_project.analyses(sheet) || sheetId != null && sheet.id != sheetId)
          continue;
        for (final path in PhysicalConnections(sheet).connections) {
          yield (sheet, path);
        }
      }
    }

    Iterable<PhysicalWire> rows() sync* {
      for (final (sheet, raw) in paths()) {
        for (final path in _lines.paths(raw)) {
          final first = path.steps.first;
          final id = _index.netId(_index.portNodes[first.from])!;
          if (netId != null && id != netId) continue;
          final fromNode = _index.portNodes[path.from],
              toNode = _index.portNodes[path.to];
          if (terminalId != null &&
              fromNode?.terminalId != terminalId &&
              toNode?.terminalId != terminalId)
            continue;
          for (final (i, step) in path.steps.indexed) {
            yield (
              netId: id,
              sheetId: sheet.id,
              firstWireId: first.wire.id,
              potential: _potentials.forNet(id),
              stepIndex: i,
              stepCount: path.steps.length,
              step: step,
              properties: _wireProperties.ofWire(
                step.wire.id,
                sheetId: sheet.id,
              ),
              closed: path.closed,
              from: path.from,
              to: path.to,
              fromNode: fromNode,
              toNode: toNode,
            );
          }
        }
      }
    }

    return QueryPage.fromRows(_project, window, rows());
  }

  QueryPage<ConnectionTarget> connectionTargets(
    String wireId, {
    QueryWindow window = const QueryWindow(),
  }) {
    Iterable<ConnectionTarget> rows() sync* {
      final sheet = _wireSheets[wireId];
      if (sheet == null) return;
      Iterable<PhysicalTarget> targets() sync* {
        if (_lines.poles(wireId) case final wires?) {
          for (final wire in wires) {
            yield (side: WireSide.from, endpoint: wire.from, wire: wire);
            yield (side: WireSide.to, endpoint: wire.to, wire: wire);
          }
          return;
        }
        yield* PhysicalConnections(sheet).targets(wireId);
      }

      for (final target in targets()) {
        final node = _index.portNodes[target.endpoint]!;
        if (_index.netId(node) == null) continue;
        yield (
          netId: _index.netId(node)!,
          sheetId: sheet.id,
          side: target.side,
          endpoint: target.endpoint,
          node: node,
          reachingWireId: target.wire.id,
        );
      }
    }

    return QueryPage.fromRows(_project, window, rows());
  }

  QueryPage<MarkerOccurrence> continuations({
    String? linkId,
    String? fromMarkerId,
    QueryWindow window = const QueryWindow(),
  }) {
    final source = _markers[fromMarkerId];
    if (fromMarkerId != null && source == null) {
      return QueryPage.fromRows(_project, window, const []);
    }
    final ids = [
      if (source == null) ...[
        for (final entry in _markers.values)
          if (linkId == null || entry.marker.linkId == linkId) entry.marker.id,
      ] else if (linkId == null || linkId == source.marker.linkId)
        for (final target in _resolver.continuationTargets(source.marker))
          target.marker.id,
    ]..sort();
    return QueryPage.fromRows(
      _project,
      window,
      ids.map((id) {
        final item = _markers[id]!;
        final marker = item.marker;
        return (
          linkId: marker.linkId,
          sheetId: item.sheet.id,
          markerId: id,
          position: marker.position,
          glyph: marker.glyph,
          source: _potentials.sourceAt(id),
          scope: _resolver.links[marker.linkId]!.scope,
          mode: _resolver.links[marker.linkId]!.mode,
          flow: marker.flow,
          wired: _wired.contains(ContinuationRef(markerId: id)),
          netId:
              _project.analyses(item.sheet)
                  ? _index.netId(ElectricalNode.link(marker.linkId))
                  : null,
        );
      }),
    );
  }
}

class _Networks {
  _Networks(ConnectivityIndex index) {
    for (final node in index.wiredNodes) {
      if (node.terminalId == null) continue;
      (terminals[index.netId(node)!] ??= []).add(node);
    }
    for (final wire in index.wires) {
      final id = index.netId(index.portNodes[wire.from])!;
      (wires[id] ??= []).add(wire);
    }
    for (final group in terminals.values) {
      group.sort((a, b) => a.terminalId!.compareTo(b.terminalId!));
    }
    for (final group in wires.values) {
      group.sort((a, b) => a.id.compareTo(b.id));
    }
  }

  final terminals = <String, List<ElectricalNode>>{};
  final wires = <String, List<Wire>>{};
}

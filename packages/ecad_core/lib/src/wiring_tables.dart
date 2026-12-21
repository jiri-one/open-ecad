// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'bom.dart';

final class WiringTable implements ReportTable {
  WiringTable._(
    this.kind,
    this.language,
    Iterable<String> columns,
    Iterable<ReportRow> rows,
    this.totalDiagramLengthMm,
    this.diagramNote,
  ) : columns = List.unmodifiable(columns),
      rows = List.unmodifiable(rows);

  final BomReportKind kind;
  final String language;
  final List<String> columns;
  final List<ReportRow> rows;
  final double? totalDiagramLengthMm;
  final String? diagramNote;

  Map<String, Object> get header => {
    'kind': kind.name,
    'language': language,
    'columns': columns,
    if (diagramNote != null) 'diagramNote': diagramNote!,
    if (totalDiagramLengthMm != null)
      'totalDiagramLengthMm': totalDiagramLengthMm!,
  };
}

final _wiringTables = Expando<Map<BomReportKind, WiringTable>>();

WiringTable buildWiringTable(EcadProject project, BomReportKind kind) =>
    prepareWiringTable(project, kind).last!;

Iterable<WiringTable?> prepareWiringTable(
  EcadProject project,
  BomReportKind kind,
) sync* {
  final tables = _wiringTables[project] ??= {};
  if (tables[kind] case final cached?) {
    yield cached;
    return;
  }
  for (final _ in validateProjectStructure(project, forPrinting: true)) {
    yield null;
  }
  final builder = _WiringTableBuilder(project);
  if (BomReportKind.harnessReports.contains(kind) ||
      kind == BomReportKind.mountingMaterials) {
    if (kind == BomReportKind.mountingMaterials
        ? project.hasRoutedHarnessMaterials
        : project.harnesses.isNotEmpty) {
      for (final _ in HarnessIndex(project).prepare()) {
        yield null;
      }
    }
  } else {
    for (final _ in builder.reports.prepareConnections()) {
      yield null;
    }
  }
  if (kind == BomReportKind.wiring) {
    for (final _ in builder.routing.prepare()) {
      yield null;
    }
  }
  if (kind == BomReportKind.connectionPoints ||
      kind == BomReportKind.terminals) {
    for (final _ in builder.reports.prepareContacts()) {
      yield null;
    }
  }
  if (kind == BomReportKind.potentials) {
    for (final _ in builder.reports.prepareNets()) {
      yield null;
    }
  }
  final lengths =
      kind == BomReportKind.wiring && builder.reports.hasGroupedWires;
  if (kind == BomReportKind.wiring) {
    for (final _ in builder.reports.prepareDiagramLengths(
      skip: lengths ? null : builder.routing.routes.keys.toSet(),
    )) {
      yield null;
    }
  }
  final (columns, rows) = builder.build(kind);
  final prepared = <ReportRow>[];
  for (final row in rows) {
    if (row != null) prepared.add(row);
    yield null;
  }
  final total = lengths ? builder.reports.totalDiagramLengthMm : null;
  final note =
      !lengths
          ? null
          : total != null
          ? Msg.reportDiagramTotal(
            Languages.decimal(total.toStringAsFixed(2), builder.language),
          )
          : builder.reports.incompleteWiring
          ? Msg.reportWiringIncomplete
          : Msg.reportMissingLengths;
  yield tables[kind] ??= WiringTable._(
    kind,
    builder.language,
    columns,
    prepared,
    total,
    note?.render(builder.language),
  );
}

enum _WiringValue {
  automatic(Msg.reportAutomatic),
  drawn(Msg.reportDrawn),
  mixed(Msg.reportMixed),
  incompatible(Msg.reportContactConflict),
  loop(Msg.reportLoop),
  conflict(Msg.reportConflict),
  free(Msg.reportFree),
  reserve(Msg.reportReserve),
  unplaced(Msg.reportUnplaced),
  protective(Msg.reportProtective),
  pin(Msg.reportPin),
  missingPin(Msg.reportMissingPin);

  const _WiringValue(this.label);
  final CoreText label;
}

final class _WiringTableBuilder {
  _WiringTableBuilder(this.project);
  final EcadProject project;
  late final resolver = ProjectResolver(project);
  late final reports = WiringReports(project);
  late final routing = CabinetRouting(project);
  String get language => project.documentLanguage;

  String _text(CoreText value) => value.render(language);

  String _cell(_WiringValue value) => _text(value.label);

  (Iterable<String>, Iterable<ReportRow?>) build(BomReportKind kind) {
    final rows = switch (kind) {
      BomReportKind.harnesses ||
      BomReportKind.harnessBranches ||
      BomReportKind.harnessParts => _harnesses(kind),
      BomReportKind.cables => _cables(false),
      BomReportKind.cableCores => _cables(true),
      BomReportKind.wiring => _wiring(),
      BomReportKind.terminals => _terminals(),
      BomReportKind.connectionPoints => _points(),
      BomReportKind.potentials => _potentials(),
      BomReportKind.labels => _labels(),
      BomReportKind.mountingMaterials => _materials(),
      _ =>
        throw const EcadException(
          Msg.invalidReportKind,
          code: 'invalid_schema',
        ),
    };
    final fields = BomTableSpec(kind: kind).defaultFields(project);
    return (fields.map((f) => _text(f.labelText)), rows);
  }

  ReportRow _row(
    String key,
    Iterable<String?> components,
    List<String> cells, {
    List<_Amount> amounts = const [],
  }) => ReportRow._(
    amounts: amounts,
    sourceKey: key,
    componentIds:
        {
          for (final id in components)
            if (id != null && resolver.components[id]?.auxiliaryOnly == false)
              id,
        }.toList(),
    cells: cells,
  );

  String _article(Article? item) =>
      item == null
          ? ''
          : [
            item.manufacturer,
            item.partNumber,
            item.name,
          ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');

  String _sheets(Iterable<Sheet> sheets) =>
      (sheets.toSet().toList()..sort(comparePrintedSheets))
          .map(fullPageDesignation)
          .join(', ');

  String _address(WiringAddress? point) =>
      point?.text ?? _cell(_WiringValue.loop);

  String _potential(NetPotential? potential) {
    if (potential == null) return '';
    String name(PotentialSource s) => s.printedName(resolver.addresses);
    final value = name(potential.source);
    if (potential.conflict case final other?) {
      return '${_cell(_WiringValue.conflict)} · $value / ${name(other)}';
    }
    return value;
  }

  String _property<T extends Object>(RouteProperty<T> property) {
    String format(T value) =>
        value is double
            ? Languages.decimal(value.toString(), language)
            : value.toString();
    if (property.conflict) {
      if (property.value case final local?) {
        final other = property.values.where((v) => v != local).map(format);
        return '${format(local)} · ${_text(Msg.reportOtherSource)} ${other.join(' / ')}';
      }
      return [
        _cell(_WiringValue.conflict),
        property.values.map(format).join(' / '),
        if (!property.complete) _text(Msg.reportUnknownSection),
      ].join(' · ');
    }
    final value = property.value;
    return value == null ? '' : format(value);
  }

  Iterable<ReportRow?> _harnesses(BomReportKind kind) sync* {
    final index = HarnessIndex(project);
    for (final h in project.harnesses) {
      final view = index.topology(h);
      final problems = <String>[];
      for (final w in view.stale) {
        problems.add(_text(Msg.staleHarnessWire(h.name, w.wireId)));
      }
      for (final b in h.branches) {
        final pins = view.ends[b]!;
        final problem = view.problem(b)?.text;
        if (problem != null) problems.add(_text(problem));
        if (kind == BomReportKind.harnessBranches) {
          final cores = <String>[];
          for (final p in pins) {
            if (index.assignments.owner(p.wire.wireId) case final core?) {
              cores.add(
                '${resolver.fullDesignation(core.cable)} / ${core.core.name}',
              );
            }
          }
          yield _row(
            'branch:${b.id}',
            const [],
            [
              h.name,
              b.name,
              '${view.lengthOf(b)}',
              _text(
                b.useRoute && view.routeLength(b) != null
                    ? Msg.harnessFromRoute
                    : Msg.harnessManual,
              ),
              pins.map((p) => p.address).join(', '),
              cores.join(', '),
              problem == null ? '' : _text(problem),
            ],
            amounts: [
              _Amount.units(
                ReportField.branchLength,
                view.lengthOf(b),
                QuantityUnit.metre,
              ),
            ],
          );
        } else if (kind == BomReportKind.harnessParts) {
          for (final p in b.parts) {
            final quantity = p.quantity(view.lengthOf(b));
            yield _row(
              'accessory/${b.id}/${p.kind.name}/${p.wireId ?? ''}',
              const [],
              [
                h.name,
                b.name,
                _text(p.kind.label),
                pins
                    .where((pin) => pin.wire.wireId == p.wireId)
                    .map((pin) => pin.address)
                    .join(', '),
                _article(resolver.articles[p.articleId]),
                _quantityCell(quantity.amount, language),
                quantity.unit == QuantityUnit.metre ? 'm' : _text(Msg.pcs),
              ],
              amounts: [_Amount.quantity(quantity)],
            );
          }
        }
        yield null;
      }
      if (kind == BomReportKind.harnesses) {
        yield _row(
          'harness:${h.id}',
          view.cables.keys,
          [
            h.name,
            '${view.runs.length}',
            '${view.lengthMm}',
            '${view.wireLengthMm}',
            '${view.coreLengthMm}',
            view.cableLengthMm?.toString() ?? _text(Msg.unspecified),
            problems.join(' '),
          ],
          amounts: [
            _Amount.units(
              ReportField.harnessCount,
              view.runs.length,
              QuantityUnit.piece,
            ),
            _Amount.units(
              ReportField.sumBranches,
              view.lengthMm,
              QuantityUnit.metre,
            ),
            _Amount.units(
              ReportField.wireMm,
              view.wireLengthMm,
              QuantityUnit.metre,
            ),
            _Amount.units(
              ReportField.coreMm,
              view.coreLengthMm,
              QuantityUnit.metre,
            ),
            _Amount.units(
              ReportField.cableMm,
              view.cableLengthMm,
              QuantityUnit.metre,
            ),
          ],
        );
      }
    }
  }

  Iterable<ReportRow?> _cables(bool cores) sync* {
    final byWire = <String, WiringConnection>{};
    if (cores) {
      for (final row in reports.connections) {
        for (final section in row.sections) {
          byWire[section.step.wire.id] = row;
        }
        yield null;
      }
    }
    final cables = <Component>[];
    final labels = <String, String>{};
    for (final c in project.components) {
      if (c.cable != null) {
        cables.add(c);
        labels[c.id] = resolver.fullDesignation(c);
      }
      yield null;
    }
    yield* _sortRows(cables, (a, b) => _compareComponents(labels, a, b));
    String target(CableEnd end) =>
        end.componentId == null
            ? end.externalTarget ?? ''
            : resolver.fullDesignation(resolver.components[end.componentId]!);
    String gland(CableEnd end) {
      final c = resolver.components[end.glandComponentId];
      if (c == null) return '';
      final label = resolver.fullDesignation(c);
      return '${label.isEmpty ? c.id : label} / ${end.glandHole}';
    }

    for (final c in cables) {
      final spec = c.cable!;
      final name = labels[c.id]!;
      if (!cores) {
        final used = spec.rows.where((row) => row.connection != null).length;
        yield _row(
          'cable:${c.id}',
          [c.id],
          [
            name,
            spec.type,
            spec.coreCount.toString(),
            used.toString(),
            _quantityCell(c.quantity.amount, language),
            target(spec.from),
            target(spec.to),
            gland(spec.from),
            gland(spec.to),
            _text(spec.shield?.termination.label ?? Msg.shieldNone),
          ],
          amounts: [
            _Amount.units(
              ReportField.cores,
              spec.coreCount,
              QuantityUnit.piece,
            ),
            _Amount.units(ReportField.assigned, used, QuantityUnit.piece),
            _Amount.units(
              ReportField.cableLength,
              c.quantity.baseUnits,
              c.quantity.unit,
            ),
          ],
        );
        continue;
      }
      for (var i = 0; i < spec.coreCount; i++) {
        final core = spec.cores?.rows[i];
        final row = byWire[core?.connection?.wireId];
        final reverse = row != null && row.from?.ref != core?.connection?.from;
        yield _row(
          'core:${c.id}:${core?.id ?? i + 1}',
          [
            c.id,
            if (row != null) ...row.ends.map((e) => e.point.node.componentId),
          ],
          [
            name,
            core?.name ?? '${i + 1}',
            if (row == null) ...[
              _cell(_WiringValue.free),
              '',
              '',
              '',
              '',
              '',
            ] else ...[
              _address(reverse ? row.to : row.from),
              _address(reverse ? row.from : row.to),
              _sheets(row.target.sheets),
              _property(row.sectionSizes),
              _property(row.colours),
              _property(row.classes),
            ],
            if (project.wireNumbers != null) row?.binding?.number ?? '',
          ],
        );
      }
    }
  }

  String _length(WiringConnection wire) {
    String mm(double length) =>
        Languages.decimal(length.toStringAsFixed(1), language);
    if (routing.routes[wire.id] case final route?) return mm(route.lengthMm);
    final estimate = wire.diagramLengthMm;
    return estimate == null ? '' : _text(Msg.reportEstimate(mm(estimate)));
  }

  Iterable<ReportRow> _wiring() sync* {
    for (final row in reports.connections) {
      final origin =
          row.drawn
              ? row.automatic
                  ? _WiringValue.mixed
                  : _WiringValue.drawn
              : _WiringValue.automatic;
      yield _row(
        row.expanded ? 'pole:${row.id}' : 'wire:${row.id}',
        row.ends.map((e) => e.point.node.componentId),
        [
          _address(row.from),
          _address(row.to),
          _sheets(row.target.sheets),
          _potential(row.potential),
          _property(row.sectionSizes),
          _property(row.colours),
          _property(row.classes),
          _cell(origin),
          if (project.wireNumbers != null) ...[
            row.binding?.number ?? '',
            if (row.binding case final b?)
              _text(b.fixed ? Msg.reportNumberFixed : Msg.reportNumberAssigned)
            else
              '',
          ],
          _length(row),
          if (reports.hasGroupedWires)
            switch (row.diagramLengthMm) {
              final length? => Languages.decimal(
                length.toStringAsFixed(2),
                language,
              ),
              null => '',
            },
        ],
      );
    }
  }

  String _targets(List<WiringEnd> ends) => ends
      .map(
        (e) => [
          _address(e.opposite),
          if (e.connection.binding case final b?) '(${b.number})',
        ].join(' '),
      )
      .join(', ');

  String _side(WiringContact contact) => switch (contact.state) {
    WiringContactState.connected => _targets(contact.ends),
    WiringContactState.free => _cell(_WiringValue.free),
    WiringContactState.undetermined => _text(Msg.reportSideUnknown),
  };

  String _pin(WiringContact contact) {
    final kind =
        contact.component.terminal == null ? Msg.reportPin : Msg.reportTerminal;
    return '${_text(kind)} ${_address(contact.pinEnds.first.point)} → ${_targets(contact.pinEnds)}';
  }

  String _contacts(List<WiringContact> contacts) => [
    for (final c in contacts)
      if (c.label.isNotEmpty) '${c.label} → ${_side(c)}',
    if (contacts.isNotEmpty && contacts.first.pinEnds.isNotEmpty)
      _pin(contacts.first),
  ].join('\n');

  String _bridge(WiringBridge bridge) {
    final kind = switch (bridge.kind) {
      BridgeKind.plugIn => Msg.reportBridgePlug,
      BridgeKind.saddle => Msg.reportBridgeSaddle,
      BridgeKind.wire => Msg.reportBridgeWire,
      BridgeKind.busbar => Msg.reportBusbar,
    };
    return '${_text(kind)} ${bridge.chain} → ${bridge.designation}';
  }

  Iterable<ReportRow> _terminals() sync* {
    for (final t in reports.terminals) {
      final status = [
        if (t.body.assignment.installedReserve) _cell(_WiringValue.reserve),
        if (t.contacts.every((c) => !c.placed)) _cell(_WiringValue.unplaced),
        if (t.protective) _cell(_WiringValue.protective),
        if (t.incompatible) _cell(_WiringValue.incompatible),
      ];
      yield _row(
        'terminal:${t.tier.node.id}',
        [t.body.id],
        [
          t.designation,
          '${t.position}',
          '${t.tier.function.level}',
          _contacts(t.contacts),
          t.bridges.map(_bridge).join('\n'),
          _potential(t.potential),
          status.join(' · '),
          _article(t.body.article),
        ],
      );
    }
    for (final p in reports.pins) {
      final c = p.connector.component;
      final other = p.counterpart;
      final mate = p.mate;
      final status = [
        _cell(_WiringValue.pin),
        if (p.contacts.every((c) => !c.placed)) _cell(_WiringValue.unplaced),
        if (p.protective) _cell(_WiringValue.protective),
        if (p.incompatible) _cell(_WiringValue.incompatible),
      ];
      yield _row(
        'pin:${p.pin.terminal.id}',
        [c.id],
        [
          reports.pinAddress(p.pin.terminal),
          '${p.position}',
          '',
          _contacts(p.contacts),
          if (other == null)
            ''
          else if (mate == null)
            _cell(_WiringValue.missingPin)
          else
            reports.pinAddress(mate.terminal),
          _potential(p.potential),
          status.join(' · '),
          _article(resolver.articles[c.articleId]),
        ],
      );
    }
  }

  Iterable<ReportRow> _points() sync* {
    for (final point in reports.contacts) {
      yield _row(
        'contact:${point.terminalId.length}:${point.terminalId}:${point.portId}',
        [point.component.id],
        [
          point.address,
          point.signal,
          [_side(point), if (point.pinEnds.isNotEmpty) _pin(point)].join('\n'),
          _potential(point.potential),
          _sheets(point.placements.map((o) => o.sheet)),
        ],
      );
    }
  }

  Iterable<ReportRow?> _potentials() sync* {
    for (final net in reports.nets) {
      final addresses = <String>{};
      final components = <String>{};
      final sheets = <Sheet>{};
      var work = 0;
      void include(String? id) {
        if (id != null && resolver.components[id]?.auxiliaryOnly == false) {
          components.add(id);
        }
      }

      for (final connection in net.connections) {
        sheets.addAll(connection.target.sheets);
        for (final end in connection.ends) {
          addresses.add(_address(end.point));
          include(end.point.node.componentId);
        }
        if (++work % 64 == 0) yield null;
      }
      for (final c in net.linkedContacts) {
        addresses.add(c.address);
        include(c.component.id);
        sheets.addAll(c.placements.map((o) => o.sheet));
        if (++work % 64 == 0) yield null;
      }
      final p = net.potential;
      final sources = [
        if (p != null) p.source,
        if (p?.conflict case final other?) other,
      ];
      yield ReportRow._(
        sourceKey: 'net:${net.netId}',
        componentIds: components.toList(),
        cells: [
          _potential(p),
          sources.map((s) => s.scope).toSet().join(' / '),
          _sheets(sources.map((s) => resolver.sheets[s.sheetId]!)),
          addresses.join(', '),
          _sheets(sheets),
        ],
      );
    }
  }

  Iterable<ReportRow> _labels() sync* {
    for (final row in reports.markings()) {
      final label = row.number ?? row.text;
      if (label == null || label.isEmpty) continue;
      final type = switch (row.kind) {
        MarkingKind.device => Msg.reportDevice,
        MarkingKind.strip => Msg.reportStrip,
        MarkingKind.terminal => Msg.reportTerminal,
        MarkingKind.wireEnd => Msg.reportWireEnd,
        MarkingKind.cable => Msg.reportCable,
      };
      final part = row.source;
      final end = row.end;
      final tier = row.tier;
      final source =
          end != null
              ? _address(end.point)
              : tier != null
              ? resolver.addresses.terminal(tier.node.id)
              : part?.component.description ?? '';
      yield _row(
        'label:${row.kind.name}:${end?.key ?? ''}:${row.sourceId}',
        [part?.component.id],
        [
          _text(type),
          label,
          source,
          if (end != null)
            fullPageDesignation(end.section.sheet)
          else if (tier != null)
            _sheets(tier.occurrences.map((o) => o.sheet))
          else if (part != null)
            _sheets(
              part.occurrences
                  .map((o) => resolver.sheets[o.sheetId]!)
                  .where(project.analyses),
            )
          else
            '',
          resolver.layouts[part?.layoutId]?.name ?? '',
        ],
      );
    }
  }

  Iterable<ReportRow?> _sortRows<T>(List<T> rows, Comparator<T> compare) sync* {
    for (final _ in sortInSteps(rows, compare)) {
      yield null;
    }
  }

  Iterable<ReportRow?> _materials() sync* {
    final materials = <Component>[];
    final labels = <String, String>{};
    for (final c in _billItems(project)) {
      if (c.kind == ComponentKind.material) {
        materials.add(c);
        labels[c.id] = resolver.fullDesignation(c);
      }
      yield null;
    }
    yield* _sortRows(materials, (a, b) => _compareComponents(labels, a, b));

    String? target(CableEnd? end) {
      if (end == null) return null;
      final c = resolver.components[end.componentId];
      return c == null
          ? end.externalTarget
          : labels[c.id] ??= resolver.fullDesignation(c);
    }

    String unit(QuantityUnit unit) =>
        unit == QuantityUnit.piece ? _text(Msg.pcs) : 'm';
    for (final c in materials) {
      final cable = c.cable;
      yield _row(
        'material:${c.id}',
        [c.id],
        [
          [labels[c.id]!, c.description].where((s) => s.isNotEmpty).join(' · '),
          _article(resolver.articles[c.articleId]),
          _text(
            c.usage == ComponentUsage.installed ? Msg.installed : Msg.spare,
          ),
          _quantityCell(c.quantity.amount, language),
          unit(c.quantity.unit),
          cable?.type ?? '',
          cable?.coreCount.toString() ?? '',
          target(cable?.from) ?? '',
          target(cable?.to) ?? '',
        ],
        amounts: [_Amount.quantity(c.quantity)],
      );
    }
    final parts = <ArticleRequirement>[];
    for (final part in ArticleRelations(project).requirementSteps(
      _billItems(project).where((c) => c.usage == ComponentUsage.installed),
    )) {
      if (part != null) parts.add(part);
      yield null;
    }
    yield* _sortRows(parts, _compareRequirements);
    for (final part in parts) {
      final role =
          part.role == ArticlePartRole.requiredAccessory
              ? Msg.partRequiredAccessory
              : Msg.partAssemblyMember;
      final pieces = part.knownPieces.toString();
      yield _row(
        'part:${part.article.id}:${part.role.name}',
        const [],
        [
          '',
          _article(part.article),
          _text(role),
          part.incomplete
              ? _partial(
                part.knownPieces == BigInt.zero ? null : pieces,
                language,
                false,
              )
              : pieces,
          unit(QuantityUnit.piece),
          '',
          '',
          '',
          '',
        ],
        amounts: [_Amount.part(part, material: true)],
      );
    }
  }
}

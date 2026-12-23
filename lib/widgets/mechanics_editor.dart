// SPDX-License-Identifier: GPL-3.0-or-later
part of 'cabinet_editor.dart';

Future<void> showCabinetMechanics(
  BuildContext context,
  EditorController app, {
  bool breakdown = false,
}) {
  final layout = app.activeLayout;
  if (layout == null) {
    app.reportLocalized(() => l10n.configureAMountingViewOnACabinet);
    return Future.value();
  }
  final snapshot = _Snapshot(app, layout);
  return showDialog<void>(
    context: context,
    builder: (_) => _MechanicsEditor(snapshot, breakdown),
  );
}

Future<bool?> _keepOpenings(BuildContext context, String question) =>
    showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: Text(l10n.removeMechanic),
            content: Text(question),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(l10n.cancel),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l10n.removeOpenings),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l10n.keepOpenings),
              ),
            ],
          ),
    );

enum _Detail {
  round,
  cutout,
  bar,
  duct,
  measure;

  String get label => switch (this) {
    round => l10n.mechanicalHole,
    cutout => l10n.mechanicalSlot,
    bar => l10n.mechanicalBar,
    duct => Msg.cableDuct.render(),
    measure => l10n.mechanicalMeasure,
  };
}

class _MechanicsEditor extends StatefulWidget {
  const _MechanicsEditor(this.source, this.breakdown);
  final bool breakdown;
  final _Snapshot source;
  @override
  State<_MechanicsEditor> createState() => _MechanicsEditorState();
}

String _coordinate(Vec2 point) => 'X ${_mm(point.x)} · Y ${_mm(point.y)}';
String _quantity(double? value, String unit) =>
    '${value == null ? '?' : _mm(value)} $unit';

class _MechanicsEditorState extends _Form<_MechanicsEditor> {
  late final _target = widget.breakdown ? revealDialogSection() : null;
  @override
  _Snapshot get source => widget.source;
  late MountingLayout draft = source.layout;
  late final railStock =
      CabinetAnalysis.cutLengths(source.guard.project).keys.toSet();

  MountingLayout replace(Object? old, Object? next) {
    List<T> update<T>(List<T> items) => [
      for (final item in items)
        if (item != old) item else if (next is T) next,
      if (old == null && next is T) next,
    ];
    return draft.copyWith(
      openings: update(draft.openings),
      busbars: update(draft.busbars),
      ducts: update(draft.ducts),
      measures: update(draft.measures),
    );
  }

  void check(MountingLayout next) =>
      requireValidProject(source.withLayout(next));
  void stage(MountingLayout next) {
    check(next);
    setState(() {
      draft = next;
      error = null;
    });
  }

  Future<void> remove(Object item) async {
    var next = replace(item, null);
    if (item is Busbar && draft.openings.any((h) => h.ownerId == item.id)) {
      final keep = await _keepOpenings(
        context,
        l10n.barOpenings(item.conductor),
      );
      if (!mounted || keep == null) return;
      next = next.copyWith(
        openings: MountingGeometry(draft).withoutOwner(item.id, keep: keep),
      );
    }
    attempt(() => stage(next));
  }

  Future<void> edit(_Detail kind, [Object? old]) async {
    final result = await showDialog<MountingLayout>(
      context: context,
      builder:
          (_) => _DetailEditor(source, draft, kind, old, railStock, (item) {
            final next = replace(old, item);
            check(next);
            return next;
          }),
    );
    if (!mounted || result == null) return;
    attempt(
      () => setState(() {
        draft = result;
        error = null;
      }),
    );
  }

  void save() {
    if (identical(draft, source.layout)) {
      Navigator.pop(context);
      return;
    }
    commit(
      source.app.executeEdit(
        [UpdateMountingLayout(draft)],
        () => l10n.mechanicsSaved,
        expectedRevision: source.guard.project.revision,
      ),
    );
  }

  String subtotal(double known, int missing, String unit) {
    final value = _quantity(known, unit);
    return missing == 0 ? value : l10n.cabinetIncomplete(value, '$missing');
  }

  Widget row(
    _Detail kind,
    Object original,
    String index,
    String title,
    String description,
  ) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Text(index),
    title: Text(title),
    subtitle: Text(description),
    onTap: () => edit(kind, original),
    trailing: IconButton(
      tooltip: l10n.removeMechanic,
      icon: const Icon(Icons.delete_outline),
      onPressed: () => remove(original),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final project = source.withLayout(draft);
    final totals = CabinetTotals.forLayout(ProjectResolver(project), draft);
    final enclosure = source.resolver.components[draft.enclosureComponentId];
    final cuts = CabinetAnalysis.barLengths(project);
    final names = {
      for (final l in project.mountingLayouts) l.id: l.name,
      for (final l in project.mountingLayouts) ...{
        for (final r in l.rails) r.id: r.name,
        for (final b in l.busbars) b.id: b.conductor,
        for (final d in l.ducts) d.id: d.name,
        for (final item in l.placements)
          item.id: source.label(source.resolver.components[item.componentId]!),
      },
    };
    final details = <Object>[
      ...MountingGeometry(draft).holes,
      ...draft.busbars,
      ...draft.measures,
    ];
    Widget detail(Object item, int index) {
      switch (item) {
        case DrillingPoint h:
          final kind = h.round ? _Detail.round : _Detail.cutout;
          final size =
              h.round
                  ? 'Ø${_mm(h.widthMm)}'
                  : '${_mm(h.widthMm)} × ${_mm(h.heightMm)}';
          return row(
            kind,
            h.opening,
            'H${index + 1}',
            '${kind.label} · $size mm',
            [
              _coordinate(Vec2(h.centerMm.x, h.fromBottomMm)),
              if (names[h.opening.ownerId] case final owner?) owner,
            ].join(' · '),
          );
        case Busbar b:
          final id = b.materialComponentId;
          final use = BusbarUse(b, cuts, source.resolver);
          return row(
            _Detail.bar,
            b,
            'B${index - draft.openings.length + 1}',
            '${l10n.mechanicalBar} · ${b.conductor}',
            [
              '${_coordinate(b.startMm)} · ${_mm(b.lengthMm)} × ${_mm(b.widthMm)} × ${_quantity(b.thicknessMm, "mm")}',
              if (id == null)
                Msg.barStockMissing(b.conductor).render()
              else
                l10n.barStockTotal(
                  _mm(use.requiredStockMm),
                  use.stockMm == null ? '?' : _mm(use.stockMm),
                ),
            ].join('\n'),
          );
        case MountingMeasure m:
          return row(
            _Detail.measure,
            m,
            'M${index - draft.openings.length - draft.busbars.length + 1}',
            '${l10n.mechanicalMeasure} · ${_mm(m.lengthMm)} mm',
            '${_coordinate(m.fromMm)} – ${_coordinate(m.toMm)}',
          );
        default:
          throw ArgumentError.value(item);
      }
    }

    return editorDialog(
      context,
      title: l10n.cabinetMechanics,
      error: error,
      errorKey: errorKey,
      save: () => attempt(save),
      children: [
        Text(
          enclosure == null
              ? l10n.surfaceTotal(draft.name)
              : l10n.cabinetTotal(source.label(enclosure)),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(
          '${l10n.cabinetMassTotal} · ${subtotal(totals.knownMassKg, totals.missingMass.length, "kg")}',
        ),
        Text(
          '${l10n.cabinetHeatTotal} · ${subtotal(totals.knownLossWatts, totals.missingLoss.length, "W")}',
        ),
        ExpansionTile(
          key: _target,
          initiallyExpanded: widget.breakdown,
          tilePadding: EdgeInsets.zero,
          title: Text(l10n.cabinetBreakdown),
          children: [
            Text(l10n.cabinetScope),
            if (totals.items.isNotEmpty)
              SizedBox(
                height: 230,
                child: ListView.builder(
                  itemCount: totals.items.length,
                  itemBuilder: (context, index) {
                    final item = totals.items[index];
                    final part = source.resolver.components[item.componentId];
                    final label = names[item.id];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        [
                          if (item.kind != CabinetItemKind.enclosure)
                            names[item.layoutId]!,
                          if (label != null) label,
                          if (part != null &&
                              item.kind != CabinetItemKind.device)
                            source.label(part),
                        ].join(' · '),
                      ),
                      subtitle: Text(
                        [
                          if (item.lengthMm != null)
                            _quantity(item.lengthMm, 'mm'),
                          if (item.massIncludedInId case final parent?)
                            l10n.massIncludedIn(
                              source.label(source.resolver.components[parent]!),
                            )
                          else
                            item.massKg == null
                                ? l10n.massUnknown
                                : _quantity(item.massKg, 'kg'),
                          if (item.heatSource) _quantity(item.lossWatts, 'W'),
                        ].join(' · '),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final k in _Detail.values)
              OutlinedButton.icon(
                onPressed: () => edit(k),
                icon: const Icon(Icons.add),
                label: Text(k.label),
              ),
          ],
        ),
        if (draft.ducts.isNotEmpty ||
            draft.placements.isNotEmpty &&
                project.pages.any((s) => s.type == SheetType.multiLine))
          _WiringSummary(
            key: ObjectKey(draft),
            source: source,
            draft: draft,
            row:
                (fill, index) => row(
                  _Detail.duct,
                  fill.item.duct,
                  'D${index + 1}',
                  fill.label(Languages.current),
                  [
                    '${_coordinate(fill.item.duct.startMm)} · ${_mm(fill.item.duct.lengthMm)} × ${_mm(fill.item.widthMm)} × ${_quantity(fill.item.depthMm, "mm")}',
                    '${_mm(fill.usedMm2)} / ${_quantity(fill.item.areaMm2, "mm²")} · ${l10n.ductLimit} ${_mm(fill.item.duct.limitPercent)}',
                  ].join('\n'),
                ),
          ),
        if (draft.openings.isNotEmpty) Text(l10n.machiningOrigin),
        if (draft.measures.isNotEmpty || draft.busbars.isNotEmpty)
          Text(l10n.cutsOrigin),
        if (details.isNotEmpty)
          SizedBox(
            height: 272,
            child: ListView.builder(
              itemCount: details.length,
              itemBuilder: (context, index) => detail(details[index], index),
            ),
          ),
      ],
    );
  }
}

class _DetailEditor extends StatefulWidget {
  const _DetailEditor(
    this.source,
    this.layout,
    this.kind,
    this.original,
    this.railStock,
    this.check,
  );
  final _Snapshot source;
  final MountingLayout layout;
  final _Detail kind;
  final Object? original;
  final Set<String> railStock;
  final MountingLayout Function(Object) check;
  @override
  State<_DetailEditor> createState() => _DetailEditorState();
}

class _DetailEditorState extends _Form<_DetailEditor> {
  @override
  _Snapshot get source => widget.source;
  _Detail get kind => widget.kind;
  MountingOpening? get opening =>
      widget.original is MountingOpening
          ? widget.original as MountingOpening
          : null;
  Busbar? get bar =>
      widget.original is Busbar ? widget.original as Busbar : null;
  MountingMeasure? get measure =>
      widget.original is MountingMeasure
          ? widget.original as MountingMeasure
          : null;
  CableDuct? get duct =>
      widget.original is CableDuct ? widget.original as CableDuct : null;
  late final id =
      opening?.id ?? bar?.id ?? duct?.id ?? measure?.id ?? newId(kind.name);
  late String? owner = opening?.ownerId,
      material = bar?.materialComponentId ?? duct?.materialComponentId;
  late RailAxis axis = bar?.axis ?? duct?.axis ?? RailAxis.horizontal;
  late MeasureAxis direction = measure?.axis ?? MeasureAxis.aligned;

  MountingOpening draftOpening() => MountingOpening(
    id: id,
    centerMm: Vec2(number('x'), number('y')),
    ownerId: owner,
    widthMm: number('width'),
    heightMm: kind == _Detail.round ? null : number('height'),
    clearanceMm: optional('gap'),
  );

  void save() {
    final point = Vec2(number('x'), number('y'));
    final item = switch (kind) {
      _Detail.round || _Detail.cutout => draftOpening(),
      _Detail.duct => CableDuct(
        id: id,
        name: itemName,
        startMm: point,
        axis: axis,
        lengthMm: number('length'),
        limitPercent: number('limit'),
        materialComponentId:
            material ?? (throw const EcadException(Msg.ductMaterial)),
      ),
      _Detail.bar => Busbar(
        id: id,
        conductor: itemName,
        startMm: point,
        axis: axis,
        lengthMm: number('length'),
        widthMm: number('width'),
        thicknessMm: optional('depth'),
        clearanceMm: optional('gap'),
        lossWatts: optional('loss'),
        materialComponentId: material,
      ),
      _Detail.measure => MountingMeasure(
        id: id,
        fromMm: point,
        toMm: Vec2(number('x2'), number('y2')),
        axis: direction,
        offsetMm: number('offset'),
      ),
    };
    Navigator.pop(context, widget.check(item));
  }

  Widget pair(
    String first,
    String labelA,
    double? a,
    String second,
    String labelB,
    double? b,
  ) => Row(
    children: [
      Expanded(child: field(first, labelA, a)),
      const SizedBox(width: 16),
      Expanded(child: field(second, labelB, b)),
    ],
  );

  Widget directionField<T extends Enum>(
    String label,
    T selected,
    Map<T, String> values,
    void Function(T) onChange,
  ) => DropdownButtonFormField<T>(
    initialValue: selected,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final e in values.entries)
        DropdownMenuItem(value: e.key, child: Text(e.value)),
    ],
    onChanged: (v) => onChange(v!),
  );

  List<Widget> machining() {
    final layout = widget.layout;
    final options = {
      '': layout.name,
      for (final p in layout.placements)
        p.id: source.label(source.resolver.components[p.componentId]!),
      for (final r in layout.rails) r.id: r.name,
      for (final b in layout.busbars)
        b.id: '${b.conductor} · ${_coordinate(b.startMm)}',
    };
    return [
      DropdownButtonFormField<String>(
        key: ValueKey(owner),
        initialValue: owner ?? '',
        isExpanded: true,
        itemHeight: null,
        decoration: InputDecoration(labelText: l10n.holeOwner),
        items: [
          for (final e in options.entries)
            DropdownMenuItem(
              value: e.key,
              child: Text(
                e.value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (v) => setState(() => owner = optionalText(v!)),
      ),
      Text(owner == null ? l10n.mountingOrigin : l10n.holeLocalOrigin),
      pair(
        'x',
        l10n.holeCentreX,
        opening?.centerMm.x,
        'y',
        l10n.holeCentreY,
        opening?.centerMm.y,
      ),
      if (kind == _Detail.round)
        field('width', l10n.holeSize, opening?.widthMm)
      else
        pair(
          'width',
          l10n.widthMm,
          opening?.widthMm,
          'height',
          l10n.heightMm,
          opening?.heightMm,
        ),
      field('gap', l10n.mechanicalGap, opening?.clearanceMm),
      if (owner != null)
        TextButton(
          onPressed:
              () => attempt(() {
                final hole =
                    MountingGeometry(
                      layout,
                    ).resolve(draftOpening())!.onSurface();
                setState(() {
                  owner = null;
                  fields['x']!.text = decimal(hole.centerMm.x);
                  fields['y']!.text = decimal(hole.centerMm.y);
                  fields['width']!.text = decimal(hole.widthMm);
                  fields['height']?.text = decimal(hole.heightMm);
                });
              }),
          child: Text(l10n.holeDetach),
        ),
    ];
  }

  List<Widget> busbar() => [
    nameField(l10n.barConductor, bar?.conductor),
    Text(l10n.barHint),
    Text(l10n.mountingOrigin),
    directionField(l10n.barAxis, axis, {
      RailAxis.horizontal: l10n.cabinetRailHorizontal,
      RailAxis.vertical: l10n.cabinetRailVertical,
    }, (v) => axis = v),
    pair(
      'x',
      l10n.cabinetRailStartX,
      bar?.startMm.x,
      'y',
      l10n.cabinetRailStartY,
      bar?.startMm.y,
    ),
    pair(
      'length',
      l10n.cabinetLength,
      bar?.lengthMm,
      'width',
      l10n.widthMm,
      bar?.widthMm,
    ),
    pair(
      'depth',
      l10n.barDepth,
      bar?.thicknessMm,
      'gap',
      l10n.mechanicalGap,
      bar?.clearanceMm,
    ),
    choosePart(
      l10n.barMaterial,
      material,
      (c) => c.canBeRailStock && !widget.railStock.contains(c.id),
      (v) => material = v,
    ),
    field('loss', l10n.cabinetLoss, bar?.lossWatts),
    Text(l10n.cabinetLossHint),
  ];
  List<Widget> ductFields() => [
    nameField(l10n.ductName, duct?.name),
    choosePart(
      l10n.ductStock,
      material,
      (c) =>
          c.canBeRailStock &&
          source.resolver.articles[c.articleId]?.ductAreaMm2 != null,
      (v) => material = v,
      required: true,
    ),
    Text(l10n.ductStockHint),
    Text(l10n.mountingOrigin),
    directionField(l10n.ductAxis, axis, {
      RailAxis.horizontal: l10n.cabinetRailHorizontal,
      RailAxis.vertical: l10n.cabinetRailVertical,
    }, (v) => axis = v),
    pair(
      'x',
      l10n.cabinetRailStartX,
      duct?.startMm.x,
      'y',
      l10n.cabinetRailStartY,
      duct?.startMm.y,
    ),
    pair(
      'length',
      l10n.cabinetLength,
      duct?.lengthMm,
      'limit',
      l10n.ductLimit,
      duct?.limitPercent ?? 50,
    ),
    Text(l10n.ductRoutingHint),
  ];
  List<Widget> dimensionFields() => [
    Text(l10n.mountingOrigin),
    directionField(l10n.spanAxis, direction, {
      MeasureAxis.horizontal: l10n.cabinetRailHorizontal,
      MeasureAxis.vertical: l10n.cabinetRailVertical,
      MeasureAxis.aligned: l10n.spanAligned,
    }, (v) => direction = v),
    pair(
      'x',
      l10n.spanFromX,
      measure?.fromMm.x,
      'y',
      l10n.spanFromY,
      measure?.fromMm.y,
    ),
    pair(
      'x2',
      l10n.spanToX,
      measure?.toMm.x,
      'y2',
      l10n.spanToY,
      measure?.toMm.y,
    ),
    field('offset', l10n.spanOffset, measure?.offsetMm ?? 0),
    Text(l10n.spanHint),
  ];
  @override
  Widget build(BuildContext context) => editorDialog(
    context,
    title: kind.label,
    error: error,
    errorKey: errorKey,
    save: () => attempt(save),
    children: switch (kind) {
      _Detail.round || _Detail.cutout => machining(),
      _Detail.bar => busbar(),
      _Detail.duct => ductFields(),
      _Detail.measure => dimensionFields(),
    },
  );
}

class _WiringSummary extends StatefulWidget {
  const _WiringSummary({
    super.key,
    required this.source,
    required this.draft,
    required this.row,
  });
  final _Snapshot source;
  final MountingLayout draft;
  final Widget Function(DuctFill, int) row;

  @override
  State<_WiringSummary> createState() => _WiringSummaryState();
}

class _WiringSummaryState extends State<_WiringSummary> {
  late final result = calculate();
  Future<CabinetRouting?> calculate() async {
    final s = widget.source;
    final project =
        identical(widget.draft, s.layout)
            ? s.guard.project
            : s.withLayout(widget.draft);
    final routing = CabinetRouting(project);
    final timer = Stopwatch()..start();
    for (final _ in routing.prepare()) {
      if (timer.elapsedMilliseconds < 6) continue;
      await Future<void>.delayed(Duration.zero);
      if (!mounted || !s.guard.current) return null;
      timer.reset();
    }
    return routing;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<CabinetRouting?>(
    future: result,
    builder: (context, snapshot) {
      if (snapshot.hasError) return Text(errorText(snapshot.error!));
      final routing = snapshot.data;
      if (routing == null) {
        return snapshot.connectionState == ConnectionState.done
            ? Text(l10n.originalMountingViewIsNoLongerOpen)
            : const LinearProgressIndicator();
      }
      final layout = widget.draft;
      final routes = routing.forLayout(layout.id);
      final warnings =
          routing.diagnostics.where((d) => d.layoutId == layout.id).toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (layout.ducts.isNotEmpty)
            SizedBox(
              height: layout.ducts.length == 1 ? 124 : 240,
              child: ListView.builder(
                itemCount: layout.ducts.length,
                itemBuilder:
                    (context, i) =>
                        widget.row(routing.fills[layout.ducts[i].id]!, i),
              ),
            ),
          if (warnings.isNotEmpty || routes.isNotEmpty)
            ExpansionTile(
              title: Text(Msg.cabinetWiring.render()),
              subtitle: warnings.isEmpty ? null : Text(warnings.first.message),
              tilePadding: EdgeInsets.zero,
              children: [
                Text(l10n.ductRoutingHint),
                SizedBox(
                  height: 204,
                  child: ListView.builder(
                    itemCount: routes.length + warnings.length,
                    itemBuilder: (context, i) {
                      if (i < warnings.length) {
                        return ListTile(title: Text(warnings[i].message));
                      }
                      final r = routes[i - warnings.length];
                      final row = r.connection;
                      return ListTile(
                        title: Text('${row.from!.text} – ${row.to!.text}'),
                        subtitle: Text(
                          [
                            if (r.owner case final owner?)
                              '${widget.source.label(owner.cable)} · ${owner.core.name}',
                            for (final leg in r.legs)
                              for (final id in leg.ductIds)
                                routing.fills[id]!.item.duct.name,
                            if (r.loopMm > 0)
                              '${l10n.wireLoop} ${_mm(r.loopMm)}',
                          ].join(' · '),
                        ),
                        trailing: Text(_quantity(r.lengthMm, 'mm')),
                      );
                    },
                  ),
                ),
              ],
            ),
        ],
      );
    },
  );
}

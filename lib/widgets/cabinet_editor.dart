// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'frame_settings_draft.dart';
import 'inventory.dart';
import 'dialog_section.dart';

part 'mechanics_editor.dart';

String _mm(num? v) =>
    v == null
        ? ''
        : decimal(v.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), ''));

class _Snapshot {
  _Snapshot(EditorController app, this.layout)
    : guard = FrameEditGuard(app, sheetId: app.activeSheetId);
  final MountingLayout layout;
  final FrameEditGuard guard;
  EditorController get app => guard.app;
  late final resolver = ProjectResolver(guard.project);
  late final analysis = CabinetAnalysis(resolver, layout);

  void check() {
    if (!guard.current ||
        guard.sheetId != app.activeSheetId ||
        !identical(app.activeLayout, layout)) {
      throw FormatException(l10n.originalMountingViewIsNoLongerOpen);
    }
  }

  String label(Component c) {
    final name = resolver.fullDesignation(c);
    final part = resolver.articles[c.articleId]?.name ?? c.description;
    return [
      if (name.isNotEmpty) name else c.id,
      if (part.isNotEmpty) part,
    ].join(' · ');
  }

  EcadProject withLayout(MountingLayout updated) => guard.project.copyWith(
    mountingLayouts: [
      for (final l in guard.project.mountingLayouts)
        l.id == updated.id ? updated : l,
    ],
  );
}

enum CabinetSection { wiring, rail, zone }

Future<void> showCabinetSetup(
  BuildContext context,
  EditorController app, {
  CabinetSection? section,
}) {
  final layout = app.activeLayout;
  if (layout == null) {
    app.reportLocalized(() => l10n.configureAMountingViewOnACabinet);
    return Future.value();
  }
  final snapshot = _Snapshot(app, layout);
  return showDialog<void>(
    context: context,
    builder: (_) => _CabinetEditor(snapshot, section),
  );
}

Future<void> showMountPlacementDialog(
  BuildContext context,
  EditorController app, {
  Component? component,
  MountingPlacement? placement,
}) {
  final layout = app.activeLayout;
  if (layout == null) {
    app.reportLocalized(() => l10n.configureAMountingViewOnACabinet);
    return Future.value();
  }
  final snapshot = _Snapshot(app, layout);
  if (placement != null && !layout.placements.contains(placement)) {
    app.reportLocalized(() => l10n.originalMountingViewIsNoLongerOpen);
    return Future.value();
  }
  return showDialog<void>(
    context: context,
    builder: (_) => _PlacementEditor(snapshot, component?.id, placement),
  );
}

abstract class _Form<T extends StatefulWidget> extends State<T> {
  final fields = <String, TextEditingController>{};
  final errorKey = GlobalKey();
  String? error;
  _Snapshot get source;

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  TextEditingController input(String key, Object? value) => fields.putIfAbsent(
    key,
    () => TextEditingController(text: value is String ? value : decimal(value)),
  );
  String get itemName => read('name');
  String read(String key) => fields[key]!.text.trim();
  double number(String key) => parseDecimal(read(key));
  double? optional(String key) => read(key).isEmpty ? null : number(key);
  Widget field(String key, String label, Object? value) =>
      formField(label, input(key, value));
  Widget nameField(String label, String? initial) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: field('name', label, initial),
  );

  Widget edges(MountingMargins m) => Column(
    children: [
      Row(
        children: [
          Expanded(child: field('left', l10n.leftLabel, m.left)),
          const SizedBox(width: 16),
          Expanded(child: field('right', l10n.rightLabel, m.right)),
        ],
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(child: field('top', l10n.topLabel, m.top)),
          const SizedBox(width: 16),
          Expanded(child: field('bottom', l10n.bottomLabel, m.bottom)),
        ],
      ),
    ],
  );
  MountingMargins get margins => MountingMargins(
    left: number('left'),
    right: number('right'),
    top: number('top'),
    bottom: number('bottom'),
  );

  void attempt(VoidCallback action) {
    try {
      source.check();
      action();
    } catch (e) {
      if (!mounted) return;
      setState(() => error = errorText(e));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (errorKey.currentContext case final target?) {
          Scrollable.ensureVisible(target, alignment: 1);
        }
      });
    }
  }

  void commit(bool changed) {
    if (!changed) throw FormatException(source.app.status);
    Navigator.pop(context);
  }

  Widget choosePart(
    String title,
    String? id,
    bool Function(Component) eligible,
    void Function(String?) pick, {
    bool required = false,
  }) {
    final part = source.resolver.components[id];
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(part == null ? l10n.unspecified : source.label(part)),
      trailing: const Icon(Icons.expand_more),
      onTap: () async {
        var query = '';
        final choices = source.resolver.components.values.where(eligible);
        final selected = await showDialog<String>(
          context: context,
          builder:
              (ctx) => StatefulBuilder(
                builder: (ctx, refresh) {
                  final results =
                      choices
                          .where(
                            (c) =>
                                query.isEmpty ||
                                foldForSearch(
                                  '${source.label(c)} ${c.id}',
                                ).contains(query),
                          )
                          .toList();
                  return AlertDialog(
                    title: Text(title),
                    content: SizedBox(
                      width: 460,
                      height: 360,
                      child: Column(
                        children: [
                          TextField(
                            autofocus: true,
                            decoration: InputDecoration(
                              labelText: l10n.search,
                              prefixIcon: const Icon(Icons.search),
                            ),
                            onChanged:
                                (v) => refresh(
                                  () => query = foldForSearch(v.trim()),
                                ),
                          ),
                          Expanded(
                            child:
                                results.isEmpty
                                    ? Center(child: Text(l10n.cabinetNoChoices))
                                    : ListView.builder(
                                      itemCount: results.length,
                                      itemBuilder: (ctx, i) {
                                        final c = results[i];
                                        return ListTile(
                                          title: Text(source.label(c)),
                                          subtitle: Text(c.id),
                                          onTap: () => Navigator.pop(ctx, c.id),
                                        );
                                      },
                                    ),
                          ),
                        ],
                      ),
                    ),
                    actions: [
                      if (!required)
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, ''),
                          child: Text(l10n.clearSelection),
                        ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(l10n.cancel),
                      ),
                    ],
                  );
                },
              ),
        );
        if (mounted && selected != null) {
          setState(() => pick(optionalText(selected)));
        }
      },
    );
  }
}

class _CabinetEditor extends StatefulWidget {
  const _CabinetEditor(this.source, this.section);
  final CabinetSection? section;
  final _Snapshot source;
  @override
  State<_CabinetEditor> createState() => _CabinetEditorState();
}

class _CabinetEditorState extends _Form<_CabinetEditor> {
  late final _target = widget.section == null ? null : revealDialogSection();
  Key? _anchor(CabinetSection section) =>
      widget.section == section ? _target : null;
  @override
  _Snapshot get source => widget.source;
  MountingLayout get original => source.layout;
  late String? plate = original.surfaceComponentId,
      box = original.enclosureComponentId;
  late DoorHinge hinge = original.wiring.hinge;
  late final rails = original.rails.toList();
  late List<MountingOpening> openings = original.openings;
  late final zones = original.keepoutsMm.toList();
  final detached = <String, MountingPlacement>{};
  List<MountingPlacement> get placements => [
    for (final p in original.placements) detached[p.id] ?? p,
  ];
  MountingLayout get geometry => UpdateMountingLayout(
    original.copyWith(
      rails: rails,
      placements: placements,
      keepoutsMm: zones,
      openings: openings,
    ),
    detachRemovedRails: detached.isNotEmpty,
  ).resolve(original);
  late final placed = {
    for (final l in source.guard.project.mountingLayouts)
      for (final p in l.placements) p.componentId,
  };
  bool support(Component c) => c.canBeCabinetPart && !placed.contains(c.id);

  UpdateMountingLayout editCommand({
    List<DinRail>? profiles,
    List<RectUnits>? areas,
  }) => UpdateMountingLayout(
    original.copyWith(
      name: itemName,
      marginsMm: margins,
      usableDepthMm: optional('depth'),
      floorOffsetMm: optional('floor'),
      wiring: CabinetWiring(
        hinge: hinge,
        reserveMm: number('reserve'),
        loopMm: number('loop'),
      ),
      surfaceComponentId: plate,
      enclosureComponentId: box,
      rails: profiles ?? rails,
      placements: placements,
      openings: openings,
      keepoutsMm: areas ?? zones,
    ),
    detachRemovedRails: detached.isNotEmpty,
  );

  void check(UpdateMountingLayout command) =>
      requireValidProject(source.withLayout(command.resolve(original)));

  void save() => commit(
    source.app.executeEdit(
      [editCommand()],
      () => l10n.cabinetSaved,
      expectedRevision: source.guard.project.revision,
    ),
  );

  Future<void> edit([DinRail? rail]) async {
    List<DinRail> replace(DinRail updated) => [
      for (final r in rails)
        if (r == rail) updated else r,
      if (rail == null) updated,
    ];
    final result = await showDialog<DinRail>(
      context: context,
      builder:
          (_) => _RailEditor(
            source,
            rail,
            CabinetAnalysis(source.resolver, geometry),
            (next) => check(editCommand(profiles: replace(next))),
          ),
    );
    if (!mounted || result == null) return;
    final items = replace(result);
    setState(() {
      rails
        ..clear()
        ..addAll(items);
      error = null;
    });
  }

  Future<void> remove(DinRail rail) async {
    final draft = geometry;
    final mountedItems = draft.placements.where((p) => p.railId == rail.id);
    final count = mountedItems.length;
    final occupied = count > 0;
    if (occupied) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder:
            (context) => editorDialog(
              context,
              title: l10n.cabinetRailRemove,
              children: [Text(l10n.cabinetConfirmDetach(rail.name, '$count'))],
              saveLabel: l10n.cabinetDetach,
              save: () => Navigator.pop(context, true),
            ),
      );
      if (!mounted || confirmed != true) return;
    }
    var next = openings;
    if (openings.any((h) => h.ownerId == rail.id)) {
      final keep = await _keepOpenings(context, l10n.railOpenings(rail.name));
      if (!mounted || keep == null) return;
      next = MountingGeometry(draft).withoutOwner(rail.id, keep: keep);
    }
    attempt(
      () => setState(() {
        openings = next;
        for (final p in mountedItems) {
          detached[p.id] = p.copyWith(railId: null);
        }
        rails.remove(rail);
        error = null;
      }),
    );
  }

  Future<void> editZone([int? index]) async {
    List<RectUnits> replace(RectUnits zone) => [
      for (final (i, area) in zones.indexed) i == index ? zone : area,
      if (index == null) zone,
    ];
    final result = await showDialog<RectUnits>(
      context: context,
      builder:
          (_) => _ZoneEditor(
            source,
            index == null ? null : zones[index],
            (zone) => check(editCommand(areas: replace(zone))),
          ),
    );
    if (!mounted || result == null) return;
    final updated = replace(result);
    setState(() {
      zones
        ..clear()
        ..addAll(updated);
      error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final preview = geometry;
    final analysis = CabinetAnalysis(source.resolver, preview);
    final cuts = CabinetAnalysis.cutLengths(source.withLayout(preview));
    final unknown =
        original.placements
            .where((p) => p.requirements.lossWatts == null)
            .length;
    return editorDialog(
      context,
      title: l10n.cabinetSetup,
      error: error,
      errorKey: errorKey,
      save: () => attempt(save),
      children: [
        nameField(l10n.cabinetAreaName, original.name),
        Text(
          l10n.cabinetDimensions(_mm(original.widthMm), _mm(original.heightMm)),
        ),
        choosePart(l10n.cabinetPart, box, support, (id) => box = id),
        choosePart(l10n.cabinetPlate, plate, support, (id) => plate = id),
        field('depth', l10n.cabinetDepth, original.usableDepthMm),
        field('floor', l10n.cabinetFloor, original.floorOffsetMm),
        ExpansionTile(
          key: _anchor(CabinetSection.wiring),
          initiallyExpanded: widget.section == CabinetSection.wiring,
          tilePadding: EdgeInsets.zero,
          title: Text(Msg.cabinetWiring.render()),
          children: [
            field('reserve', l10n.wireReserve, original.wiring.reserveMm),
            DropdownButtonFormField<DoorHinge>(
              initialValue: hinge,
              isExpanded: true,
              items: [
                for (final side in DoorHinge.values)
                  DropdownMenuItem(
                    value: side,
                    child: Text(switch (side) {
                      DoorHinge.none => l10n.fixedPanel,
                      DoorHinge.left => l10n.leftDoor,
                      DoorHinge.right => l10n.rightDoor,
                    }),
                  ),
              ],
              onChanged: (v) => setState(() => hinge = v!),
            ),
            field('loop', l10n.wireLoop, original.wiring.loopMm),
            Text(l10n.hingeHint),
          ],
        ),
        Text(l10n.cabinetMargins),
        edges(original.marginsMm),
        const Divider(),
        OutlinedButton.icon(
          key: _anchor(CabinetSection.rail),
          onPressed: () => edit(),
          icon: const Icon(Icons.add),
          label: Text(l10n.cabinetRailAdd),
        ),
        if (rails.isNotEmpty)
          SizedBox(
            height: rails.length == 1 ? 150 : 260,
            child: ListView.builder(
              itemCount: rails.length,
              itemBuilder: (context, index) {
                final rail = rails[index];
                final space = analysis.space(rail);
                final stock =
                    source.resolver.components[rail.materialComponentId];
                final amount = stock?.quantity.baseUnits;
                final cut = cuts[stock?.id];
                final status = RailStockStatus.compare(cut, amount);
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(rail.name),
                  subtitle: Text(
                    [
                      l10n.cabinetRoom(
                        _mm(space.freeMm),
                        _mm(rail.lengthMm),
                        _mm(space.longestMm),
                      ),
                      if (stock == null)
                        Msg.railStockMissing(rail.name).render()
                      else if (status == RailStockStatus.exact ||
                          status == RailStockStatus.unknown)
                        l10n.cabinetProfileTotal(
                          _mm(cut),
                          amount == null ? l10n.unspecified : _mm(amount),
                        ),
                      if (RailStockStatus.message(cut, amount) case final msg?)
                        msg.render(),
                    ].join('\n'),
                  ),
                  onTap: () => edit(rail),
                  trailing: IconButton(
                    tooltip: l10n.cabinetRailRemove,
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => remove(rail),
                  ),
                );
              },
            ),
          ),
        if (unknown > 0) Text(l10n.cabinetLossUnknown('$unknown')),
        const Divider(),
        OutlinedButton.icon(
          key: _anchor(CabinetSection.zone),
          onPressed: () => editZone(),
          icon: const Icon(Icons.block),
          label: Text(l10n.cabinetZoneAdd),
        ),
        if (zones.isNotEmpty)
          SizedBox(
            height: zones.length == 1 ? 80 : 160,
            child: ListView.builder(
              itemCount: zones.length,
              itemBuilder: (_, index) {
                final zone = zones[index];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    l10n.cabinetZonePosition(
                      _mm(zone.x),
                      _mm(zone.y),
                      _mm(zone.width),
                      _mm(zone.height),
                    ),
                  ),
                  onTap: () => editZone(index),
                  trailing: IconButton(
                    tooltip: l10n.cabinetZoneDelete,
                    onPressed:
                        () => attempt(
                          () => setState(() {
                            zones.removeAt(index);
                            error = null;
                          }),
                        ),
                    icon: const Icon(Icons.delete_outline),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _ZoneEditor extends StatefulWidget {
  const _ZoneEditor(this.source, this.original, this.check);
  final _Snapshot source;
  final RectUnits? original;
  final void Function(RectUnits) check;
  @override
  State<_ZoneEditor> createState() => _ZoneEditorState();
}

class _ZoneEditorState extends _Form<_ZoneEditor> {
  @override
  _Snapshot get source => widget.source;

  void save() {
    final zone = RectUnits(
      x: number('x'),
      y: number('y'),
      width: number('width'),
      height: number('height'),
    );
    widget.check(zone);
    Navigator.pop(context, zone);
  }

  @override
  Widget build(BuildContext context) {
    final old = widget.original;
    return editorDialog(
      context,
      title: old == null ? l10n.cabinetZoneAdd : l10n.cabinetZoneEdit,
      error: error,
      errorKey: errorKey,
      save: () => attempt(save),
      children: [
        Text(l10n.cabinetZoneDescription),
        field('x', l10n.cabinetZoneX, old?.x),
        field('y', l10n.cabinetZoneY, old?.y),
        field('width', l10n.cabinetZoneWidth, old?.width),
        field('height', l10n.cabinetZoneHeight, old?.height),
      ],
    );
  }
}

class _RailEditor extends StatefulWidget {
  const _RailEditor(this.source, this.original, this.analysis, this.check);
  final CabinetAnalysis analysis;
  final _Snapshot source;
  final DinRail? original;
  final void Function(DinRail) check;
  @override
  State<_RailEditor> createState() => _RailEditorState();
}

class _RailEditorState extends _Form<_RailEditor> {
  @override
  _Snapshot get source => widget.source;
  DinRail? get old => widget.original;
  late RailAxis axis = old?.axis ?? RailAxis.horizontal;
  late String? material = old?.materialComponentId;
  late final id = old?.id ?? newId('rail');

  void save() {
    final rail = DinRail(
      id: id,
      name: itemName,
      axis: axis,
      profileType: optionalText(read('profile')),
      startMm: Vec2(number('x'), number('y')),
      lengthMm: number('length'),
      widthMm: number('width'),
      depthMm: optional('depth'),
      reserveStartMm: number('start'),
      reserveEndMm: number('end'),
      materialComponentId: material,
    );
    widget.check(rail);
    Navigator.pop(context, rail);
  }

  @override
  Widget build(BuildContext context) => editorDialog(
    context,
    title: old == null ? l10n.cabinetRailAdd : l10n.cabinetRailEdit,
    error: error,
    errorKey: errorKey,
    save: () => attempt(save),
    children: [
      nameField(l10n.cabinetRailLabel, old?.name),
      DropdownButtonFormField<RailAxis>(
        initialValue: axis,
        decoration: InputDecoration(labelText: l10n.cabinetRailAxis),
        items: [
          DropdownMenuItem(
            value: RailAxis.horizontal,
            child: Text(l10n.cabinetRailHorizontal),
          ),
          DropdownMenuItem(
            value: RailAxis.vertical,
            child: Text(l10n.cabinetRailVertical),
          ),
        ],
        onChanged: (v) => axis = v!,
      ),
      if (old != null &&
          source.layout.placements.any((p) => p.railId == old!.id))
        Text(l10n.cabinetMoveHint),
      field('x', l10n.cabinetRailStartX, old?.startMm.x),
      field('y', l10n.cabinetRailStartY, old?.startMm.y),
      field('length', l10n.cabinetLength, old?.lengthMm),
      field('width', l10n.cabinetWidth, old?.widthMm),
      field('profile', l10n.cabinetRailType, old?.profileType),
      field('depth', l10n.cabinetRise, old?.depthMm),
      field('start', l10n.cabinetRailStart, old?.reserveStartMm ?? 0),
      field('end', l10n.cabinetRailEnd, old?.reserveEndMm ?? 0),
      choosePart(
        l10n.cabinetProfile,
        material,
        (c) => c.canBeRailStock,
        (v) => material = v,
      ),
      Text(l10n.cabinetProfileHint),
      if (old case final rail?) ...[
        Text(l10n.cabinetRailGaps),
        if (widget.analysis.space(rail).spans case final spans
            when spans.isNotEmpty)
          SelectableText(
            spans.map((s) => '${_mm(s.start)}–${_mm(s.end)}').join(' · '),
          )
        else
          Text(l10n.cabinetFull),
      ],
    ],
  );
}

class _PlacementEditor extends StatefulWidget {
  const _PlacementEditor(this.source, this.componentId, this.original);
  final _Snapshot source;
  final String? componentId;
  final MountingPlacement? original;
  @override
  State<_PlacementEditor> createState() => _PlacementEditorState();
}

class _PlacementEditorState extends _Form<_PlacementEditor> {
  @override
  _Snapshot get source => widget.source;
  MountingPlacement? get old => widget.original;
  final proposal = GlobalKey();
  late final initial = old?.requirements ?? const MountingRequirements();
  late final id = old?.id ?? newId('placement');
  late String? part = old?.componentId ?? widget.componentId,
      railId = old?.railId;
  late double rotation = old?.rotation ?? 0;
  late bool sensitive = initial.heatSensitive;
  late CableEntry? entry = initial.entry ?? defaultEntry;
  CableEntry? get defaultEntry =>
      source.resolver.requiresCableEntry(part) ? CableEntry.unknown : null;
  bool proposed = false;

  void change(VoidCallback action) {
    setState(() {
      proposed = false;
      action();
    });
  }

  @override
  Widget field(String key, String label, Object? value) => formField(
    label,
    input(key, value),
    onChanged: (_) {
      if (proposed) setState(() => proposed = false);
    },
  );

  late final unavailable = {
    for (final l in source.guard.project.mountingLayouts) ...[
      ...l.supportIds,
      for (final p in l.placements)
        if (p.id != id) p.componentId,
    ],
  };

  MountingPlacement draft({bool forSuggestion = false}) {
    if (part == null) throw FormatException(l10n.chooseAComponent);
    if (unavailable.contains(part)) {
      throw FormatException(l10n.cabinetAlreadyPlaced);
    }
    final placement = MountingPlacement(
      id: id,
      componentId: part!,
      railId: railId,
      centerMm: forSuggestion ? Vec2.zero : Vec2(number('x'), number('y')),
      rotation: rotation,
      requirements: MountingRequirements(
        clearanceMm: margins,
        frontMm: number('front'),
        lossWatts: optional('loss'),
        railType: optionalText(read('profile')),
        minHeightMm: optional('minHeight'),
        maxHeightMm: optional('maxHeight'),
        heatSensitive: sensitive,
        entry: entry,
      ),
    );
    if (!placement.requirements.validHeight) {
      throw const EcadException(Msg.cabinetHeightInvalid);
    }
    if (!placement.requirements.validType) {
      throw const EcadException(Msg.railTypeInvalid);
    }
    if (!placement.requirements.valid) {
      throw const EcadException(Msg.mountingNeedsInvalid);
    }
    if (source.resolver.mountingBounds(placement) == null) {
      throw const EcadException(Msg.aPlacedComponentRequiresWidthAndHeight);
    }
    return placement;
  }

  void save() {
    final p = draft();
    commit(
      old == null ? source.app.addPlacement(p) : source.app.updatePlacement(p),
    );
  }

  void suggest({bool nearest = false}) {
    final candidate = draft(forSuggestion: true);
    if (candidate.requirements.requiresHeight &&
        source.layout.floorOffsetMm == null) {
      throw const EcadException(Msg.cabinetFloorUnknown);
    }
    final selected = source.analysis.rails[railId];
    if (selected != null && !candidate.requirements.accepts(selected)) {
      throw EcadException(
        selected.profileType == null
            ? Msg.railTypeUnspecified
            : Msg.railTypeMismatch,
      );
    }
    final p = source.analysis.suggest(
      candidate,
      railId: railId,
      near: nearest ? Vec2(number('x'), number('y')) : null,
    );
    if (p == null) throw const EcadException(Msg.railSpaceInsufficient);
    setState(() {
      error = null;
      railId = p.railId;
      fields['x']!.text = decimal(p.centerMm.x);
      fields['y']!.text = decimal(p.centerMm.y);
      proposed = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (proposal.currentContext case final target?) {
        Scrollable.ensureVisible(target, alignment: 1);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = source.resolver.components[part];
    final rail = source.analysis.rails[railId];
    final space = rail == null ? null : source.analysis.space(rail);
    return editorDialog(
      context,
      title:
          old == null ? l10n.placeExistingComponent : l10n.cabinetRequirements,
      error: error,
      errorKey: errorKey,
      save: () => attempt(save),
      saveLabel: old == null ? l10n.place : l10n.save,
      secondaryAction:
          source.layout.rails.isEmpty
              ? null
              : OutlinedButton.icon(
                onPressed: () => attempt(suggest),
                icon: const Icon(Icons.straighten),
                label: Text(l10n.cabinetSuggest),
              ),
      children: [
        if (old == null)
          choosePart(
            l10n.component,
            part,
            (c) => c.canBeCabinetPart && !unavailable.contains(c.id),
            (v) {
              part = v;
              proposed = false;
              entry = defaultEntry;
            },
            required: true,
          )
        else
          Text(source.label(current!)),
        Text(l10n.centreCoordinatesInMmRequiresKnownWidth),
        field('x', l10n.centreXMm, old?.centerMm.x ?? 50),
        field('y', l10n.centreYMm, old?.centerMm.y ?? 50),
        DropdownButtonFormField<double>(
          initialValue: rotation,
          decoration: InputDecoration(labelText: l10n.rotation),
          items: [
            for (final v in [0, 90, 180, 270])
              DropdownMenuItem(value: v.toDouble(), child: Text('$v°')),
          ],
          onChanged: (v) => change(() => rotation = v!),
        ),
        if (source.layout.rails.isNotEmpty) ...[
          DropdownButtonFormField<String>(
            key: const ValueKey('cabinet-rail-choice'),
            initialValue: railId ?? '',
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.cabinetRail),
            items: [
              DropdownMenuItem(value: '', child: Text(l10n.cabinetFree)),
              for (final r in source.layout.rails)
                DropdownMenuItem(
                  value: r.id,
                  child: Text(
                    l10n.cabinetRailChoice(r.name, _mm(r.lengthMm)),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) => change(() => railId = optionalText(v!)),
          ),
          if (rail != null && space != null) ...[
            Text(
              l10n.cabinetRoom(
                _mm(space.freeMm),
                _mm(rail.lengthMm),
                _mm(space.longestMm),
              ),
            ),
            TextButton.icon(
              onPressed: () => attempt(() => suggest(nearest: true)),
              icon: const Icon(Icons.my_location),
              label: Text(l10n.cabinetNearest),
            ),
          ],
        ],
        DropdownButtonFormField<String>(
          initialValue: entry?.name ?? '',
          isExpanded: true,
          decoration: InputDecoration(labelText: l10n.cabinetEntry),
          items: [
            if (defaultEntry == null)
              DropdownMenuItem(value: '', child: Text(l10n.cabinetEntryNone)),
            DropdownMenuItem(
              value: 'unknown',
              child: Text(l10n.cabinetEntryUnknown),
            ),
            DropdownMenuItem(value: 'top', child: Text(l10n.cabinetEntryTop)),
            DropdownMenuItem(
              value: 'bottom',
              child: Text(l10n.cabinetEntryBottom),
            ),
          ],
          onChanged:
              (v) => change(
                () => entry = v!.isEmpty ? null : CableEntry.values.byName(v),
              ),
        ),
        field('profile', l10n.cabinetRequiredType, initial.railType),
        field('minHeight', l10n.cabinetMinHeight, initial.minHeightMm),
        field('maxHeight', l10n.cabinetMaxHeight, initial.maxHeightMm),
        if (source.layout.floorOffsetMm != null)
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: fields['y']!,
            builder: (_, value, _) {
              final y = double.tryParse(value.text.replaceAll(',', '.'));
              if (y == null || !y.isFinite) return const SizedBox.shrink();
              return Text(
                l10n.cabinetHeight(
                  _mm(source.layout.heightAboveFloor(Vec2(0, y))),
                ),
              );
            },
          ),
        Text(l10n.cabinetClearance),
        edges(initial.clearanceMm),
        field('front', l10n.cabinetFront, initial.frontMm),
        field('loss', l10n.cabinetLoss, initial.lossWatts),
        Text(l10n.cabinetLossHint),
        CheckboxListTile(
          value: sensitive,
          onChanged: (v) => change(() => sensitive = v!),
          title: Text(l10n.cabinetSensitive),
        ),
        if (source.layout.rails.isNotEmpty) ...[
          Text(l10n.cabinetSuggestHint),
          if (proposed && rail != null)
            Text(
              l10n.cabinetProposal(rail.name, read('x'), read('y')),
              key: proposal,
            ),
        ],
        if (current != null &&
            source.layout.usableDepthMm != null &&
            (source.resolver.dimensionsFor(current).depth == null ||
                rail != null && rail.depthMm == null))
          Text(l10n.cabinetMissingDepth),
      ],
    );
  }
}

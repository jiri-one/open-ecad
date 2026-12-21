// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:math' as math;

import 'bom.dart';
import 'catalog.dart';
import 'cable_assignments.dart';
import 'cabinet_analysis.dart';
import 'cabinet_routing.dart';
import 'continuation_text.dart';
import 'continuations.dart';
import 'graphics.dart';
import 'model.dart';
import 'nailboard.dart';
import 'print_geometry.dart' show LayoutRect, segmentIntersects;
import 'printed_annotations.dart';
import 'report_pagination.dart';
import 'resolver.dart';
import 'wire_numbering.dart';

final class PrintedDocument {
  factory PrintedDocument(
    EcadProject project, {
    EcadProject? reportSource,
    Map<String, ReportData>? reports,
  }) {
    if (reports != null) {
      return PrintedDocument._(project, _Drawings(project, project, reports));
    }
    if (reportSource != null &&
        reportSource.documentLanguage == project.documentLanguage) {
      return PrintedDocument._(project, _Drawings(project, reportSource));
    }
    return _cache[project] ??= PrintedDocument._(
      project,
      _Drawings(project, project),
    );
  }
  PrintedDocument._(this._project, this._drawings);
  static final _cache = Expando<PrintedDocument>();
  final EcadProject _project;
  final _Drawings _drawings;
  EcadProject get _reportSource =>
      identical(_drawings.reportSource, _drawings.project)
          ? _project
          : _drawings.reportSource;
  final _sheets = Expando<PrintedSheet>();

  PrintedSheet sheet(Sheet page) =>
      _sheets[page] ??= PrintedSheet._(this, page);

  // Key the cache by the live snapshot so undo entries don't retain rendered pages.
  static void reuseDrawings(EcadProject before, EcadProject after) {
    if (!identical(before.drawingKey, after.drawingKey)) return;
    if (_cache[before] case final source?) {
      _cache[after] ??= PrintedDocument._(after, source._drawings);
    }
  }
}

void reusePrintedReports(
  EcadProject before,
  EcadProject after,
  Component? edit,
) {
  final old = PrintedDocument(before)._drawings;
  final next = PrintedDocument(after)._drawings;
  next._geometries.addAll(old._geometries);
  reuseReportData(old.reportSource, after, edit);
  if (old._pagination case final pagination? when edit == null) {
    next._pagination = (
      starts: {...pagination.starts, after.pages.last.id: pagination.count},
      count: pagination.count + 1,
    );
  }
  for (final page in before.pages) {
    final cached = old.pages[page];
    if (cached == null) continue;
    if (cached._geometry case final geometry?) {
      next.forSheet(page)._geometry = geometry;
    }
    final source = cached._report;
    if (source == null || edit != null && page.report?.template != null)
      continue;
    try {
      next.forSheet(page).report!.reuseCells(source);
    } on EcadException {
      // The normal layout path supplies the diagnostic for an unprintable cell.
    }
  }
}

typedef _Pagination = ({Map<String, int> starts, int count});

class _Drawings {
  _Drawings(this.project, this.reportSource, [this.reports]);
  final Map<String, ReportData>? reports;
  final EcadProject project, reportSource;
  late final resolver = ProjectResolver(project);
  late final formatter = ContinuationText(resolver);
  final pages = Expando<_Drawing>();
  _Drawing forSheet(Sheet page) => pages[page] ??= _Drawing(this, page);
  final _geometries = <Record, FrameGeometry>{};

  FrameGeometry geometry(Sheet sheet) {
    final frame = resolveSheetFrame(project, sheet);
    final size = sheet.paperSizeMm;
    final key = (
      size.width,
      size.height,
      frame?.template,
      frame?.titleSource,
      frame?.border,
      frame?.titleBlock,
      frame?.zones,
      frame?.columnOffset,
      frame?.projectLogo,
    );
    return _geometries[key] ??= layoutFrameGeometry(
      size,
      frame,
      allowZoneOverflow: true,
    );
  }

  _Pagination? _pagination;
  _Pagination get pagination => _pagination ??= _paginate();
  _Pagination _paginate() {
    var count = 0;
    final starts = <String, int>{};
    for (final page in project.pages) {
      starts[page.id] = count;
      if (page.report == null) {
        count++;
        continue;
      }
      final drawing = forSheet(page);
      count += drawing.count;
    }
    return (starts: starts, count: count);
  }
}

typedef PrintedWireNumber =
    ({String id, String text, Vec2? offset, WireLabelAnchor anchor});

typedef PrintedFrame = ({FrameLayout layout, EcadException? error});

final class PrintedSheet {
  PrintedSheet._(this._document, this.sheet);
  final PrintedDocument _document;
  final Sheet sheet;
  late final _drawing = _document._drawings.forSheet(sheet);
  String get language => _document._project.documentLanguage;
  FrameGeometry get geometry => _drawing.geometry;
  RectUnits get content => frameContentUnits(sheet, geometry);
  bool get canonical => identical(_drawing.resolver.sheets[sheet.id], sheet);
  Object get measurementKey => _document._project.components;
  List<PrintedWireNumber> get wireNumbers => _drawing.wireNumbers;
  Map<Wire, List<Vec2>> get routes => _drawing.routes;
  Map<String, PrintedSymbol> get symbols => _drawing.symbols;
  SchematicPrint get fields => _drawing.fields;
  late final annotations = PrintedAnnotations(this);

  DrawingElement alignCableLabels(String id) {
    final line = sheet.graphicById(id);
    if (line == null || line.cableId == null || !sheet.printsGraphic(line))
      throw const EcadException(
        Msg.cableLineInvalid,
        code: 'invalid_cable_line',
      );
    final layout =
        line.cableAnchors.isEmpty
            ? annotations
            : PrintedAnnotations(this, automaticCableLine: id);
    if (layout.omittedCableLabels.any((key) => key.$1 == id)) {
      throw const EcadException(
        Msg.cableMarkLabelOmitted,
        code: 'cable_label_omitted',
      );
    }
    return line.copyWith(
      cableAnchors: {
        for (final entry in layout.cableLabels.entries)
          if (entry.key.$1 == id)
            entry.key.$2: (entry.value.bounds.center -
                    layout.cableOrigins[entry.key]!)
                .rotated(-line.rotation),
      },
    );
  }

  Iterable<
    ({DrawingElement line, String id, String name, Vec2 point, bool cable})
  >
  get cableTexts sync* {
    final resolver = _drawing.resolver;
    final index = CableAssignments(resolver.project);
    for (final line in sheet.visibleGraphics(printing: true)) {
      final c = resolver.components[line.cableId];
      if (c == null || c.cable == null) continue;
      final start = line.toSheet(line.geometry!.points.first);
      yield (
        line: line,
        id: c.id,
        name: resolver.fullDesignation(c),
        point: start,
        cable: true,
      );
      final seen = <String>{};
      for (final hit in CableAssignments.intersections(line, routes)) {
        final match = index.owner(hit.wireId);
        if (match == null || match.cable.id != c.id || !seen.add(match.core.id))
          continue;
        yield (
          line: line,
          id: match.core.id,
          name: match.core.name,
          point: hit.point,
          cable: false,
        );
      }
    }
  }

  PrintedField? graphic(DrawingElement element) =>
      _drawing.fields.graphic(element);
  Map<String, PrintedMarker> get markers => _drawing.markers;
  Map<String, PrintedTerminal> get terminals => _drawing.terminals;
  Nailboard? get nailboard => _drawing.nailboard;
  PrintedMounting get mounting => _drawing.mounting;
  PrintedMounting withPlacements(List<MountingPlacement> placements) =>
      PrintedMounting._(_drawing, placements);
  late final ReportData? report =
      _document._drawings.reports?[sheet.id] ??
      _drawing.report?.data.forRevision(_document._reportSource, sheet);
  Iterable<void> prepareReportPages() sync* {
    if (_drawing.report case final print?) {
      try {
        yield* print.prepare();
      } on EcadException {
        // The normal page check supplies the layout error.
      }
    }
  }

  List<PrintedReportPage> get reportPages => _drawing.report!.pages;
  EcadException? get reportError => _drawing.failure;
  int get physicalCount => _drawing.count;
  String? reportComponent(int index) => _drawing.reportComponent(index);
  List<DeviceOccurrence> navigation(String componentId) =>
      _drawing.navigation(componentId);
  Iterable<String> get sources => _drawing.sources;
  bool get listsOccurrences => _drawing.listsOccurrences;
  bool get readsCount => geometry.bindings.contains('page.count');
  bool get readsPosition => geometry.bindings.contains('page.index');
  Iterable<String> get documentKeys sync* {
    for (final key in geometry.bindings) {
      if (!key.startsWith('document.')) continue;
      final name = key.substring(9);
      if (!sheet.documentFields.containsKey(name)) yield name;
    }
  }

  bool samePageNumbersAs(PrintedSheet other) {
    if (!readsCount && !readsPosition) return true;
    final a = _document._drawings.pagination,
        b = other._document._drawings.pagination;
    return (!readsCount || a.count == b.count) &&
        (!readsPosition || a.starts[sheet.id] == b.starts[sheet.id]);
  }

  final _frames = <int, PrintedFrame>{};
  PrintedFrame frame(int index) =>
      _frames.putIfAbsent(index, () => _bind(index));

  PrintedFrame _bind(int index, {Set<String>? bindings}) {
    final pagination = _document._drawings.pagination;
    final context = FramePageContext(
      number:
          reportError == null && report != null
              ? reportPages[index].number
              : fullPageDesignation(sheet),
      documentIndex: (pagination.starts[sheet.id] ?? 0) + index + 1,
      documentCount: pagination.count,
      sheetPageIndex: index + 1,
      sheetPageCount: physicalCount,
    );
    try {
      return (
        layout: bindFrame(
          geometry,
          _document._project,
          sheet,
          context,
          onlyBindings: bindings,
        ),
        error: null,
      );
    } on EcadException catch (error) {
      return (
        layout: FrameLayout(geometry: geometry, texts: const []),
        error: error,
      );
    }
  }

  bool sameBindingsAs(PrintedSheet other, Set<String> bindings) {
    if (!identical(sheet, other.sheet)) return sameAs(other);
    if (!identical(geometry, other.geometry) ||
        physicalCount != other.physicalCount)
      return sameAs(other);
    for (var i = 0; i < physicalCount; i++) {
      final a = _bind(i, bindings: bindings);
      final b = other._bind(i, bindings: bindings);
      if (a.error != null || b.error != null) return sameFramesAs(other);
      if (!a.layout.sameTextAs(b.layout)) return false;
    }
    return true;
  }

  void requireIssuable() {
    if (reportError case final error?) throw error;
    for (var i = 0; i < physicalCount; i++) {
      if (frame(i).error case final error?) throw error;
    }
  }

  late final _frameParts = [
    geometry.logo?.toJson(),
    for (final stroke in geometry.strokesMm)
      (stroke.fromMm, stroke.toMm, stroke.widthMm),
  ];

  bool sameFramesAs(PrintedSheet other) {
    if (physicalCount != other.physicalCount ||
        !identical(geometry, other.geometry) &&
            !sameJson(_frameParts, other._frameParts))
      return false;
    for (var i = 0; i < physicalCount; i++) {
      final a = frame(i), b = other.frame(i);
      if (a.error?.code != b.error?.code || !a.layout.sameTextAs(b.layout))
        return false;
    }
    return true;
  }

  bool _sameAnnotations(PrintedSheet other, [Set<String>? captionIds]) {
    if (sheet.graphics.any((g) => g.cableId != null) &&
        !sameJson(
          annotations.cableLabels.values.toList(),
          other.annotations.cableLabels.values.toList(),
        ))
      return false;
    if (sheet.devices.isEmpty &&
        sheet.continuations.isEmpty &&
        wireNumbers.isEmpty)
      return true;
    if (captionIds != null ||
        sameJson(
              geometry.contentRectMm.toJson(),
              other.geometry.contentRectMm.toJson(),
            ) &&
            (wireNumbers.isEmpty ||
                sameJson(
                  geometry.titleBlockRectMm?.toJson(),
                  other.geometry.titleBlockRectMm?.toJson(),
                ))) {
      if ((captionIds ?? symbols.keys).every(
        (id) => sameJson(symbols[id]!._caption, other.symbols[id]!._caption),
      ))
        return true;
    }
    // Two different values can both be omitted beyond the paper edge.
    final a = annotations, b = other.annotations;
    return sameJson(a.captionLines, b.captionLines) &&
        sameJson(a.positions.toList(), b.positions.toList());
  }

  // Local geometry is immutable and can contain millions of path segments.
  bool sameAs(PrintedSheet other, {Set<String>? captionIds}) {
    if (captionIds != null && identical(sheet, other.sheet)) {
      return _sameAnnotations(other, captionIds);
    }
    return (identical(sheet, other.sheet) ||
            sheet.sameContent(other.sheet, includeFrameAndReport: false)) &&
        sameFramesAs(other) &&
        (identical(_drawing, other._drawing) ||
            sameJson(_drawing._parts, other._drawing._parts) &&
                _sameAnnotations(other));
  }
}

class _Drawing {
  _Drawing(this.document, this.sheet);
  final _Drawings document;
  final Sheet sheet;
  ProjectResolver get resolver => document.resolver;
  late final fields = SchematicPrint(resolver, sheet);
  String get language => document.project.documentLanguage;
  FrameGeometry? _geometry;
  FrameGeometry get geometry => _geometry ??= document.geometry(sheet);
  late final List<PrintedWireNumber> wireNumbers = _wireNumbers();

  List<PrintedWireNumber> _wireNumbers() {
    if (document.project.wireNumbers == null ||
        !sheet.type.electrical ||
        !identical(resolver.sheets[sheet.id], sheet))
      return const [];
    final labels = <PrintedWireNumber>[];
    for (final item in WireNumbering(
      document.project,
    ).labelsForSheet(sheet.id)) {
      final id = item.part.path.steps.first.wire.id;
      labels.add((
        id: id,
        text: item.binding.number,
        offset: item.binding.offsets[id],
        anchor: wireLabelAnchor(item.part),
      ));
    }
    labels.sort((a, b) {
      if ((a.offset == null) != (b.offset == null))
        return a.offset == null ? 1 : -1;
      return a.id.compareTo(b.id);
    });
    return List.unmodifiable(labels);
  }

  late final Map<Wire, List<Vec2>> routes = Map.unmodifiable({
    for (final wire in resolver.wires(sheet))
      wire: resolver.wirePath(sheet, wire),
  });
  late final Map<String, PrintedSymbol> symbols = Map.unmodifiable({
    for (final device in sheet.devices)
      device.id: PrintedSymbol._(this, device),
  });
  late final Map<String, PrintedMarker> markers = Map.unmodifiable({
    for (final marker in sheet.continuations)
      marker.id: PrintedMarker._(this, marker),
  });
  late final Nailboard? nailboard =
      sheet.harnessId == null
          ? null
          : Nailboard(document.project, sheet, geometry.contentRectMm);
  late final PrintedMounting mounting = PrintedMounting._(this, null);
  late final Map<String, PrintedTerminal> terminals = Map.unmodifiable(
    _terminals(),
  );
  ReportPrint? _report;
  ReportPrint? get report =>
      _report ??=
          sheet.report == null
              ? null
              : ReportPrint(
                document.project,
                sheet,
                document.reports?[sheet.id] ??
                    buildReport(
                      document.reportSource,
                      identical(document.project, document.reportSource)
                          ? sheet
                          : document.reportSource.sheetById(sheet.id)!,
                    ),
                geometry.contentRectMm,
              );
  late final EcadException? failure = _reportFailure();
  EcadException? _reportFailure() {
    try {
      report?.pages;
      return null;
    } on EcadException catch (error) {
      return error;
    }
  }

  int get count => failure == null ? report?.pages.length ?? 1 : 1;

  bool get listsOccurrences => sheet.report?.kind == BomReportKind.components;
  String? reportComponent(int index) {
    if (!listsOccurrences || report!.data.deviceColumn < 0) return null;
    return report!.data.rows[index].componentIds.singleOrNull;
  }

  final _navigation = <String, List<DeviceOccurrence>>{};
  List<DeviceOccurrence> navigation(String id) =>
      _navigation[id] ??= List.unmodifiable(resolver.navigationTargets(id));
  Iterable<String> get sources sync* {
    for (final g in sheet.graphics) {
      if (g.cableId != null && sheet.printsGraphic(g)) yield g.cableId!;
    }
    for (final symbol in symbols.values) {
      yield symbol.device.componentId;
    }
    for (final marker in markers.values) {
      yield marker.marker.linkId;
    }
    if (sheet.mountingView != null) {
      for (final item in mounting.items.values) {
        yield item.placement.componentId;
      }
    }
  }

  late final List<Object?> _parts = [
    if (report case final table?) ...[
      if (failure case final error?)
        error.code
      else
        for (final page in table.pages)
          [
            (page.sizeMm.width, page.sizeMm.height),
            page.texts,
            for (final box in page.boxes)
              (box.rect.topLeft, box.rect.bottomRight, box.header),
            for (final fragment in page.rowFragments)
              if (fragment.referenceBounds case final reference?)
                if (reportComponent(fragment.rowIndex) case final id?)
                  if (navigation(id).singleOrNull case final target?)
                    (reference.topLeft, reference.bottomRight, _target(target)),
          ],
    ] else ...[
      if (nailboard case final board?) board.printedParts,
      if (sheet.mountingView != null) mounting._parts,
      for (final symbol in symbols.values) symbol._parts,
      for (final marker in markers.values) marker._parts,
      for (final terminal in terminals.values)
        (terminal.designation, terminal.number, terminal.vertical),
      ...wireNumbers,
      if (sheet.graphics.isNotEmpty) language,
    ],
  ];

  Map<String, PrintedTerminal> _terminals() {
    final result = <String, PrintedTerminal>{};
    for (final MapEntry(key: device, value: row) in fields.terminals.entries) {
      final labels = fields.layoutFields(device);
      result[device.id] = (
        device: device,
        vertical: row.vertical,
        designation:
            labels
                .where((l) => l.kind == PrintedFieldKind.designation)
                .firstOrNull
                ?.text,
        number:
            labels.singleWhere((l) => l.kind == PrintedFieldKind.number).text,
      );
    }
    return result;
  }
}

typedef PrintedTerminal =
    ({Device device, bool vertical, String? designation, String number});
typedef PrintedReference = ({DeviceOccurrence target, String line});

Object? _target(DeviceOccurrence? occurrence) =>
    occurrence == null ? null : (occurrence.sheet.id, occurrence.device.id);

final class PrintedSymbol {
  PrintedSymbol._(this._drawing, this.device);
  final _Drawing _drawing;
  final Device device;
  ProjectResolver get _resolver => _drawing.resolver;
  List<PrintedField> get fields => _drawing.fields.layoutFields(device);
  PrintedField? get address => _drawing.fields.address(device);
  late final designation =
      fields
          .where((field) => field.kind == PrintedFieldKind.designation)
          .firstOrNull
          ?.text ??
      '';
  late final List<String> details = List.unmodifiable(
    fields.expand((field) => field.lines),
  );
  late final List<PrintedField>? customCaption =
      _drawing.fields.hasCustomCaption(device)
          ? List.unmodifiable(fields.where((field) => field.caption != null))
          : null;

  Iterable<PrintedField> get overlay => _drawing.fields.overlay(device);

  late final List<Object?> _caption = [
    if (customCaption case final rows?)
      for (final (:entry, :text, number: _) in rows.map((row) => row.caption!))
        (text, entry.bold, entry.scale, entry.wrap, entry.anchor)
    else if (device.symbol is! TerminalSymbolSpec) ...[designation, details],
  ];

  late final List<PrintedPin> pins = List.unmodifiable(
    _drawing.fields.pins(device),
  );
  late final ports = _resolver.ports(device);
  late final List<SymbolPrimitive> graphics = List.unmodifiable(
    _resolver.builtinGraphics(device, printed: _drawing.fields),
  );
  late final ReferenceDisplay display = _display();
  ReferenceDisplay _display() {
    final raw = _resolver.referenceDisplay(device);
    return (
      text: List.unmodifiable(raw.text),
      contacts: List.unmodifiable(raw.contacts),
      image: raw.image,
    );
  }

  late final List<ContactColumn> columns = List.unmodifiable(<ContactColumn>[
    for (final column in contactColumns(display.contacts))
      (symbol: column.symbol, rows: List.unmodifiable(column.rows)),
  ]);
  late final List<PrintedReference> references = List.unmodifiable(
    _references(),
  );
  Iterable<PrintedReference> _references() sync* {
    var prefix =
        device.symbol is TerminalSymbolSpec
            ? ''
            : Msg.seePrefix.render(_drawing.language);
    for (final target in display.text) {
      final text = _resolver.referenceText(target, from: _drawing.sheet);
      for (final line in wrapSchematicText('$prefix$text', 42)) {
        yield (target: target, line: line);
        prefix = '';
      }
    }
  }

  late final Map<ContactRow, String> contacts = Map.unmodifiable({
    for (final row in display.contacts)
      row:
          row.target == null
              ? Msg.spare.render(_drawing.language)
              : _resolver.referenceText(row.target!, from: _drawing.sheet),
  });

  Object _contact(ContactRow row) => (_target(row.target), contacts[row]);
  late final List<Object?> _parts = [
    if (device.symbol is! TerminalSymbolSpec) ...[
      if (device.kind != null)
        for (final shape in graphics.whereType<SymbolText>())
          (shape.text, shape.size, shape.position, shape.centered),
    ],
    for (final pin in pins) pin.text,
    for (final ref in references) (_target(ref.target), ref.line),
    if (display.image case final image?) ...[
      image.toJson(),
      if (image.form == ContactImageForm.mirror)
        for (final row in display.contacts)
          (row.symbol, row.left, row.right, _contact(row))
      else
        for (final column in columns)
          [column.symbol, for (final row in column.rows) _contact(row)],
    ],
  ];
}

typedef PrintedMarkerLine = (String, ContinuationTarget?);

final class PrintedMarker {
  PrintedMarker._(this._drawing, this.marker);
  final _Drawing _drawing;
  final ContinuationMarker marker;
  late final name =
      _drawing.resolver.addresses.continuation(marker.linkId) ?? '';
  List<PrintedMarkerLine>? _references;
  List<PrintedMarkerLine> get references {
    for (final _ in prepareReferences()) {}
    return _references!;
  }

  Iterable<void> prepareReferences() sync* {
    if (_references != null) return;
    final result = <PrintedMarkerLine>[];
    final targets = _drawing.resolver.continuations.drawingTargets(marker);
    if (targets.isEmpty)
      result.add((Msg.noTargetLabel.render(_drawing.language), null));
    for (final target in targets) {
      for (final line in _drawing.document.formatter.referenceSteps(
        _drawing.sheet,
        marker,
        target,
      )) {
        if (line != null) result.add((line, target));
        yield null;
      }
    }
    _references ??= List.unmodifiable(result);
  }

  List<PrintedMarkerLine> preview(
    ContinuationIndex links,
    ContinuationTarget Function(ContinuationTarget) current,
  ) {
    final targets = links.drawingTargets(marker);
    return List.unmodifiable(<PrintedMarkerLine>[
      if (targets.isEmpty) (Msg.noTargetLabel.render(_drawing.language), null),
      for (final target in targets)
        (
          _drawing.document.formatter.reference(
            _drawing.sheet,
            marker,
            current(target),
          ),
          target,
        ),
    ]);
  }

  late final List<Object?> _parts = [
    name,
    for (final (text, target) in references)
      (text, target?.sheet.id, target?.marker.id),
  ];
}

final class PrintedMounting {
  PrintedMounting._(this._drawing, this._placements);
  final _Drawing _drawing;
  final List<MountingPlacement>? _placements;
  Sheet get sheet => _drawing.sheet;
  MountingView get view => sheet.mountingView!;
  late final layout = _drawing.resolver.layouts[view.layoutId]!;
  late final transform = MountingTransform(sheet, view);
  late final Map<String, PrintedPlacement> items = Map.unmodifiable({
    for (final placement in _placements ?? layout.placements)
      placement.id: PrintedPlacement._(this, placement),
  });
  static String surfaceCaption(
    MountingLayout layout,
    String language,
    MountingProjection projection,
  ) {
    final text = Msg.surfaceMm(
      Languages.decimal(layout.widthMm.toString(), language),
      Languages.decimal(layout.heightMm.toString(), language),
    ).render(language);
    return projection.mirrored && !projection.holesOnly
        ? '${projection.label.render(language)} · $text'
        : text;
  }

  late final caption =
      view.showSurfaceDimensions
          ? surfaceCaption(layout, _drawing.language, view.projection)
          : null;

  // A locked sheet must also survive export with the widest line preset.
  static const maximumStrokeMm = .70;
  late final _inkWindow = LayoutRect.fromLTWH(
    view.originMm.x,
    view.originMm.y,
    view.viewport.width / transform.unitsPerMm,
    view.viewport.height / transform.unitsPerMm,
  ).inflate(
    math.max(.9, maximumStrokeMm / transform.paper.mmPerUnit) /
        2 /
        transform.unitsPerMm,
  );

  bool _cutoutVisible(DrillingPoint point) {
    final r = point.bounds;
    return _inkWindow.overlaps(
      LayoutRect.fromLTWH(r.x, r.y, r.width, r.height),
    );
  }

  bool _measureVisible(MountingMeasure m) => m
      .strokes(transform.unitsPerMm, 0)
      .any((line) => segmentIntersects(line.a, line.b, _inkWindow));

  late final _analysis = CabinetAnalysis(_drawing.resolver, layout);
  late final _routing = CabinetRouting(_drawing.resolver.project);
  late final List<({DuctFill fill, String label, int index})> ducts =
      List.unmodifiable([
        if (!view.projection.holesOnly)
          for (final (i, duct) in layout.ducts.indexed)
            if (_routing.fills[duct.id] case final fill?)
              if (visibleInMountingView(fill.item.bounds, sheet))
                (
                  fill: fill,
                  label: fill.label(_drawing.language),
                  index: i + 1,
                ),
      ]);
  late final List<({String wireId, Vec2 a, Vec2 b})> wiring =
      List.unmodifiable([
        if (!view.projection.holesOnly)
          for (final route in _routing.forLayout(layout.id))
            for (final leg in route.legs)
              if (leg.layoutId == layout.id)
                for (var i = 1; i < leg.points.length; i++)
                  if (segmentIntersects(
                    leg.points[i - 1],
                    leg.points[i],
                    _inkWindow,
                  ))
                    (
                      wireId: route.wireId,
                      a: leg.points[i - 1],
                      b: leg.points[i],
                    ),
      ]);
  late final List<Object?> _parts = [
    (layout.widthMm, layout.heightMm, caption),
    if (view.projection.holesOnly || view.projection.mirrored)
      _drawing.language,
    for (final (i, opening) in layout.openings.indexed)
      if (_analysis.geometry.resolve(opening) case final point?)
        if (_cutoutVisible(point))
          (
            view.projection.holesOnly ? i : null,
            point.round,
            point.centerMm,
            point.widthMm,
            point.heightMm,
          ),
    if (view.showMeasures)
      for (final (i, m) in layout.measures.indexed)
        if (_measureVisible(m)) (i, m.fromMm, m.toMm, m.lineStart, m.lineEnd),
    if (!view.projection.holesOnly) ...[
      for (final d in ducts) ...[
        d.fill.item.bounds.toJson(),
        (d.label, d.index, d.fill.item.duct.axis, d.fill.full),
      ],
      for (final line in wiring) (line.a, line.b),
      for (final (i, bar) in layout.busbars.indexed)
        if (visibleInMountingView(bar.envelope, sheet))
          (
            i,
            bar.conductor,
            bar.startMm,
            bar.axis,
            bar.lengthMm,
            bar.widthMm,
            bar.thicknessMm,
            bar.clearanceMm ?? 0,
          ),
      if (!layout.marginsMm.isEmpty) layout.usableArea.toJson(),
      for (final zone in layout.keepoutsMm)
        if (visibleInMountingView(zone, sheet)) zone.toJson(),
      for (final rail in layout.rails)
        if (visibleInMountingView(rail.bounds, sheet))
          (
            rail.startMm,
            rail.axis,
            rail.widthMm,
            rail.lengthMm,
            rail.reserveStartMm,
            rail.reserveEndMm,
            _analysis.printedRailLabel(rail, transform),
          ),
      for (final (i, item) in items.values.indexed) ...[
        if (item.visible)
          (
            i,
            item.placement.centerMm,
            item.placement.rotation,
            item.width,
            item.height,
            item.label,
            item.dimensions,
            item.entry,
            _target(item.target),
          ),
        if (item.clearance case final box?) box.toJson(),
      ],
    ],
  ];
}

final class PrintedPlacement {
  PrintedPlacement._(this._mounting, this.placement);
  final PrintedMounting _mounting;
  final MountingPlacement placement;
  _Drawing get _drawing => _mounting._drawing;
  late final _component = _drawing.resolver.components[placement.componentId]!;
  late final _size = _drawing.resolver.dimensionsFor(_component);
  double get width => _size.width!;
  double get height => _size.height!;
  late final bounds = _drawing.resolver.mountingBounds(placement)!;
  late final field = _drawing.fields.mounting(placement, bounds: bounds);
  bool get visible => field != null;
  late final entry = _drawing.resolver.mountingEntry(placement);
  RectUnits? get clearance {
    if (placement.clearanceMm.isEmpty) return null;
    final envelope = placement.clearanceMm.expand(bounds);
    return visibleInMountingView(envelope, _drawing.sheet) ? envelope : null;
  }

  String? get label => field?.text;
  late final targets =
      visible
          ? _drawing.navigation(placement.componentId)
          : const <DeviceOccurrence>[];
  DeviceOccurrence? get target => targets.singleOrNull;
  String _decimal(double value) => Languages.decimal(
    value.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), ''),
    _drawing.language,
  );
  late final dimensions =
      _mounting.view.showComponentDimensions
          ? '${_decimal(width)} × ${_decimal(height)} mm'
          : null;
}

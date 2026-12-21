// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'bom.dart';
import 'catalog.dart';
import 'continuation_text.dart';
import 'model.dart';
import 'resolver.dart';

extension PrintedCaptions on ProjectResolver {
  List<String> captionDetails(Device device) {
    final component = components[device.componentId]!;
    final language = project.documentLanguage;
    final article = articles[component.articleId];
    return [
      [
        if (device.mode == OccurrenceMode.reference)
          Msg.printReference.render(language),
        if (deviceSubtitle(device, component, article, language)
            case final text?)
          text,
      ].join(' · '),
      component.description,
    ];
  }
}

class ReportPrint {
  ReportPrint(this.project, this.sheet, this.data, this.content);

  final EcadProject project;
  final Sheet sheet;
  final ReportData data;
  final RectMm content;
  late final String summary = _summary();

  String _summary() {
    final kind = data.spec.kind;
    if (kind == BomReportKind.breakdown) {
      return Msg.reportBreakdownHint.render(project.documentLanguage);
    }
    final components = project.components.where(
      (c) =>
          !c.auxiliaryOnly &&
          (kind != BomReportKind.purchase ||
              c.procurement.source == ProcurementSource.purchase),
    );
    final used = components.map((c) => c.articleId).toSet();
    return Msg.reportSummary(
      project.articles.where((a) => used.contains(a.id) && !a.complete).length,
      components.where((c) => c.articleId == null).length,
      components.where((c) => c.quantity.baseUnits == null).length,
    ).render(project.documentLanguage);
  }

  late final String _tableKey = jsonEncode([
    project.documentLanguage,
    content.toJson(),
    data.spec.kind.name,
    data.spec.title.isEmpty ? sheet.name : data.spec.title,
    data.spec.note,
    summary,
    data.columns,
    for (final row in data.rows) row.cells,
  ]);

  late final String layoutKey = jsonEncode([
    sheet.id,
    fullPageDesignation(sheet),
    sheet.paperSizeMm.width,
    sheet.paperSizeMm.height,
    _tableKey,
    for (final row in data.rows) row.sourceKey,
  ]);
}

final class PrintedSheet {
  PrintedSheet._(this._sheet, this._parts);
  final Sheet _sheet;
  final List<Object?> _parts;

  // Local geometry is immutable and can contain millions of path segments.
  bool sameAs(PrintedSheet other) =>
      (identical(_sheet, other._sheet) || _sheet.sameContent(other._sheet)) &&
      sameJson(_parts, other._parts);
}

final class PrintedDocument {
  PrintedDocument(this.project);
  final EcadProject project;
  late final _resolver = ProjectResolver(project);
  late final _continuations = ContinuationText(_resolver);
  late final _order = {for (final (i, s) in project.pages.indexed) s.id: i};
  final _reports = <Sheet, ReportPrint>{};

  PrintedSheet sheet(Sheet page) {
    final geometry = _geometry(page);
    return PrintedSheet._(page, [
      _frame(page, geometry),
      if (page.report != null)
        _report(page, geometry)
      else ...[
        if (page.mountingView != null) _mounting(page),
        for (final device in page.devices) _symbol(page, device),
        for (final marker in page.continuations) _marker(page, marker),
        if (page.graphics.isNotEmpty) project.documentLanguage,
      ],
    ]);
  }

  FrameGeometry _geometry(Sheet page) =>
      layoutFrameGeometry(page.paperSizeMm, resolveSheetFrame(project, page));

  ReportPrint _table(Sheet page, [FrameGeometry? geometry]) =>
      _reports[page] ??= ReportPrint(
        project,
        page,
        buildReport(project, page),
        (geometry ?? _geometry(page)).contentRectMm,
      );

  List<Object?> _frame(Sheet page, FrameGeometry geometry) {
    final index = _order[page.id]!;
    final frame = bindFrame(
      geometry,
      project,
      page,
      FramePageContext(
        number: fullPageDesignation(page),
        documentIndex: index + 1,
        documentCount: project.pages.length,
      ),
    );
    bool uses(String key) =>
        geometry.titleFieldSlots.any((slot) => slot.text.contains('{{$key}}'));
    final count = uses('page.count');
    final position = uses('page.index');
    return [
      geometry.contentRectMm.toJson(),
      geometry.logo?.toJson(),
      for (final stroke in geometry.strokesMm)
        (stroke.fromMm, stroke.toMm, stroke.widthMm),
      for (final line in frame.texts)
        line.slot.copyWith(text: line.text).toJson(),
      // Only the renderer knows the physical length of a wrapped table.
      if (count || position || page.report != null) ...[
        for (final slot in geometry.titleFieldSlots)
          if (slot.text.contains('{{page.')) slot.text,
        for (final report in _reportSheets)
          if (count || position && _order[report.id]! < index)
            _table(report)._tableKey,
      ],
    ];
  }

  late final _reportSheets =
      project.pages.where((s) => s.report != null).toList();

  Object? _destination(String id) {
    final o = _resolver.navigationTarget(id);
    return o == null ? null : (o.sheet.id, o.device.id);
  }

  List<Object?> _report(Sheet page, FrameGeometry geometry) {
    final report = _table(page, geometry);
    return [
      report._tableKey,
      if (report.data.spec.kind == BomReportKind.components)
        for (final row in report.data.rows)
          if (row.componentIds case [final id]) _destination(id),
    ];
  }

  List<Object?> _mounting(Sheet page) {
    final view = page.mountingView!;
    final layout = _resolver.layouts[view.layoutId]!;
    final parts = <Object?>[layout.toJson(), project.documentLanguage];
    for (final item in layout.placements) {
      final component = _resolver.components[item.componentId]!;
      final size = _resolver.dimensionsFor(component);
      parts.add((size.width, size.height));
      final bounds = _resolver.mountingBounds(item);
      if (bounds != null && visibleInMountingView(bounds, page)) {
        parts.add(_resolver.fullDesignation(component));
        parts.add(_destination(item.componentId));
      }
    }
    return parts;
  }

  List<Object?> _marker(Sheet sheet, ContinuationMarker marker) => [
    _resolver.links[marker.linkId]?.label,
    project.documentLanguage,
    for (final target in _resolver.continuations.drawingTargets(marker))
      (
        target.sheet.id,
        target.marker.id,
        _continuations.reference(sheet, marker, target),
      ),
  ];

  List<Object?> _symbol(Sheet page, Device d) {
    final component = _resolver.components[d.componentId]!;
    final display = _resolver.referenceDisplay(d);
    Object link(DeviceOccurrence? target) =>
        target == null
            ? Msg.spare.render(project.documentLanguage)
            : (
              target.sheet.id,
              target.device.id,
              _resolver.referenceText(target, from: page),
            );
    return [
      if (d.symbol case TerminalSymbolSpec(:final hideStripLabel)) ...[
        if (!hideStripLabel) _resolver.terminalStripLabel(component),
        _resolver.terminalKey(component, d.functionId),
      ] else ...[
        _resolver.fullDesignation(component, functionId: d.functionId),
        _resolver.captionDetails(d),
        _resolver.embeddedAddress(d),
        for (final label in _resolver.pinLabels(d)) label.text,
      ],
      if (display.text.isNotEmpty)
        [
          project.documentLanguage,
          for (final target in display.text) link(target),
        ],
      if (display.image case final image?) ...[
        image.toJson(),
        if (image.form == ContactImageForm.mirror)
          for (final row in display.contacts)
            (row.symbol, row.left, row.right, link(row.target))
        else
          for (final column in contactColumns(display.contacts))
            [column.symbol, for (final row in column.rows) link(row.target)],
      ],
    ];
  }
}

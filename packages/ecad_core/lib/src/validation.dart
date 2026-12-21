// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:collection';

import 'article_catalog.dart';
import 'article_assignment.dart';
import 'article_relations.dart';
import 'autoconnect.dart';
import 'cabinet_analysis.dart';
import 'cabinet_routing.dart';
import 'cable_assignments.dart';
import 'catalog.dart';
import 'continuations.dart';
import 'graphics.dart';
import 'harness.dart';
import 'function_placement.dart';
import 'line_wiring.dart';
import 'model.dart';
import 'potentials.dart';
import 'pdf_glyph_check.dart';
import 'link_index.dart';
import 'resolver.dart';
import 'schematic_delta.dart';
import 'sheet_routing.dart';
import 'wire_numbering.dart';

part 'cabinet_checks.dart';
part 'mechanical_checks.dart';

enum DiagnosticSeverity { info, warning, error }

class Diagnostic {
  const Diagnostic({
    required this.severity,
    required this.code,
    required this.text,
    this.sheetId,
    this.deviceId,
    this.portLabel,
    this.wireId,
    this.position,
    this.graphicId,
    this.componentId,
    this.functionId,
    this.articleId,
    this.markerId,
    this.potential,
    this.sourceKey,
    this.layoutId,
    this.railId,
    this.mechanicalId,
    String? orderKey,
  }) : _orderKey =
           orderKey ??
           wireId ??
           markerId ??
           componentId ??
           articleId ??
           mechanicalId ??
           railId ??
           layoutId ??
           '';
  final String _orderKey;
  final DiagnosticSeverity severity;
  final String code;
  final CoreText text;
  String get message => text.render();
  Map<String, Object> get parameters => text.parameters;
  final String? sheetId;
  final String? deviceId;
  final String? portLabel;
  final String? wireId;
  final Vec2? position;
  final String? graphicId;
  final String? componentId;
  final String? functionId;
  final String? articleId;
  final String? markerId;
  final NetPotential? potential;
  final String? sourceKey;
  final String? layoutId;
  final String? railId;
  final String? mechanicalId;

  Map<String, Object?> toJson([ConnectionAddresses? addresses]) => {
    'severity': severity.name,
    'code': code,
    'messageKey': text.key,
    'parameters': parameters,
    'message': message,
    if (sheetId != null) 'sheetId': sheetId,
    if (sourceKey != null) 'sourceKey': sourceKey,
    if (deviceId != null) 'deviceId': deviceId,
    if (portLabel != null) 'portLabel': portLabel,
    if (wireId != null) 'wireId': wireId,
    if (position != null) 'position': position!.toJson(),
    if (graphicId != null) 'graphicId': graphicId,
    if (componentId != null) 'componentId': componentId,
    if (functionId != null) 'functionId': functionId,
    if (articleId != null) 'articleId': articleId,
    if (markerId != null) 'markerId': markerId,
    if (potential != null) 'potential': potential!.toJson(addresses),
    if (layoutId != null) 'layoutId': layoutId,
    if (railId != null) 'railId': railId,
    if (mechanicalId != null) 'mechanicalId': mechanicalId,
  };
  @override
  String toString() => '${severity.name}: $message';
}

abstract final class ProjectValidator {
  static List<Diagnostic> validate(EcadProject project) =>
      validateProject(project);
}

/// Checks document integrity and connectivity; does not evaluate electrical
/// protection, conductor sizing, regulatory compliance, or physical safety.
List<Diagnostic> validateProject(EcadProject project) =>
    List.of(diagnosticSnapshot(project));

List<Diagnostic> diagnosticSnapshot(EcadProject project) {
  final cache = _checks[project] ??= _Checks();
  if (cache.diagnostics == null) {
    for (final _ in prepareProjectValidation(project)) {}
  }
  return cache.diagnostics!;
}

final class _Checks {
  List<Diagnostic>? diagnostics;
  bool printable = false;
}

final _checks = Expando<_Checks>();
final _validated = Expando<List<Diagnostic>>();
final _validEdits = Expando<bool>();

EcadProject historyRevision(EcadProject source, int revision) {
  final copy = EcadProject.sheetRevision(source, revision);
  ProjectResolver(copy).reuseWiringSites(source);
  if (source.wireNumbers != null) {
    WireNumbering(copy).reuseWireProperties(source);
  }
  if (revision >= 0 &&
      revision <= ProjectLimits.maxRevision &&
      (_validEdits[source] == true || _validated[source] != null)) {
    _validEdits[copy] = true;
  }
  return copy;
}

Iterable<void> prepareProjectValidation(EcadProject project) sync* {
  final cache = _checks[project] ??= _Checks();
  if (cache.diagnostics != null) return;
  final check = _Validation(project);
  yield null;
  if (_validated[project] case final cached?) {
    check.diagnostics.addAll(cached);
  } else {
    yield* check.structure();
  }
  if (!check.diagnostics.any((d) => d.severity == DiagnosticSeverity.error)) {
    _validated[project] ??= List.unmodifiable(check.diagnostics);
    yield* check.connectivityWarnings();
    yield* check.harnessWarnings();
    final routing = CabinetRouting(project);
    yield* routing.prepare();
    check.diagnostics.addAll(routing.diagnostics);
    for (final sheet in project.pages) {
      for (final warning in pdfGlyphWarnings(check.resolver, sheet)) {
        if (warning != null) check.diagnostics.add(warning);
        yield null;
      }
    }
    yield* check.orderWarnings();
  }
  cache.diagnostics ??= List.unmodifiable(check.diagnostics);
}

class _Validation {
  _Validation(this.project, {this.checkMain = true})
    : resolver = ProjectResolver(project);
  final bool checkMain;
  final EcadProject project;
  final ProjectResolver resolver;
  final diagnostics = <Diagnostic>[];
  final ids = <String>{};
  final _occupiedHoles = <(String, int)>{};
  int _coreCount = 0;
  final _pairCounts = <(String, String), int>{};
  final _preferred = <(String, String)>{};
  ArticleRelations? _articleRelations;
  final _fits = <String, ArticleFit?>{};

  ArticleFit? _fit(Article article, Component component) {
    if (article.composition.functions.isEmpty) return null;
    return _fits.putIfAbsent(component.id, () {
      try {
        return ArticleFit(article, component);
      } on EcadException catch (error) {
        add(
          error.code,
          error.text,
          articleId: article.id,
          componentId: component.id,
        );
        return null;
      }
    });
  }

  late final _symbolKeys = project.customSymbols.map((s) => s.key).toSet();
  void add(
    String code,
    CoreText text, {
    bool warning = false,
    String? sheetId,
    String? deviceId,
    String? portLabel,
    String? componentId,
    String? functionId,
    String? articleId,
    String? wireId,
    Vec2? position,
    String? graphicId,
    String? markerId,
    NetPotential? potential,
    String? layoutId,
    String? railId,
    String? mechanicalId,
    String? orderKey,
  }) {
    diagnostics.add(
      Diagnostic(
        severity:
            warning ? DiagnosticSeverity.warning : DiagnosticSeverity.error,
        code: code,
        text: text,
        sheetId: sheetId,
        deviceId: deviceId,
        portLabel: portLabel,
        componentId: componentId,
        functionId: functionId,
        articleId: articleId,
        wireId: wireId,
        position: position,
        graphicId: graphicId,
        markerId: markerId,
        potential: potential,
        layoutId: layoutId,
        railId: railId,
        mechanicalId: mechanicalId,
        orderKey: orderKey,
      ),
    );
  }

  Iterable<void> orderWarnings() sync* {
    final groups = <String?, List<Diagnostic>>{};
    for (final item in diagnostics) {
      (groups[item.sheetId] ??= []).add(item);
    }
    diagnostics.clear();
    yield null;
    for (final id in [null, ...project.pages.map((s) => s.id)]) {
      final group = groups[id];
      if (group == null) continue;
      group.sort((a, b) {
        final code = a.code.compareTo(b.code);
        return code != 0 ? code : a._orderKey.compareTo(b._orderKey);
      });
      diagnostics.addAll(group);
      yield null;
    }
  }

  void id(String value) {
    if (!ProjectLimits.identifier.hasMatch(value))
      add('invalid_id', Msg.invalidIdentifier(value));
    if (!ids.add(value)) add('duplicate_id', Msg.repeatedIdentifier(value));
  }

  bool text(String value, int max, {bool required = false}) =>
      value.length <= max &&
      !value.contains('\u0000') &&
      (!required || value.trim().isNotEmpty);
  bool positive(double n) =>
      n.isFinite && n > 0 && n <= ProjectLimits.maxCoordinate;
  bool point(Vec2 p) =>
      p.x.isFinite &&
      p.y.isFinite &&
      p.x.abs() <= ProjectLimits.maxCoordinate &&
      p.y.abs() <= ProjectLimits.maxCoordinate;
  bool rotation(double r) => r == 0 || r == 90 || r == 180 || r == 270;
  bool dimensions(DimensionsMm? d) =>
      d == null ||
      [d.width, d.height, d.depth].every((v) => v == null || positive(v));
  bool rect(RectUnits r) =>
      point(r.topLeft) && positive(r.width) && positive(r.height);

  Iterable<void> structure({bool beforePlacement = false}) sync* {
    id(project.id);
    try {
      checkLibrary(project.customSymbols);
      for (final d in project.blockDefinitions) {
        id(d.revisionId);
      }
      for (final page in project.pages) {
        for (final b in page.blocks) {
          id(b.id);
        }
      }
      yield* validateBlockSteps(project);
      yield* validateFrameSteps(project);
      if (project.sheetTemplates.length > ProjectLimits.maxPages) {
        add('limit_exceeded', Msg.invalidSheetTemplate);
      }
      final profileNames = <(SheetType, String)>{};
      if (project.sheetProfiles.length > ProjectLimits.maxPages) {
        add('limit_exceeded', Msg.invalidSheetProfile);
      }
      for (final profile in project.sheetProfiles) {
        id(profile.id);
        if (!text(profile.name, 200, required: true) ||
            !profileNames.add((
              profile.base,
              profile.name.trim().toLowerCase(),
            )) ||
            SheetType.values.any(
              (t) => t.name == profile.id && t != profile.base,
            ) ||
            (profile.analysed &&
                (!profile.base.electrical || profile.graphicsOnly))) {
          add('invalid_sheet_profile', Msg.invalidSheetProfile);
        }
      }
      final names = <String>{};
      for (final template in project.sheetTemplates) {
        id(template.id);
        if (!names.add(template.name.trim().toLowerCase())) {
          add('duplicate_sheet_template', Msg.invalidSheetTemplate);
        }
        requireValidProject(template.content);
      }
      for (final section in project.sections) {
        id(section.id);
      }
      final tree = SectionTree(project.sections, project.pageSeparator);
      for (final sheet in project.pages) {
        // An issued number survives unlocking until the next numbering operation.
        tree.fullNumber(sheet.sectionId);
      }
    } on EcadException catch (error) {
      add(error.code, error.text);
    }
    if (!text(project.name, 200, required: true) ||
        !text(project.description, 8192))
      add('invalid_metadata', Msg.projectRequiresABoundedNameAndDescription);
    if (!Languages.supported.contains(project.documentLanguage)) {
      add('invalid_language', Msg.invalidLanguage);
    }
    if (project.revision < 0 || project.revision > ProjectLimits.maxRevision)
      add('invalid_revision', Msg.projectRevisionIsOutOfRange);
    if (project.pages.isEmpty || project.pages.length > ProjectLimits.maxPages)
      add(
        'invalid_page_count',
        Msg.aProjectRequires1Sheets(ProjectLimits.maxPages),
      );
    yield null;
    final terminalCount = project.components.fold<int>(
      0,
      (n, c) => n + (c.electrical?.terminals.length ?? 0),
    );
    yield null;
    final portCount = project.pages.fold<int>(
      0,
      (n, s) =>
          n +
          s.devices.fold<int>(
            0,
            (n, d) =>
                n +
                switch (d.symbol) {
                  BuiltinSymbolSpec(:final bindings) => bindings.length,
                  PortBlockSpec(:final ports) => ports.length,
                  TerminalSymbolSpec(:final sides) => sides.length,
                },
          ),
    );
    yield null;
    final terminalRefs = project.components.fold<int>(
      0,
      (n, c) =>
          n +
          (c.electrical?.functions.fold<int>(
                0,
                (n, f) => n + f.terminalIds.length,
              ) ??
              0),
    );
    yield null;
    if (terminalRefs > ProjectLimits.maxTerminalReferences ||
        project.articles.length > ProjectLimits.maxArticles ||
        project.electricalLinks.bridges.length > ProjectLimits.maxTerminals ||
        project.electricalLinks.pairs.length >
            ProjectLimits.maxComponents ~/ 2 ||
        project.components.length > ProjectLimits.maxComponents ||
        project.mountingLayouts.length > ProjectLimits.maxPages ||
        project.continuationLinks.length > ProjectLimits.maxDevices ||
        terminalCount > ProjectLimits.maxTerminals ||
        portCount > ProjectLimits.maxPorts ||
        project.components.any(
          (c) =>
              (c.electrical?.terminals.length ?? 0) > 256 ||
              (c.electrical?.functions.length ?? 0) > 64,
        ) ||
        project.pages.any(
          (s) => s.devices.any(
            (d) => switch (d.symbol) {
              BuiltinSymbolSpec(:final bindings) => bindings.length > 256,
              PortBlockSpec(:final ports) => ports.length > 256,
              TerminalSymbolSpec() => false,
            },
          ),
        ) ||
        project.mountingLayouts.fold<int>(0, (n, l) => n + l.itemCount) >
            ProjectLimits.maxDevices ||
        project.pages.fold<int>(0, (n, s) => n + s.corners.length) >
            ProjectLimits.maxDevices ||
        project.pages.fold<int>(0, (n, s) => n + s.continuations.length) >
            ProjectLimits.maxDevices ||
        project.pages.fold<int>(0, (n, s) => n + s.devices.length) >
            ProjectLimits.maxDevices ||
        project.pages.fold<int>(0, (n, s) => n + s.wires.length) >
            ProjectLimits.maxWires ||
        project.pages.fold<int>(0, (n, s) => n + s.graphics.length) >
            ProjectLimits.maxGraphics) {
      add('limit_exceeded', Msg.projectExceedsDomainCollectionLimits);
      return;
    }
    yield null;
    var imageChars = 0;
    for (final article in project.articles) {
      yield null;
      validateArticle(article);
      for (final file in article.attachments.files) {
        imageChars += file.encodedLength;
        if (imageChars > ProjectLimits.maxTotalImageBase64Chars) {
          add('limit_exceeded', Msg.projectExceedsPathOrImageLimits);
          return;
        }
      }
    }
    if (project.articles.any((a) => !a.composition.isEmpty)) {
      try {
        _articleRelations = ArticleRelations(project);
      } on ArticleRelationError catch (error) {
        add(error.code, error.text, articleId: error.articleId);
      }
    }
    for (final article in ArticleCatalog(project).duplicateLeaders) {
      yield null;
      add(
        'duplicate_article_code',
        Msg.duplicateArticleCode(article.partNumber!.trim()),
        warning: true,
        articleId: article.id,
      );
    }
    final designations = <String>{};
    final componentKeys = <String>{};
    final cableNames = <String>{};
    final positions = <(String, int)>{};
    final reserves = <String, int>{};
    for (final strip in project.terminalStrips) {
      id(strip.id);
      if (!validStructure(strip.reference.context) ||
          !validReferenceSegment(strip.reference.localDesignation)) {
        add('invalid_structure', Msg.terminalStripReferenceIsInvalid);
      }
      if (!designations.add(designationKey(strip.reference.full))) {
        add(
          'duplicate_designation',
          Msg.terminalStripDesignationIsRepeated(strip.reference.full),
        );
      }
    }
    for (final component in project.components) {
      yield null;
      validateComponent(component);
      if (component.terminal case final assignment?) {
        if (assignment.installedReserve &&
            reserves.update(
                  assignment.stripId,
                  (n) => n + 1,
                  ifAbsent: () => 1,
                ) >
                TerminalAssignment.maxInstalledReserves) {
          add(
            'terminal_reserve_limit',
            Msg.terminalReserveLimit,
            componentId: component.id,
          );
        }
        final order = assignment.order;
        if (order != null &&
            (order < 1 ||
                order > ProjectLimits.maxRevision ||
                !positions.add((assignment.stripId, order)))) {
          add(
            'invalid_terminal_order',
            Msg.invalidStripOrder,
            componentId: component.id,
          );
        }
        for (final f
            in component.electrical?.functions ?? const <ComponentFunction>[]) {
          if (f.level == 1) continue;
          final key = resolver.sourceDesignation(component, functionId: f.id);
          if (!designations.add(designationKey(key))) {
            add(
              'duplicate_designation',
              Msg.componentDesignationIsRepeated(key),
              componentId: component.id,
            );
          }
        }
      }
      final designation = designationKey(resolver.sourceDesignation(component));
      if (component.glandHoles != 1 &&
          (!component.canBeCableGland ||
              component.glandHoles < 1 ||
              component.glandHoles > 1024)) {
        add(
          'invalid_gland_holes',
          Msg.cableGlandSize,
          componentId: component.id,
        );
      }
      if (component.cable case final cable?) {
        _validateCable(component, cable);
        final key =
            component.reference == null && !designation.startsWith('-')
                ? '-$designation'
                : designation;
        if (designation.isNotEmpty && !cableNames.add(key)) {
          add(
            'duplicate_cable_designation',
            Msg.duplicateCableDesignation(
              resolver.sourceDesignation(component),
            ),
            componentId: component.id,
          );
        }
        continue;
      }
      if (designation.isNotEmpty &&
          (!designations.add(designation) ||
              !componentKeys.add(resolver.componentDesignationKey(component))))
        add(
          'duplicate_designation',
          Msg.componentDesignationIsRepeated(
            resolver.sourceDesignation(component),
          ),
          componentId: component.id,
        );
    }
    if (!project.electricalLinks.isEmpty) {
      try {
        final links = LinkIndex(project);
        for (final pin in links.missing) {
          add(
            'missing_connector_pin',
            Msg.missingConnectorPin(pin.name),
            componentId: pin.componentId,
            warning: true,
          );
        }
      } on EcadException catch (e) {
        add(e.code, e.text);
      }
    }
    final visited = <String>{};
    for (final component in project.components) {
      yield null;
      final path = <String>{};
      Component? current = component;
      while (current != null && !visited.contains(current.id)) {
        if (!path.add(current.id)) {
          add(
            'procurement_cycle',
            Msg.includedSupplyReferencesFormACycle,
            componentId: component.id,
          );
          break;
        }
        current =
            resolver.components[current.procurement.includedInComponentId];
      }
      visited.addAll(path);
    }
    if (!text(project.continuationFormat, 200, required: true)) {
      add('invalid_metadata', Msg.invalidContinuationFormat);
    }
    final linkLabels = <(String, String)>{};
    for (final link in project.continuationLinks) {
      id(link.id);
      if (!text(link.label, 200, required: true) || !text(link.scope, 200))
        add('invalid_metadata', Msg.continuationRequiresABoundedLabel);
      if (!linkLabels.add(link.key))
        add(
          'duplicate_link_label',
          Msg.continuationLabelIsRepeated(link.label),
        );
    }
    yield* validateMounting();
    yield* _validateHarnesses();
    final numbers = <String>{};
    final pageLabels = <String>{};
    var segments = 0;
    for (final sheet in project.pages) {
      yield null;
      yield* validateSheet(sheet);
      if (sheet.document case final doc?) {
        imageChars += doc.encodedLength;
        if (sheet.type != SheetType.form ||
            sheet.graphics.length != 1 ||
            sheet.graphics.single.kind != DrawingKind.text ||
            sheet.graphics.single.text != doc.name) {
          add(
            'invalid_sheet_document',
            Msg.invalidSheetDocument,
            sheetId: sheet.id,
          );
        }
      }
      final number = pageDesignationKey(sheet);
      if (!numbers.add(number) ||
          !pageLabels.add(referenceKey(fullPageDesignation(sheet))))
        add(
          'duplicate_sheet_number',
          Msg.sheetNumberIsRepeated(fullPageDesignation(sheet)),
          sheetId: sheet.id,
        );
      final layerNames = <String>{};
      final layerIds = <String>{};
      if (sheet.drawingLayers.length > DrawingLayer.maxLayers ||
          sheet.drawingLayers.any(
            (layer) =>
                !layer.valid ||
                !layerIds.add(layer.id) ||
                !layerNames.add(layer.name.trim().toLowerCase()),
          ) ||
          !sheet.canEditLayer(sheet.activeLayerId) ||
          sheet.graphics.any(
            (g) =>
                g.layerId.isNotEmpty && sheet.drawingLayer(g.layerId) == null,
          )) {
        add('invalid_layer', Msg.invalidDrawingLayer, sheetId: sheet.id);
      }
      for (final graphic in sheet.graphics) {
        yield null;
        id(graphic.id);
        if (graphic.cableId case final key?) {
          if (!project.analyses(sheet) ||
              resolver.components[key]?.cable == null) {
            add(
              'invalid_cable_line',
              Msg.cableLineInvalid,
              sheetId: sheet.id,
              graphicId: graphic.id,
            );
          }
        }
        segments += graphic.path.length;
        imageChars += graphic.imageData.length;
        if (segments > ProjectLimits.maxTotalPathSegments ||
            imageChars > ProjectLimits.maxTotalImageBase64Chars) {
          add('limit_exceeded', Msg.projectExceedsPathOrImageLimits);
          return;
        }
        try {
          requireValidDrawingElement(graphic);
        } on EcadException catch (e) {
          add(e.code, e.text, sheetId: sheet.id, graphicId: graphic.id);
        }
      }
    }
    if (!beforePlacement &&
        _coreCount > 0 &&
        !diagnostics.any((d) => d.severity == DiagnosticSeverity.error)) {
      try {
        yield* CableAssignments(project).prepare();
      } on EcadException catch (e) {
        add(e.code, e.text);
      }
    }
    if (!beforePlacement &&
        project.harnesses.isNotEmpty &&
        !diagnostics.any((d) => d.severity == DiagnosticSeverity.error)) {
      final index = HarnessIndex(project);
      yield* index.assignments.wires.prepare();
      final paths = <WireNumberTarget>{};
      for (final h in project.harnesses) {
        for (final w in h.wires) {
          if (index.resolve(w) case final target? when !paths.add(target)) {
            add(harnessWireTaken.code, harnessWireTaken.text);
          }
        }
        yield null;
      }
    }
    validateBlockWiring(project.pages);
    if (project.wireNumbers != null &&
        !diagnostics.any((d) => d.severity == DiagnosticSeverity.error)) {
      try {
        yield* WireNumbering(project).validateSteps();
      } on EcadException catch (e) {
        add(e.code, e.text);
      }
    }
    for (final report in project.pages.where((s) => s.report != null)) {
      for (final sheet in project.pages) {
        if (sheet.id != report.id && isReportContinuation(report, sheet))
          add(
            'reserved_sheet_number',
            Msg.sheetNumberIsReservedForReportContinuation(
              fullPageDesignation(sheet),
            ),
            sheetId: sheet.id,
          );
      }
    }
  }

  void validateArticle(Article a) {
    if (!project.propertyBook.validBag(a.properties, PropertyScope.article))
      add('invalid_property', Msg.propertyReferenced, articleId: a.id);
    id(a.id);
    if (!text(a.name, 200, required: true) ||
        !text(a.manufacturer ?? '', 200) ||
        !text(a.partNumber ?? '', 200) ||
        !text(a.specification, 8192) ||
        !text(a.note, 8192))
      add(
        'invalid_metadata',
        Msg.articleTextExceedsFormatLimits,
        articleId: a.id,
      );
    if (a.massKg != null && !_distance(a.massKg!))
      add('invalid_mass', Msg.invalidMass, articleId: a.id);
    if (a.ductAreaMm2 case final area?) {
      final size = a.dimensionsMm;
      if (a.unit != QuantityUnit.metre ||
          !positive(area) ||
          area > (size?.width ?? 0) * (size?.depth ?? 0) ||
          a.cableDiameterMm != null) {
        add('invalid_duct_article', Msg.ductArticleInvalid, articleId: a.id);
      }
    }
    if (a.cableDiameterMm case final diameter?) {
      if (a.unit != QuantityUnit.metre || !positive(diameter)) {
        add(
          'invalid_cable_diameter',
          Msg.cableDiameterInvalid,
          articleId: a.id,
        );
      }
    }
    if (!dimensions(a.dimensionsMm))
      add(
        'invalid_dimensions',
        Msg.articleDimensionsMustBePositiveFiniteMm,
        articleId: a.id,
      );
    if (a.sourceUrl != null) {
      final uri = Uri.tryParse(a.sourceUrl!);
      if (!text(a.sourceUrl!, 2048) ||
          uri == null ||
          !['https', 'http'].contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty)
        add(
          'invalid_source_url',
          Msg.articleSourceMustBeAnHttpS,
          articleId: a.id,
        );
    }
    if (!a.validPackSize) {
      add('invalid_pack_size', Msg.invalidArticlePackSize, articleId: a.id);
    }
    if (!a.complete) {
      add(
        'incomplete_article',
        switch ((a.missingManufacturer, a.missingPartNumber)) {
          (true, true) => Msg.articleLacksManufacturerAndPartNumber(a.name),
          (true, false) => Msg.articleLacksManufacturer(a.name),
          _ => Msg.articleLacksPartNumber(a.name),
        },
        articleId: a.id,
        warning: true,
      );
    }
  }

  Iterable<void> _validateHarnesses() sync* {
    if (project.harnesses.isEmpty) return;
    final names = <String>{}, used = <String>{};
    if (project.harnesses.length > ProjectLimits.maxComponents)
      add('limit_exceeded', Msg.invalidHarness);
    for (final h in project.harnesses) {
      yield null;
      for (final key in h.ids) {
        id(key);
      }
      final branches = <String>{};
      final ends = <String, Set<String>>{};
      final labels = <String>{};
      if (!CableAssignments.validName(h.name, names) ||
          h.wires.isEmpty ||
          h.wires.length > WireHarness.maxWires ||
          h.branches.length > WireHarness.maxBranches)
        add('invalid_harness', Msg.invalidHarness);
      for (final w in h.wires) {
        if (!used.add(w.wireId))
          add(harnessWireTaken.code, harnessWireTaken.text);
        if (!Wire.validLabel(w.wireId, 1024) ||
            w.connection.from.ownerId == w.connection.to.ownerId ||
            w.minimumMm < 0 ||
            w.minimumMm > WireHarness.maxLengthMm)
          add('invalid_harness', Msg.invalidHarness);
        for (final ref in w.ends) {
          (ends[ref.ownerId] ??= {}).add(w.wireId);
        }
      }
      for (final b in h.branches) {
        yield null;
        if (!branches.add(b.ownerId) ||
            !ProjectLimits.identifier.hasMatch(b.ownerId) ||
            !CableAssignments.validName(b.name, labels) ||
            b.lengthMm < 1 ||
            b.lengthMm > WireHarness.maxLengthMm) {
          add('invalid_harness_branch', Msg.invalidHarnessBranch);
        }
        final kinds = <(HarnessPartKind, String?)>{};
        for (final part in b.parts) {
          final wire = part.wireId;
          if (!kinds.add((part.kind, wire)) ||
              resolver.articles[part.articleId]?.unit != part.kind.unit ||
              (part.kind == HarnessPartKind.termination
                  ? wire == null || ends[b.ownerId]?.contains(wire) != true
                  : wire != null) ||
              part.count < 1 ||
              part.count > 10000 ||
              part.kind != HarnessPartKind.fixing && part.count != 1) {
            add('invalid_harness_part', Msg.invalidHarnessPart);
          }
        }
      }
      if (!branches.containsAll(ends.keys))
        add('invalid_harness_branch', Msg.invalidHarnessBranch);
    }
  }

  Iterable<void> harnessWarnings() sync* {
    if (project.harnesses.isEmpty) return;
    final index = HarnessIndex(project);
    yield* index.prepare();
    for (final h in project.harnesses) {
      final view = index.topology(h);
      for (final wire in view.stale) {
        diagnostics.add(
          Diagnostic(
            severity: DiagnosticSeverity.warning,
            code: 'stale_harness_wire',
            text: Msg.staleHarnessWire(h.name, wire.wireId),
            sourceKey: '${h.id}/${wire.wireId}',
            orderKey: wire.wireId,
          ),
        );
        yield null;
      }
      for (final branch in h.branches) {
        if (view.problem(branch) case final problem?) {
          diagnostics.add(
            Diagnostic(
              severity: DiagnosticSeverity.warning,
              code: problem.code,
              text: problem.text,
              sourceKey: branch.id,
              orderKey: branch.id,
            ),
          );
        }
        yield null;
      }
    }
  }

  void _validateCable(Component c, CableSpec cable) {
    void error(String code, CoreText message) =>
        add(code, message, componentId: c.id);
    if (c.kind != ComponentKind.material ||
        c.usage != ComponentUsage.installed ||
        c.quantity.unit != QuantityUnit.metre) {
      error('invalid_cable_material', Msg.invalidCableMaterial);
    }
    final local =
        c.reference?.localDesignation ??
        (c.designation ?? '').replaceFirst(RegExp(r'^-'), '');
    if (!validReferenceSegment(local) || RegExp(r'\s').hasMatch(local)) {
      error('invalid_cable_designation', Msg.invalidCableDesignation);
    }
    if (!text(cable.type, 200, required: true)) {
      error('invalid_cable_type', Msg.invalidCableType);
    }
    _coreCount += cable.coreCount;
    if (_coreCount > ProjectLimits.maxTerminals)
      error('limit_exceeded', Msg.cableCapacity);
    if (cable.cores != null && cable.rows.length != cable.coreCount)
      error('cable_capacity', Msg.cableCapacity);
    final names = <String>{};
    for (final key in cable.ids) {
      id(key);
    }
    for (final row in cable.rows) {
      if (!CableAssignments.validName(row.name, names))
        error('invalid_core_name', Msg.cableCoreNames);
    }
    if (cable.coreCount < 1 || cable.coreCount > CableSpec.maxCores) {
      error('invalid_core_count', Msg.invalidCoreCount);
    }
    for (final end in [cable.from, cable.to]) {
      if (end.externalTarget case final label?) {
        if (end.componentId != null || !text(label, 200, required: true)) {
          error('invalid_cable_end', Msg.invalidCableEnd);
        }
      }
      if (end.componentId case final id?) {
        if (resolver.components[id]?.canTerminateCable != true) {
          error('invalid_cable_target', Msg.invalidCableTarget(id));
        }
      }
      if (end.glandComponentId case final id?) {
        final gland = resolver.components[id];
        if (gland == null || !gland.canBeCableGland) {
          error('invalid_cable_gland', Msg.invalidCableGland(id));
        } else if (end.glandHole < 1 ||
            end.glandHole > gland.glandHoles ||
            !_occupiedHoles.add((id, end.glandHole))) {
          error('occupied_gland_hole', Msg.cableGlandTaken);
        }
      } else if (end.glandHole != 1) {
        error('invalid_gland_hole', Msg.cableGlandTaken);
      }
    }
  }

  bool validComponentText(Component c) =>
      text(c.description, ProjectLimits.maxComponentDescription) &&
      text(c.note, 8192);

  void validateComponent(Component c) {
    if (!project.propertyBook.validBag(c.properties, PropertyScope.component))
      add('invalid_property', Msg.propertyReferenced, componentId: c.id);
    if (c.designationClass != null &&
        !DesignationProfile.classes.contains(c.designationClass)) {
      add(
        'invalid_designation_profile',
        Msg.invalidDesignationProfile,
        componentId: c.id,
      );
    }
    id(c.id);
    final q = c.quantity.baseUnits;
    if (q != null && (q <= 0 || q > Quantity.maxBaseUnits))
      add(
        'invalid_quantity',
        Msg.componentQuantityMustBePositiveOrUnspecified,
        componentId: c.id,
      );
    if (c.kind == ComponentKind.physical &&
        (q != 1 || c.quantity.unit != QuantityUnit.piece))
      add(
        'physical_quantity',
        Msg.aPhysicalComponentIsExactlyOnePiece,
        componentId: c.id,
      );
    if (!text(
          c.reference?.localDesignation ??
              c.terminal?.number ??
              c.designation ??
              '',
          64,
          required: c.kind == ComponentKind.physical,
        ) ||
        !validComponentText(c) ||
        !text(c.location, ProjectLimits.maxComponentLocation))
      add(
        'invalid_metadata',
        Msg.componentTextIsInvalidOrItsDesignation,
        componentId: c.id,
      );
    if (c.reference case final ref?) {
      if (!validStructure(ref.context) ||
          !validReferenceSegment(ref.localDesignation)) {
        add(
          'invalid_structure',
          Msg.componentReferenceContainsAnInvalidSegment,
          componentId: c.id,
        );
      }
    }
    if (c.terminal case final terminal?) {
      final functions = c.electrical?.functions ?? const <ComponentFunction>[];
      final levels = <int>{};
      for (final f in functions) {
        if (!levels.add(f.level)) {
          add(
            'duplicate_terminal_level',
            Msg.duplicateTerminalLevel(resolver.sourceDesignation(c), f.level),
            componentId: c.id,
            functionId: f.id,
          );
        }
      }
      for (final f in functions) {
        if (f.level > 1 &&
            f.level <= TerminalAssignment.maxLevel &&
            !levels.contains(f.level - 1)) {
          add(
            'missing_terminal_level',
            Msg.missingTerminalLevel(f.level, resolver.sourceDesignation(c)),
            componentId: c.id,
            functionId: f.id,
            warning: true,
          );
        }
      }
      if (c.reference != null ||
          c.kind != ComponentKind.physical ||
          functions.isEmpty ||
          c.electrical?.terminals.length != functions.length ||
          functions.any((f) => f.terminalIds.length != 1) ||
          functions.map((f) => f.terminalIds.single).toSet().length !=
              functions.length ||
          project.terminalStripById(terminal.stripId) == null ||
          !validReferenceSegment(terminal.number) ||
          terminal.connectionPoints.keys
              .toSet()
              .difference(PortSide.values.map((s) => s.name).toSet())
              .isNotEmpty ||
          terminal.connectionPoints.values.any(
            (v) => !validReferenceSegment(v),
          ) ||
          terminal.connectionPoints.values.map(referenceKey).toSet().length !=
              terminal.connectionPoints.length) {
        add('invalid_terminal', Msg.invalidStripTerminal, componentId: c.id);
      }
    }
    final article = resolver.articles[c.articleId];
    if (c.valueArticleId != null &&
        !resolver.articles.containsKey(c.valueArticleId))
      add(
        'missing_article',
        Msg.componentReferencesAnUnknownArticle,
        componentId: c.id,
      );
    if (article != null && article.unit != c.quantity.unit)
      add(
        'unit_mismatch',
        Msg.componentAndArticleUnitsDiffer,
        componentId: c.id,
      );
    if (article != null && !article.composition.isEmpty) {
      _fit(article, c);
      if (q != null && q > 0 && q <= Quantity.maxBaseUnits) {
        try {
          _articleRelations?.checkQuantity(article.id, q);
        } on ArticleRelationError catch (error) {
          add(error.code, error.text, componentId: c.id, articleId: article.id);
        }
      }
    }
    if (c.propertyArticleId != null && !c.auxiliaryOnly ||
        c.auxiliaryOnly &&
            (c.kind != ComponentKind.physical || c.articleId != null)) {
      add(
        'invalid_auxiliary_component',
        Msg.invalidAuxiliaryComponent,
        componentId: c.id,
      );
    }
    if (c.articleId == null && !c.auxiliaryOnly)
      add(
        'unassigned_article',
        Msg.componentHasNoArticle,
        warning: true,
        componentId: c.id,
      );
    if (q == null)
      add(
        'unknown_quantity',
        Msg.materialQuantityIsUnspecified,
        warning: true,
        componentId: c.id,
      );
    final parentId = c.procurement.includedInComponentId;
    if (c.procurement.source == ProcurementSource.included) {
      if (parentId == null ||
          parentId == c.id ||
          !resolver.components.containsKey(parentId))
        add(
          'invalid_procurement',
          Msg.includedSupplyRequiresAnotherExistingComponent,
          componentId: c.id,
        );
    } else if (parentId != null) {
      add(
        'invalid_procurement',
        Msg.onlyIncludedSupplyMayReferenceAnotherComponent,
        componentId: c.id,
      );
    }
    if (!dimensions(c.mountingSizeOverrideMm) ||
        (c.kind == ComponentKind.material && c.mountingSizeOverrideMm != null))
      add(
        'invalid_dimensions',
        Msg.mountingDimensionsBelongToPhysicalComponentsAnd,
        componentId: c.id,
      );
    final electrical = c.electrical;
    if (electrical == null) return;
    if (c.kind != ComponentKind.physical || c.usage != ComponentUsage.installed)
      add(
        'invalid_electrical_model',
        Msg.onlyInstalledPhysicalComponentsMayHaveElectrical,
        componentId: c.id,
      );
    final terminals = electrical.terminals.map((t) => t.id).toSet();
    final names = <String, String>{};
    for (final terminal in electrical.terminals) {
      id(terminal.id);
      if (!text(terminal.designation, 64, required: true) ||
          !text(terminal.signal, 200))
        add(
          'invalid_metadata',
          Msg.invalidTerminalData(terminal.id),
          componentId: c.id,
        );
      final name = terminal.designation.trim();
      final key = name.toLowerCase();
      if (names[key] case final first?) {
        add(
          'duplicate_terminal_designation',
          Msg.duplicateTerminalDesignation(name, first, terminal.id),
          componentId: c.id,
        );
      } else {
        names[key] = terminal.id;
      }
    }
    final users = <String, List<String>>{};
    for (final function in electrical.functions) {
      id(function.id);
      if (function.terminalLevel != null &&
          (c.terminal == null ||
              function.level < 1 ||
              function.level > TerminalAssignment.maxLevel)) {
        add(
          'invalid_terminal_level',
          Msg.invalidTerminalLevel,
          componentId: c.id,
          functionId: function.id,
        );
      }
      if (function.missingSymbol case final missing?) {
        add(
          'missing_symbol',
          Msg.missingCatalogSymbol(missing),
          functionId: function.id,
          componentId: c.id,
        );
      }
      if (!text(function.name, 200, required: true))
        add(
          'invalid_metadata',
          Msg.functionRequiresABoundedName,
          componentId: c.id,
          functionId: function.id,
        );
      void invalidTerminal(CoreText text) => add(
        'invalid_function_terminals',
        text,
        componentId: c.id,
        functionId: function.id,
      );
      if (function.terminalIds.length > 256) {
        invalidTerminal(Msg.functionTerminalLimit(256));
      }
      final seen = <String>{};
      for (final terminalId in function.terminalIds) {
        if (!seen.add(terminalId)) {
          invalidTerminal(Msg.duplicateFunctionTerminal(terminalId));
        } else if (!terminals.contains(terminalId)) {
          invalidTerminal(Msg.unknownFunctionTerminal(terminalId));
        } else {
          (users[terminalId] ??= []).add(function.id);
        }
      }
    }
    for (final entry in users.entries) {
      if (entry.value.length < 2) continue;
      final ids = entry.value..sort();
      for (final second in ids.skip(1)) {
        add(
          'shared_function_terminal',
          Msg.sharedFunctionTerminal(ids.first, second, entry.key),
          warning: true,
          componentId: c.id,
          functionId: second,
          orderKey: '${c.id}\u0000${entry.key}\u0000$second',
        );
      }
    }
  }

  void validateBlockWiring(Iterable<Sheet> sheets) {
    if (diagnostics.any((d) => d.severity == DiagnosticSeverity.error)) return;
    final partial = <String>{};
    final components = <String>{};
    for (final s in sheets) {
      if (!project.analyses(s)) continue;
      for (final d in s.devices) {
        if (d.mode != OccurrenceMode.wiring || d.symbol is! PortBlockSpec)
          continue;
        final function = resolver.components[d.componentId]?.electrical
            ?.functionById(d.functionId);
        if (function != null && isBlockCutout(d, function)) {
          partial.add(d.id);
          components.add(d.componentId);
        }
      }
    }
    if (partial.isEmpty) return;
    final wired = <(String, String), String>{};
    for (final sheet in sheets) {
      if (!project.analyses(sheet) ||
          !sheet.devices.any((d) => components.contains(d.componentId)))
        continue;
      final used = {
        for (final w in LineWiring(project).wires(sheet)) ...[w.from, w.to],
      };
      for (final device in sheet.devices) {
        if (device.mode != OccurrenceMode.wiring ||
            !components.contains(device.componentId))
          continue;
        final terminals = {
          for (final p in resolver.ports(device))
            if (used.contains(p.ref)) p.node.terminalId!,
        };
        for (final id in terminals) {
          final previous = wired.putIfAbsent((
            device.componentId,
            id,
          ), () => device.id);
          if (previous != device.id &&
              (partial.contains(previous) || partial.contains(device.id))) {
            add(
              'cutout_terminal_connected',
              Msg.cutoutTerminalConnected(id, previous),
              sheetId: sheet.id,
              componentId: device.componentId,
              functionId: device.functionId,
              deviceId: device.id,
            );
          }
        }
      }
    }
  }

  void validateDevice(Sheet sheet, Device d) {
    if (!project.propertyBook.validBag(
          d.properties,
          PropertyScope.occurrence,
        ) ||
        !project.propertyBook.validLayout(d.captionOverride))
      add(
        'invalid_property',
        Msg.propertyReferenced,
        deviceId: d.id,
        sheetId: sheet.id,
      );
    void issue(String code, CoreText text, {Vec2? position}) => add(
      code,
      text,
      sheetId: sheet.id,
      componentId: d.componentId,
      functionId: d.functionId,
      deviceId: d.id,
      position: position,
    );

    id(d.id);
    if (checkMain &&
        d.isMainFunction &&
        resolver.mainOccurrence(d.componentId)?.device.id != d.id) {
      issue('duplicate_main_function', Msg.aComponentCanHaveOnlyOneMain);
    } else if (checkMain &&
        d.preferred &&
        !_preferred.add((d.componentId, d.functionId))) {
      issue('duplicate_preferred_occurrence', Msg.duplicatePreferredOccurrence);
    }
    if (!point(d.position) || !rotation(d.rotation))
      issue('invalid_geometry', Msg.occurrenceRequiresAFinitePositionAndA);
    final component = resolver.components[d.componentId];
    final function = component?.electrical?.functionById(d.functionId);
    if (component == null)
      issue('missing_component', Msg.occurrenceReferencesAnUnknownComponent);
    if (component != null &&
        (component.kind != ComponentKind.physical ||
            component.usage != ComponentUsage.installed))
      issue(
        'invalid_occurrence',
        Msg.onlyInstalledPhysicalComponentsMayAppearIn,
      );
    if (function == null)
      issue('missing_function', Msg.occurrenceReferencesAnUnknownFunctionInIts);
    final article = resolver.articles[component?.articleId];
    if (component != null && article != null) {
      final fit = _fit(article, component);
      if (fit != null && !fit.matchesDevice(d)) {
        final error = fit.mismatch(d.functionId);
        issue(error.code, error.text);
      }
    }
    final boundPorts = <String>{};
    void bind(
      String portId,
      String terminalId, {
      bool known = true,
      bool split = false,
    }) {
      boundPorts.add(portId);
      if (!known) {
        issue(
          'invalid_port_binding',
          Msg.unknownCataloguePort(portId, terminalId),
        );
      } else if (function != null &&
          !function.terminalIds.contains(terminalId)) {
        issue(
          'invalid_port_binding',
          Msg.invalidFunctionPortBinding(portId, terminalId),
        );
      } else if (split) {
        issue(
          'invalid_port_binding',
          Msg.inconsistentFeedthroughBinding(portId, terminalId),
        );
      }
    }

    switch (d.symbol) {
      case TerminalSymbolSpec(:final sides, :final terminalId):
        if (component?.terminal == null ||
            sides.any(
              (s) => !component!.terminal!.connectionPoints.containsKey(s.name),
            )) {
          issue(
            'invalid_terminal',
            Msg.terminalSymbolRequiresAPhysicalTerminalAnd,
          );
        }
        for (final side in sides) {
          bind(side.name, terminalId);
        }
      case BuiltinSymbolSpec(resolvedKind: null, :final kindName):
        issue(
          'missing_symbol',
          Msg.missingCatalogSymbol(kindName),
          position: d.position,
        );
        return;
      case BuiltinSymbolSpec(:final kind, bindings: final map):
        final definition = d.symbolDrawing;
        if (d.snapshot case final snapshot?) {
          if (snapshot.kind != kind)
            issue('invalid_symbol', Msg.invalidCustomSymbol);
          if (!_symbolKeys.contains(snapshot.key))
            add(
              'missing_project_symbol',
              Msg.symbolSnapshotOnly(snapshot.key),
              warning: true,
              sheetId: sheet.id,
              deviceId: d.id,
              position: d.position,
            );
        }
        if (definition.isLogical)
          issue('logical_symbol', Msg.useAContinuationMarkerForLogicalSymbols);
        final expected = definition.ports.map((p) => p.id).toSet();
        final assignment = component?.terminal;
        if (definition.isTerminal &&
            assignment != null &&
            !expected.every(assignment.connectionPoints.containsKey)) {
          issue('invalid_terminal', Msg.terminalIsMissingConnectionPointNames);
        }
        for (final portId in expected) {
          if (!map.containsKey(portId)) {
            issue('invalid_port_binding', Msg.missingCatalogueBinding(portId));
          }
        }
        final split = definition.isFeedthrough && map.values.toSet().length > 1;
        for (final MapEntry(key: portId, value: terminalId) in map.entries) {
          bind(
            portId,
            terminalId,
            known: expected.contains(portId),
            split: split,
          );
        }
      case PortBlockSpec(:final width, :final height, :final ports):
        if (!positive(width) || !positive(height))
          issue('invalid_geometry', Msg.blockDimensionsMustBePositive);
        final positions = <(PortSide, double, String), String>{};
        for (final p in ports) {
          if (!ProjectLimits.identifier.hasMatch(p.id) ||
              boundPorts.contains(p.id))
            issue('invalid_port', Msg.invalidBlockPortId(p.id));
          final key = (p.side, p.fraction, p.terminalId);
          if (!p.fraction.isFinite || p.fraction <= 0 || p.fraction >= 1) {
            issue('invalid_port_geometry', Msg.invalidBlockPortPosition(p.id));
          } else if (positions[key] case final first?) {
            issue(
              'invalid_port_geometry',
              Msg.overlappingTerminalPorts(first, p.id, p.terminalId),
            );
          } else {
            positions[key] = p.id;
          }
          bind(p.id, p.terminalId);
        }
    }
    for (final portId in d.manualPorts.ids) {
      if (!boundPorts.contains(portId))
        issue('invalid_port', Msg.missingManualPort(portId));
    }
    final labels = d.labels;
    final image = labels.contactImage;
    if (labels.caption != null && !point(labels.caption!) ||
        image != null && labels.automaticImageAnchor != null ||
        (image != null || labels.automaticImageAnchor != null) &&
            d.symbol is TerminalSymbolSpec ||
        labels.imageAnchor != null && !point(labels.imageAnchor!) ||
        labels.number != null &&
            (d.symbol is! TerminalSymbolSpec || !point(labels.number!)) ||
        labels.pins.entries.any(
          (e) =>
              !boundPorts.contains(e.key) ||
              d.symbol is TerminalSymbolSpec ||
              d.pinLabelId(e.key) != e.key ||
              e.value.anchor != null && !point(e.value.anchor!),
        )) {
      issue('invalid_label', Msg.invalidLabelAnchor);
    }
  }

  Iterable<void> validateSheet(Sheet s) sync* {
    var work = 0;
    final profile = project.profileOf(s);
    if ((s.profileId.isNotEmpty && profile == null) ||
        (profile != null &&
            (profile.base != s.type ||
                (profile.graphicsOnly &&
                    (s.devices.isNotEmpty ||
                        s.wires.isNotEmpty ||
                        s.corners.isNotEmpty ||
                        s.continuations.isNotEmpty))))) {
      add('invalid_sheet_profile', Msg.invalidSheetProfile, sheetId: s.id);
    }
    id(s.id);
    if (s.structureAreas.length > StructureArea.limit)
      add('limit_exceeded', Msg.invalidStructureArea, sheetId: s.id);
    for (final area in s.structureAreas) {
      id(area.id);
      if (!area.valid)
        add('invalid_structure_area', Msg.invalidStructureArea, sheetId: s.id);
    }
    if (s.lineSourceId case final source?) {
      final linked = resolver.sheets[source];
      if (!ProjectLimits.identifier.hasMatch(source)) {
        add('invalid_id', Msg.invalidIdentifier(source), sheetId: s.id);
      } else if (linked == null || !s.acceptsLineSource(linked)) {
        add(
          'invalid_line_source',
          Msg.lineInvalidSource(source),
          warning: true,
          sheetId: s.id,
        );
      }
    }
    if (!validStructure(s.structure) ||
        (s.documentCode.isNotEmpty && !validReferenceSegment(s.documentCode))) {
      add(
        'invalid_structure',
        Msg.sheetStructureOrDocumentCodeIsInvalid,
        sheetId: s.id,
      );
    }
    if (!positive(s.width) ||
        !positive(s.height) ||
        !positive(s.paperSizeMm.width) ||
        !positive(s.paperSizeMm.height))
      add(
        'invalid_geometry',
        Msg.sheetAndPaperSizesMustBePositive,
        sheetId: s.id,
      );
    if (!text(s.name, 200, required: true) ||
        !text(s.number, 32, required: true) ||
        (s.sourcePage != null &&
            (s.sourcePage! < 1 || s.sourcePage! > ProjectLimits.maxSourcePage)))
      add(
        'invalid_metadata',
        Msg.sheetMetadataExceedsFormatLimits,
        sheetId: s.id,
      );
    final electrical = s.type.electrical;
    if ((!electrical &&
            (s.corners.isNotEmpty ||
                s.devices.isNotEmpty ||
                s.wires.isNotEmpty ||
                s.continuations.isNotEmpty)) ||
        (s.type == SheetType.nailboard && s.graphics.isNotEmpty) ||
        (s.harnessId != null &&
            (s.type != SheetType.nailboard ||
                project.harnessById(s.harnessId!) == null)) ||
        (s.mountingView != null && s.type != SheetType.cabinetLayout) ||
        (s.report != null && s.type != SheetType.billOfMaterials) ||
        (s.type == SheetType.billOfMaterials &&
            (s.report == null || s.graphics.isNotEmpty)))
      add(
        'incompatible_sheet_content',
        Msg.sheetTypeIsIncompatibleWithItsContent,
        sheetId: s.id,
      );
    if (s.report case final report?) {
      if (report.template?.error(report) case final error?) {
        add('invalid_report', error, sheetId: s.id);
      }
      if (report.showPrices && report.kind != BomReportKind.purchase) {
        add('invalid_report', Msg.pricesRequirePurchase, sheetId: s.id);
      }
      if (!text(report.title, 200) || !text(report.note, 8192))
        add(
          'invalid_metadata',
          Msg.reportTextExceedsFormatLimits,
          sheetId: s.id,
        );
    }
    if (s.mountingView case final view?) {
      if (!resolver.layouts.containsKey(view.layoutId))
        add(
          'missing_layout',
          Msg.viewReferencesAnUnknownMountingLayout,
          sheetId: s.id,
        );
      if (!point(view.originMm) ||
          !rect(view.viewport) ||
          !positive(view.scaleDenominator))
        add(
          'invalid_geometry',
          Msg.mountingViewHasInvalidOriginViewportOr,
          sheetId: s.id,
        );
      if (view.viewport.x < 0 ||
          view.viewport.y < 0 ||
          view.viewport.x + view.viewport.width > s.width ||
          view.viewport.y + view.viewport.height > s.height)
        add(
          'viewport_outside_sheet',
          Msg.mountingViewportExceedsTheSheet,
          warning: true,
          sheetId: s.id,
        );
    }
    for (final d in s.devices) {
      if (++work % 32 == 0) yield null;
      validateDevice(s, d);
    }
    for (final corner in s.corners) {
      if (++work % 32 == 0) yield null;
      id(corner.id);
      if (corner.manualPorts.ids.any((id) => !corner.arms.contains(id))) {
        add('invalid_corner_endpoint', Msg.invalidJunction, sheetId: s.id);
      }
      if (!point(corner.position) ||
          corner.arms.any((arm) => !point(corner.portPosition(arm)!))) {
        add(
          'invalid_geometry',
          Msg.connectionCornerRequiresAFinitePosition,
          sheetId: s.id,
        );
      }
    }
    for (final m in s.continuations) {
      if (++work % 32 == 0) yield null;
      id(m.id);
      if (m.pairGroup case final group?) {
        if (!ProjectLimits.identifier.hasMatch(group)) {
          add('invalid_id', Msg.invalidIdentifier(group), markerId: m.id);
        } else if (_pairCounts.update(
              (m.linkId, group),
              (count) => count + 1,
              ifAbsent: () => 1,
            ) >
            2) {
          add(
            'invalid_continuation_pair',
            Msg.continuationPairTooLarge,
            sheetId: s.id,
            markerId: m.id,
          );
        }
      }
      if (!m.validTextAngles) {
        add('invalid_label', Msg.invalidContinuationTurn, markerId: m.id);
      }
      if (!text(
        m.referenceFormat,
        200,
        required: m.referenceFormat.isNotEmpty,
      )) {
        add('invalid_metadata', Msg.invalidContinuationFormat, markerId: m.id);
      }
      if (m.nameAnchor != null && !point(m.nameAnchor!) ||
          m.referenceAnchor != null && !point(m.referenceAnchor!)) {
        add('invalid_label', Msg.invalidLabelAnchor, markerId: m.id);
      }
      if (!point(m.position))
        add(
          'invalid_geometry',
          Msg.continuationPositionMustBeFinite,
          markerId: m.id,
        );
      if (!resolver.links.containsKey(m.linkId))
        add(
          'missing_link',
          Msg.continuationReferencesAnUnknownLink,
          markerId: m.id,
        );
    }
    final deviceMap = {for (final d in s.devices) d.id: d};
    final markerMap = {for (final m in s.continuations) m.id: m};
    final connections = <(WireEndpoint, WireEndpoint), String>{};
    for (final w in s.wires) {
      if (++work % 32 == 0) yield null;
      id(w.id);
      if (w.crossSectionMm2 case final section? when !positive(section)) {
        add(
          'invalid_metadata',
          Msg.invalidWireCrossSection,
          sheetId: s.id,
          wireId: w.id,
        );
      }
      if (!Wire.validLabel(w.colorCode, ProjectLimits.maxWireColor)) {
        add(
          'invalid_wire_color',
          Msg.invalidWireColor,
          wireId: w.id,
          sheetId: s.id,
        );
      }
      if (!Wire.validLabel(w.wireClass, ProjectLimits.maxWireClass)) {
        add(
          'invalid_wire_class',
          Msg.invalidWireClass,
          wireId: w.id,
          sheetId: s.id,
        );
      }
      if (!w.validRouteGeometry)
        add(
          'invalid_geometry',
          Msg.wireRouteExceedsFormatLimits,
          sheetId: s.id,
          wireId: w.id,
        );
      if (w.from == w.to)
        add('same_endpoint', Msg.wireConnectsAnEndpointToItself, wireId: w.id);
      for (final endpoint in [w.from, w.to]) {
        switch (endpoint) {
          case CornerRef(:final cornerId, :final portId):
            if (s.cornerById(cornerId)?.direction(portId) == null) {
              add(
                'invalid_corner_endpoint',
                Msg.wireReferencesAnUnknownCornerPortOn,
                sheetId: s.id,
                wireId: w.id,
              );
            }
          case TerminalRef(:final deviceId, :final portId):
            final device = deviceMap[deviceId];
            if (device == null) {
              add(
                'missing_device',
                Msg.wireReferencesAnOccurrenceOutsideItsSheet,
                sheetId: s.id,
                wireId: w.id,
              );
            } else if (device.mode != OccurrenceMode.wiring) {
              add(
                'reference_endpoint',
                Msg.referenceOccurrencesCannotAcceptWires,
                sheetId: s.id,
                componentId: device.componentId,
                functionId: device.functionId,
                deviceId: device.id,
                wireId: w.id,
              );
            } else if (device.symbol is BuiltinSymbolSpec &&
                device.kind == null) {
              continue;
            } else if (geometryFor(device).portById(portId) == null) {
              add(
                'invalid_port',
                Msg.wireReferencesUnknownPort(w.id, portId),
                wireId: w.id,
              );
            }
          case ContinuationRef(:final markerId):
            if (!markerMap.containsKey(markerId))
              add(
                'missing_marker',
                Msg.wireReferencesAContinuationOutsideItsSheet,
                sheetId: s.id,
                wireId: w.id,
              );
        }
      }
      final ends = w.orderedEnds;
      final retained = connections[ends];
      if (retained == null) {
        connections[ends] = w.id;
        continue;
      }
      var duplicate = w.id;
      if (w.id.compareTo(retained) < 0) {
        connections[ends] = w.id;
        duplicate = retained;
      }
      add(
        'duplicate_connection',
        Msg.twoWiresConnectTheSameEndpoints,
        warning: true,
        sheetId: s.id,
        wireId: duplicate,
        orderKey:
            '${ends.$1.orderKey}\u0000${ends.$2.orderKey}\u0000$duplicate',
      );
    }
  }

  Iterable<void> connectivityWarnings() sync* {
    yield* resolver.prepareAddresses();
    for (final conflict in resolver.addresses.conflicts) {
      final ref = conflict.ref;
      add(
        'printed_designation_conflict',
        Msg.printedDesignationConflict(conflict.name, conflict.printed),
        warning: true,
        sheetId: conflict.sheetId,
        componentId: conflict.componentId,
        deviceId: ref is TerminalRef ? ref.deviceId : null,
        markerId: ref is ContinuationRef ? ref.markerId : null,
        orderKey: conflict.printed,
      );
      yield null;
    }
    final firstDevice = <String, String>{};
    late ContinuationIndex continuations;
    for (final index in ContinuationIndex.prepare(project, forAnalysis: true)) {
      if (index != null) continuations = index;
      yield null;
    }
    yield* LineWiring.prepare(project);
    final lines = LineWiring(project);
    if (project.wiringPriority == WiringPriority.unset) {
      for (final entry in lines.overlaps) {
        add(
          'wiring_priority_required',
          Msg.wiringPriorityRequired,
          warning: true,
          sheetId: entry.value.id,
          wireId: entry.key.id,
        );
      }
    }
    for (final entry in lines.mismatches) {
      add(
        'pole_count',
        Msg.wiringPoleMismatch,
        warning: true,
        sheetId: entry.value.id,
        wireId: entry.key.id,
      );
    }
    final wired = <String>{};
    final sheets = <_SheetWiring>[];
    final analysed = project.pages.where(project.analyses);
    for (final sheet in analysed) {
      yield* AutoConnect.prepare(sheet);
      late _SheetWiring data;
      for (final step in _SheetWiring.prepare(sheet, resolver)) {
        if (step != null) data = step;
        yield null;
      }
      sheets.add(data);
      wired.addAll(data.wired);
      for (final port in data.ports) {
        final id = port.node.terminalId!;
        final first = firstDevice[id];
        if (first == null || port.ref.deviceId.compareTo(first) < 0) {
          firstDevice[id] = port.ref.deviceId;
        }
      }
      yield null;
    }
    final potentials = PotentialIndex(project);
    yield* potentials.prepareConflicts();
    final bridgedReserves = <String>{};
    if (!project.electricalLinks.isEmpty) {
      yield* ConnectivityIndex.prepare(project);
      final checks = ContactChecks(project);
      final links = checks.index;

      for (final id in links.terminals) {
        final end = links.end(id);
        final c = resolver.components[end.componentId]!;
        if (c.terminal?.installedReserve == true && bridgedReserves.add(c.id)) {
          add(
            'connected_terminal_reserve',
            Msg.connectedReserve(resolver.fullDesignation(c)),
            componentId: c.id,
            warning: true,
          );
        }
        if (!checks.protective(id)) continue;
        final name =
            c.terminal != null
                ? links.address(end)
                : '${resolver.fullDesignation(c)}:${c.electrical!.terminalById(id)!.designation}';
        add(
          'check_protective_contact',
          Msg.verifyProtectiveContact(name),
          warning: true,
          componentId: c.id,
        );
        if (checks.incompatible(id))
          add(
            'incompatible_protective_contact',
            checks.incompatibility(id),
            warning: true,
            componentId: c.id,
          );
      }
    }
    if (potentials.conflicts.isNotEmpty) yield* resolver.prepareAddresses();
    for (final issue in potentials.conflicts) {
      final p = issue.potential;
      add(
        'potential_conflict',
        Msg.potentialConflict(
          p.source.printedName(resolver.addresses),
          p.conflict!.printedName(resolver.addresses),
        ),
        warning: true,
        sheetId: issue.sheetId,
        markerId: issue.markerId,
        potential: p,
        wireId: issue.wireId,
      );
    }
    for (final (i, sheet) in analysed.indexed) {
      final data = sheets[i];
      final routing = SheetRouting(sheet);
      for (final wire in sheet.wires) {
        final route = routing.route(wire);
        yield null;
        if (route.conflict case final point?) {
          add(
            route.unverified ? unverifiedRouteCode : noRouteCode,
            route.unverified
                ? Msg.unverifiedWire(wire.id, point.x, point.y)
                : Msg.blockedWire(wire.id, point.x, point.y),
            warning: true,
            sheetId: sheet.id,
            wireId: wire.id,
            position: point,
          );
        }
        if (route.selfOverlap case final point?) {
          add(
            'wire_self_overlap',
            Msg.wireSelfOverlap(wire.id, point.x, point.y),
            warning: true,
            sheetId: sheet.id,
            wireId: wire.id,
            position: point,
          );
        }
        if (route.missedWaypoint case final missed?) {
          add(
            'wire_waypoints_bypassed',
            Msg.theCurrentRouteBypassesRetainedManualAnchors(
              wire.id,
              missed.x,
              missed.y,
            ),
            warning: true,
            sheetId: sheet.id,
            wireId: wire.id,
          );
        }
      }
      for (final port in data.ports) {
        final terminal = port.node.terminalId!;
        final repeated = firstDevice[terminal] != port.ref.deviceId;
        if (!repeated) {
          final component = data.parts[port.node.componentId]!;
          if (component.terminal?.installedReserve == true) {
            if (wired.contains(terminal) &&
                !bridgedReserves.contains(component.id)) {
              add(
                'connected_terminal_reserve',
                Msg.connectedReserve(resolver.fullDesignation(component)),
                componentId: component.id,
                deviceId: port.ref.deviceId,
                sheetId: sheet.id,
                warning: true,
              );
            }
            continue;
          }
          if (wired.contains(terminal)) continue;
        }
        add(
          repeated ? 'repeated_wiring_terminal' : 'unconnected_port',
          repeated
              ? Msg.aTerminalHasMultipleWiringOccurrences
              : Msg.terminalIsUnconnected(port.label),
          warning: true,
          sheetId: sheet.id,
          deviceId: port.ref.deviceId,
          portLabel: port.label,
          orderKey:
              '${port.node.componentId}\u0000$terminal\u0000${port.ref.deviceId}',
        );
      }
      for (final marker in sheet.continuations) {
        if (!data.used.contains(ContinuationRef(markerId: marker.id)))
          add(
            'unconnected_continuation',
            Msg.continuationHasNoLocalWire,
            warning: true,
            sheetId: sheet.id,
            markerId: marker.id,
          );
        for (final warning in continuations.directionWarnings(marker.id)) {
          add(
            warning.code,
            warning.text,
            warning: true,
            sheetId: sheet.id,
            markerId: marker.id,
          );
        }
        if (marker.glyph == ContinuationGlyph.arrow &&
            !continuations.hasCounterpart(marker))
          add(
            'orphan_continuation',
            Msg.continuationArrowHasNoCounterpart,
            warning: true,
            sheetId: sheet.id,
            markerId: marker.id,
          );
      }
      yield null;
    }
  }
}

class _SheetWiring {
  static final _cache = Expando<_SheetWiring>();

  static Iterable<_SheetWiring?> prepare(
    Sheet sheet,
    ProjectResolver resolver,
  ) sync* {
    final lines = LineWiring(resolver.project);
    final last = lines.changes(sheet) ? null : _cache[sheet];
    // Terminal names can change without replacing a sheet.
    if (last != null &&
        last.parts.entries.every(
          (e) => identical(resolver.components[e.key], e.value),
        )) {
      yield last;
      return;
    }
    final result = _SheetWiring();
    yield* result._collect(sheet, resolver, lines);
    if (!lines.changes(sheet)) _cache[sheet] = result;
    yield result;
  }

  Iterable<_SheetWiring?> _collect(
    Sheet sheet,
    ProjectResolver resolver,
    LineWiring lines,
  ) sync* {
    for (final wire in lines.wires(sheet)) {
      used.add(wire.from);
      used.add(wire.to);
    }
    for (final device in sheet.devices) {
      yield null;
      if (device.mode != OccurrenceMode.wiring) continue;
      parts[device.componentId] = resolver.components[device.componentId]!;
      final nodes = <ElectricalNode>{};
      final pins =
          resolver.ports(device).toList()
            ..sort((a, b) => a.ref.portId.compareTo(b.ref.portId));
      for (final port in pins) {
        if (nodes.add(port.node)) ports.add(port);
        if (used.contains(port.ref)) wired.add(port.node.terminalId!);
      }
    }
  }

  final parts = <String, Component>{};
  final ports = <ResolvedPort>[];
  final wired = <String>{};
  final used = <WireEndpoint>{};
}

bool requiresSymbolRepair(EcadProject project) {
  try {
    requireValidProject(project);
    return false;
  } on EcadException catch (error) {
    if (error.code != 'missing_symbol' ||
        validateProject(project).any(
          (d) =>
              d.severity == DiagnosticSeverity.error &&
              d.code != 'missing_symbol',
        )) {
      rethrow;
    }
    return true;
  }
}

bool _validAppend(EcadProject project, SchematicIndex index) {
  final sheet = project.pages.last;
  if (sheet.structureAreas.isNotEmpty ||
      sheet.documentFields.isNotEmpty ||
      sheet.drawingLayers.isNotEmpty ||
      sheet.activeLayerId.isNotEmpty ||
      sheet.sectionId.isNotEmpty ||
      sheet.frame.mode == FrameMode.template ||
      !index.available(sheet))
    return false;
  final check = _Validation(project, checkMain: false)..validateSheet(sheet);
  if (check.diagnostics.isNotEmpty) return false;
  try {
    layoutFrameGeometry(
      sheet.paperSizeMm,
      resolveSheetFrame(project, sheet),
      allowZoneOverflow: true,
    );
  } on EcadException {
    return false;
  }
  return true;
}

void requireValidEdit(
  EcadProject project,
  SchematicDelta? delta, {
  EcadProject? propertySource,
  Component? textOnly,
  SchematicIndex? append,
}) {
  if (propertySource != null) {
    // Validated caption and value edits cannot alter electrical findings.
    _validEdits[project] = true;
    _checks[project] = _checks[propertySource] ??= _Checks();
    _validated[project] = _validated[propertySource];
    return;
  }
  if (textOnly != null && _Validation(project).validComponentText(textOnly) ||
      append != null && _validAppend(project, append)) {
    _validEdits[project] = true;
    return;
  }
  if (delta != null && delta.fieldsOnly) {
    requireValidProject(delta.before);
    validateSharedFields(project);
    _validEdits[project] = true;
    return;
  }
  if (delta != null && delta.withinLimits()) {
    final validation = _Validation(project, checkMain: false);
    for (final page in delta.changed) {
      for (final _ in validation.validateSheet(page)) {}
    }
    validation.validateBlockWiring(delta.relatedSheets());
    if (!validation.diagnostics.any(
          (d) => d.severity == DiagnosticSeverity.error,
        ) &&
        delta.uniqueIds(validation.ids)) {
      delta.checkBlocks();
      delta.checkCores();
      // Only a complete scan can cache diagnostics for the findings panel.
      _validEdits[project] = true;
      return;
    }
  }
  // Recover the same diagnostic order and detail for a rejected batch.
  requireValidProject(project);
}

void requireValidProject(EcadProject project, {bool beforePlacement = false}) {
  for (final _ in validateProjectStructure(
    project,
    beforePlacement: beforePlacement,
  )) {}
}

Iterable<void> validateProjectStructure(
  EcadProject project, {
  bool forPrinting = false,
  bool beforePlacement = false,
}) sync* {
  if (_validEdits[project] == true || _validated[project] != null) return;
  if (forPrinting && _checks[project]?.printable == true) return;
  var diagnostics = _checks[project]?.diagnostics;
  if (diagnostics == null) {
    final check = _Validation(project);
    yield* check.structure(beforePlacement: beforePlacement);
    diagnostics = check.diagnostics;
  }
  final errors =
      diagnostics.where((d) => d.severity == DiagnosticSeverity.error).toList();
  if (errors.isNotEmpty) {
    if (forPrinting) {
      errors.removeWhere((d) => d.code == 'mounting_opening_overlap');
      // A printable drawing may still be invalid for editing.
      if (errors.isEmpty) {
        (_checks[project] ??= _Checks()).printable = true;
        return;
      }
    }
    throw EcadException(
      errors.take(6).map((e) => e.text).reduce(Msg.combined),
      code: errors.first.code,
    );
  }
  if (!beforePlacement) _validated[project] = diagnostics;
}

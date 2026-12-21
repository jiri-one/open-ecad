// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;
import 'article_relations.dart';
import 'commands.dart';
import 'resolver.dart';
import 'schematic_selection.dart';
import 'graphics.dart';
import 'frame_graphics.dart';
import 'model.dart';
import 'wire_numbering.dart';
import 'property_transfer.dart';

abstract final class SheetTemplates {
  static FrameChoice copyFrame(
    EcadProject project,
    Sheet sheet,
    String Function(FrameTemplate) include,
  ) {
    final frame = resolveSheetFrame(project, sheet);
    if (frame == null) return const FrameChoice.none();
    final id = include(frame.template);
    final title = frame.titleSource;
    return FrameChoice.template(
      id,
      titles: FrameTitleSources({
        if (title != null)
          sheet.type: title.id == frame.template.id ? id : include(title),
      }),
      border: frame.border,
      titleBlock: frame.titleBlock,
      zones: frame.zones,
    );
  }

  static SheetTemplate capture(EcadProject project, Sheet sheet, String name) {
    final frames = <FrameTemplate>[];
    final choice = copyFrame(project, sheet, (frame) {
      frames.add(frame);
      return frame.id;
    });
    final layout =
        sheet.mountingView == null
            ? null
            : project.mountingLayoutById(sheet.mountingView!.layoutId);
    final cables = CableSelection(project, sheet);
    final selected = SchematicSelection.selectedComponents(
      project,
      sheet.devices,
      includeSuppliers: true,
      requiredComponents: {
        ...SchematicSelection.blockComponents(project, sheet.blocks),
        ...cables.cables,
        if (layout != null) ...[
          ...layout.supportIds,
          for (final item in layout.placements) item.componentId,
        ],
      },
    );
    final otherStock = <String>{
      if (layout != null)
        for (final l in project.mountingLayouts)
          if (l.id != layout.id) ...l.stockIds,
    };
    final shared = layout?.stockIds.where(otherStock.contains).toSet();
    // The total installed length does not specify a share for this surface.
    final components = [
      for (final c in selected.map(cables.restrict))
        if (shared?.contains(c.id) == true)
          c.copyWith(quantity: const Quantity.millimetres(null))
        else
          c,
    ];
    final definitions = SchematicSelection.selectedBlocks(
      project,
      sheet.blocks,
    );
    final articles = ArticleRelations(project).usedBy(
      components,
      extra: SchematicSelection.blockArticles(definitions, sheet.blocks),
    );
    final strips = components.map((c) => c.terminal?.stripId).toSet();
    final links = sheet.continuations.map((m) => m.linkId).toSet();
    return SheetTemplate(
      EcadProject(
        id: newId('template'),
        propertyBook: selectedProperties(
          project,
          components,
          articles,
          sheet.devices,
        ),
        name: name.trim(),
        wireNumbers:
            project.wireNumbers != null &&
                    WireNumbering(project).hasNumbersOnSheet(sheet.id)
                ? WireNumberBook.empty()
                : null,
        documentLanguage: project.documentLanguage,
        continuationFormat: project.continuationFormat,
        sheetProfiles: [
          if (project.profileOf(sheet) case final profile?) profile,
        ],
        defaultFrame: const FrameChoice.none(),
        frameTemplates: frames,
        pages: [
          sheet.copyWith(
            locked: false,
            report: sheet.report?.copyWith(showPrices: false),
            sectionId: '',
            number: '1',
            frame: choice,
          ),
        ],
        blockDefinitions: definitions,
        customSymbols: SchematicSelection.selectedSymbols(
          project,
          sheet.devices,
        ),
        components: components,
        articles: [
          for (final article in project.articles)
            if (articles.contains(article.id))
              article.copyWith(unitPrice: null),
        ],
        electricalLinks: project.electricalLinks.selected(
          components,
          terminals:
              layout == null
                  ? {
                    for (final device in sheet.devices)
                      if (device.mode == OccurrenceMode.wiring)
                        ...boundTerminals(device),
                  }
                  : null,
        ),
        terminalStrips:
            project.terminalStrips.where((s) => strips.contains(s.id)).toList(),
        continuationLinks:
            project.continuationLinks
                .where((l) => links.contains(l.id))
                .toList(),
        mountingLayouts: [if (layout != null) layout],
      ),
    );
  }

  static String copyProfile(
    EcadProject project,
    SheetTemplate template,
    List<EcadCommand> commands,
  ) {
    final source = template.sheet;
    final saved = template.content.profileOf(source);
    final current = project.profileOf(source);
    if (saved == null && current == null) return '';
    final base = source.type;
    final analysed = template.content.analyses(source);
    final graphicsOnly = saved?.graphicsOnly ?? false;
    bool matches(SheetProfile p) =>
        p.base == base &&
        p.analysed == analysed &&
        p.graphicsOnly == graphicsOnly;
    final original =
        saved?.name ?? base.title.render(template.content.documentLanguage);
    if (current != null && matches(current) && current.name == original) {
      return source.profileId;
    }
    final profiles = {
      for (final p in project.sheetProfiles)
        if (p.base == base) referenceKey(p.name): p,
    };
    var name = original;
    for (var n = 2; ; n++) {
      final existing = profiles[referenceKey(name)];
      if (existing == null) break;
      if (matches(existing)) return existing.id;
      final suffix = ' ($n)';
      name =
          original.substring(
            0,
            math.min(200 - suffix.length, original.length),
          ) +
          suffix;
    }
    // Redefining a built-in ID would also change unrelated sheets in the target.
    final id = newId('profile');
    commands.add(
      DefineSheetProfile(
        SheetProfile(
          id: id,
          name: name,
          base: base,
          analysed: analysed,
          graphicsOnly: graphicsOnly,
        ),
      ),
    );
    return id;
  }

  static List<EcadCommand> copyContents(
    EcadProject project,
    Sheet source,
    Sheet target, {
    EcadProject? origin,
    Map<String, String> cableTargets = const {},
    bool sameDocument = true,
    Map<String, String> propertyMapping = const {},
  }) {
    if (source.structureAreas.isNotEmpty)
      target = target.copyWith(
        structureAreas: [
          for (final area in source.structureAreas)
            area.copyWith(id: newId('area')),
        ],
      );
    if (!sameDocument && target.report?.showPrices == true) {
      target = target.copyWith(
        report: target.report!.copyWith(showPrices: false),
      );
    }
    if ((origin == null || source.mountingView == null) &&
        source.blocks.isEmpty &&
        !source.graphics.any((g) => g.cableId != null) &&
        source.devices.isEmpty &&
        source.corners.isEmpty &&
        source.continuations.isEmpty) {
      return [
        AddSheet(
          target.copyWith(
            lineSourceId: sameDocument ? source.lineSourceId : null,
            graphics: [
              for (final item in source.graphics)
                item.copyWith(id: newId('graphic'), lineEnds: null),
            ],
          ),
          copied: true,
        ),
      ];
    }
    final data = origin ?? capture(project, source, source.name).content;
    final selection = SchematicSelection(data, Vec2.zero);
    final copy = selection.prepareCopy(
      project,
      target,
      sameDocument: sameDocument,
      wholeSheet: true,
      cableTargets: cableTargets,
      propertyMapping: propertyMapping,
    );
    final drawing = copy.preview.pages.single;
    return [
      ...copy.dependencies.whereType<NumberPastedWires>(),
      ...copy.dependencies.whereType<SetPropertyBook>(),
      ...copy.dependencies.whereType<InstallSymbol>(),
      ...copy.dependencies.whereType<DefineBlock>(),
      ...copy.dependencies.whereType<AddMountingLayout>(),
      ...copy.dependencies.whereType<UpdateComponent>(),
      AddSheet(
        target.copyWith(
          lineSourceId: drawing.lineSourceId,
          mountingView: drawing.mountingView,
          drawingLayers: drawing.drawingLayers,
          blocks: drawing.blocks,
          devices: drawing.devices,
          continuations: drawing.continuations,
          corners: drawing.corners,
          graphics: drawing.graphics,
          wires: drawing.wires,
        ),
        copied: true,
        articles: copy.dependencies.whereType<AddArticles>().expand(
          (c) => c.articles,
        ),
        electricalLinks: copy.preview.electricalLinks,
        components: copy.dependencies.whereType<AddComponent>().map(
          (c) => c.component,
        ),
        terminalStrips: copy.dependencies.whereType<AddTerminalStrip>().map(
          (c) => c.strip,
        ),
        continuationLinks: copy.preview.continuationLinks,
      ),
    ];
  }

  static List<SheetTemplate> builtins(String language) => [
    for (final portrait in [false, true])
      SheetTemplate(
        EcadProject(
          id: portrait ? 'form-a4' : 'diagram-a3',
          name: (portrait
                  ? Msg.templateFormPortrait
                  : Msg.templateDiagramLandscape)
              .render(language),
          documentLanguage: language,
          pages: [
            Sheet(
              id: 'page',
              name: '',
              nameSource: SheetNameSource.sheetType,
              number: '1',
              type: portrait ? SheetType.form : SheetType.multiLine,
              paperSizeMm:
                  portrait
                      ? const SizeMm(width: 210, height: 297)
                      : SizeMm.a3Landscape,
              width: portrait ? 780 : 1100,
              height: portrait ? 1100 : 780,
              frame: const FrameChoice.template(FrameTemplates.builtinId),
            ),
          ],
        ),
      ),
  ];

  static List<(String, double)> get formColumns => columns(Languages.current);
  static List<(String, double)> columns(String language) => <(String, double)>[
    (Msg.no.render(language), 0.07),
    (Msg.designation.render(language), 0.2),
    (Msg.description.render(language), 0.46),
    (Msg.note.render(language), 0.27),
  ];
  static const formRows = 18;
  static const _ink = '#17212B';
  static const _captionSize = 11.0;

  static List<DrawingElement> blankForm({
    RectUnits? contentBounds,
    String? language,
  }) {
    final formColumns = columns(language ?? Languages.current);
    const left = 65.0;
    const top = 124.0;
    const width = 970.0;
    const headerHeight = 30.0;
    const rowHeight = 26.0;
    const height = headerHeight + formRows * rowHeight;
    DrawingElement line(Vec2 at, Vec2 to, double strokeWidth) => DrawingElement(
      id: newId('graphic'),
      kind: DrawingKind.path,
      position: at,
      width: to.x,
      height: to.y,
      stroke: _ink,
      strokeWidth: strokeWidth,
      path: [
        PathSegment(verb: PathVerb.moveTo, points: const [Vec2.zero]),
        PathSegment(verb: PathVerb.lineTo, points: [to]),
      ],
    );

    final graphics = <DrawingElement>[
      DrawingElement(
        id: newId('graphic'),
        kind: DrawingKind.path,
        position: const Vec2(left, top),
        width: width,
        height: height,
        stroke: _ink,
        strokeWidth: 1.2,
        path: [
          PathSegment(verb: PathVerb.moveTo, points: const [Vec2.zero]),
          PathSegment(verb: PathVerb.lineTo, points: const [Vec2(width, 0)]),
          PathSegment(
            verb: PathVerb.lineTo,
            points: const [Vec2(width, height)],
          ),
          PathSegment(verb: PathVerb.lineTo, points: const [Vec2(0, height)]),
          PathSegment(verb: PathVerb.close),
        ],
      ),
      line(const Vec2(left, top + headerHeight), const Vec2(width, 0), 1.2),
      for (var row = 1; row < formRows; row++)
        line(
          Vec2(left, top + headerHeight + row * rowHeight),
          const Vec2(width, 0),
          0.5,
        ),
    ];
    var x = left;
    for (var index = 0; index < formColumns.length; index++) {
      final (caption, share) = formColumns[index];
      if (index > 0) {
        graphics.add(line(Vec2(x, top), const Vec2(0, height), 0.8));
      }
      graphics.add(
        DrawingElement(
          id: newId('graphic'),
          kind: DrawingKind.text,
          position: Vec2(x + 6, top + (headerHeight - _captionSize) / 2),
          width: _captionWidth(caption),
          height: _captionSize,
          fill: _ink,
          text: caption,
          fontSize: _captionSize,
          bold: true,
        ),
      );
      x += width * share;
    }
    if (contentBounds == null) return graphics;
    final b = contentBounds;
    if (![b.x, b.y, b.width, b.height].every((v) => v.isFinite) ||
        b.width <= 0 ||
        b.height <= 0) {
      throw const EcadException(
        Msg.formContentBoundsMustBePositiveAnd,
        code: 'invalid_geometry',
      );
    }
    final scale = math.min(b.width / (width + 2), b.height / (height + 2));
    final offset =
        Vec2(b.x + b.width / 2, b.y + b.height / 2) -
        const Vec2(left + width / 2, top + height / 2) * scale;
    return graphics
        .map((g) => transformGraphic(g, scale: scale, offset: offset))
        .toList();
  }

  // Renderers stretch text to its box. Approximate bundled Noto Sans SemiBold
  // advances so the captions keep their natural proportions.
  static double _captionWidth(String text) {
    var ems = 0.0;
    for (final char in text.split('')) {
      ems += switch (char) {
        'i' || 'j' || 'l' || 'í' || 'I' || 'J' => 0.3,
        'f' || 't' || 'r' || 'ř' || 'ť' => 0.41,
        'm' || 'w' || 'M' || 'W' => 0.9,
        '.' || ',' || ':' || ';' || ' ' => 0.27,
        _ when char.toUpperCase() == char && char.toLowerCase() != char => 0.65,
        _ => 0.58,
      };
    }
    return ems * _captionSize;
  }
}

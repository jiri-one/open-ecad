// SPDX-License-Identifier: GPL-3.0-or-later
import 'graphics.dart';
import 'model.dart';
import 'property_transfer.dart';
import 'validation.dart';

abstract final class ProjectTemplates {
  static const ratings = {
    'VOLTAGE_V': Msg.templateVoltage,
    'FREQUENCY_HZ': Msg.templateFrequency,
    'CURRENT_A': Msg.templateCurrent,
    'ICC_KA': Msg.templateIcc,
  };

  static const _projectKey = 'PROJECT';
  static String _placeholder(String key) => '\${$key}';
  static String get projectParameter => _placeholder(_projectKey);
  static String get exampleParameter => _placeholder('NAME');
  static final _parameter = RegExp(r'\$\{([A-Za-z][A-Za-z0-9_]{0,39})\}');
  static const _invalid = EcadException(
    Msg.invalidProjectTemplate,
    code: 'invalid_project_template',
  );

  static List<Sheet> _unlocked(EcadProject project) {
    if (!project.pages.any((page) => page.locked)) return project.pages;
    final tree = SectionTree(project.sections, project.pageSeparator);
    final pages = project.pages.toList();
    for (final (i, page) in project.pages.indexed) {
      if (!page.locked) continue;
      final number = numberForTemplate(project, page, tree: tree);
      pages[i] = page.copyWith(locked: false, number: number);
      if (number != page.number) project = project.copyWith(pages: pages);
    }
    return pages;
  }

  static EcadProject _snapshot(EcadProject project) {
    final clearArticles = project.articles.any((a) => a.unitPrice != null);
    final clearReports = project.pages.any((s) => s.report?.showPrices == true);
    final templates = <SheetTemplate>[];
    final properties = PropertyTransfer.privateSnapshot(project.propertyBook);
    var changed = !identical(properties, project.propertyBook);
    for (final template in project.sheetTemplates) {
      final content = _snapshot(template.content);
      if (identical(content, template.content)) {
        templates.add(template);
      } else {
        templates.add(SheetTemplate(content));
        changed = true;
      }
    }
    if (!clearArticles && !clearReports && !changed) return project;
    return project.copyWith(
      propertyBook: properties,
      articles:
          clearArticles
              ? [
                for (final a in project.articles)
                  a.unitPrice == null ? a : a.copyWith(unitPrice: null),
              ]
              : null,
      pages:
          clearReports
              ? [
                for (final s in project.pages)
                  s.report?.showPrices == true
                      ? s.copyWith(
                        report: s.report!.copyWith(showPrices: false),
                      )
                      : s,
              ]
              : null,
      sheetTemplates: templates,
    );
  }

  static EcadProject capture(EcadProject project, String name) {
    project = _snapshot(project);
    final template = project.copyWith(
      id: newId('prototype'),
      name: name.trim(),
      revision: 0,
      pages: _unlocked(project),
    );
    requireValidProject(template);
    requireProjectFileSize(template);
    parameters(template);
    return template;
  }

  static Set<String> parameters(EcadProject template) {
    final keys = <String>{};
    void scan(String value) {
      for (final m in _parameter.allMatches(value)) {
        if (m[1] != _projectKey) keys.add(m[1]!);
        if (keys.length > 64) throw _invalid;
      }
    }

    scan(template.description);
    template.documentFields.values.forEach(scan);
    for (final page in template.pages) {
      scan(page.name);
      page.documentFields.values.forEach(scan);
      for (final item in page.graphics) {
        if (page.document == null && item.kind == DrawingKind.text)
          scan(item.text);
      }
    }
    return keys;
  }

  static EcadProject instantiate(
    EcadProject template,
    String name, {
    Map<String, Object> values = const {},
    DateTime? date,
  }) {
    name = name.trim();
    template = _snapshot(template);
    final keys = parameters(template);
    if (name.isEmpty ||
        name.length > 200 ||
        keys.length != values.length ||
        !keys.containsAll(values.keys))
      throw _invalid;
    final replacements = {_projectKey: name};
    for (final entry in values.entries) {
      final v = entry.value;
      if (v is! String && v is! bool && !(v is num && v.isFinite))
        throw _invalid;
      final text = '$v'.trim();
      if (text.isEmpty ||
          text.length > FrameLimits.text ||
          text.contains('\u0000'))
        throw _invalid;
      final rating = ratings.containsKey(entry.key);
      if (rating) {
        final n = double.tryParse(text.replaceAll(',', '.'));
        if (n == null || !n.isFinite || n <= 0) {
          throw const EcadException(
            Msg.templateRatingInvalid,
            code: 'invalid_rating',
          );
        }
      }
      replacements[entry.key] =
          v is num || rating
              ? Languages.decimal(
                text.replaceAll(',', '.'),
                template.documentLanguage,
              )
              : text;
    }
    var budget = ProjectLimits.maxFileBytes;
    String fill(String value) {
      if (!value.contains(r'$')) return value;
      var length = value.length;
      return value.replaceAllMapped(_parameter, (m) {
        final replacement = replacements[m[1]]!;
        length += replacement.length - m[0]!.length;
        budget -= replacement.length;
        if (length > ProjectLimits.maxDrawingText || budget < 0) throw _invalid;
        return replacement;
      });
    }

    Map<String, String> fields(Map<String, String> source) =>
        source.map((key, value) => MapEntry(key, fill(value)));
    final instance = template.copyWith(
      id: newId('project'),
      revision: 0,
      name: name,
      description: fill(template.description),
      documentFields: {
        ...fields(template.documentFields),
        'issueDate':
            (date ?? DateTime.now()).toIso8601String().split('T').first,
      },
      pages: [
        for (final p in _unlocked(template))
          p.copyWith(
            name: fill(p.name),
            nameSource: p.nameSource,
            documentFields: fields(p.documentFields),
            graphics: [
              for (final g in p.graphics)
                if (p.document == null &&
                    g.kind == DrawingKind.text &&
                    g.text.contains(r'$'))
                  g.copyWith(text: fill(g.text))
                else
                  g,
            ],
          ),
      ],
    );
    requireValidProject(instance);
    requireProjectFileSize(instance);
    return instance;
  }

  static List<EcadProject> builtins(String language) {
    EcadProject build(bool machine) {
      String label(CoreText message) => message.render(language);
      final title = label(machine ? Msg.templateMachine : Msg.templateBoard);
      final pages = <Sheet>[];
      final layout = MountingLayout(
        id: newId('layout'),
        name:
            machine
                ? label(Msg.mountingLayout)
                : label(Msg.templateBoardLocation),
        widthMm: 400,
        heightMm: 240,
      );
      void add(SheetType type, String name, {String? function}) {
        pages.add(
          Sheet(
            id: newId('sheet'),
            name: name,
            number: (pages.length + 1).toString().padLeft(2, '0'),
            type: type,
            structure: StructureContext(
              functionPath: [if (function != null) function],
            ),
            paperSizeMm: SizeMm.a4Landscape,
            mountingView:
                type == SheetType.cabinetLayout
                    ? MountingView(
                      layoutId: layout.id,
                      viewport: const RectUnits(
                        x: 90,
                        y: 90,
                        width: 900,
                        height: 490,
                      ),
                      scaleDenominator: 2,
                    )
                    : null,
            report:
                type == SheetType.billOfMaterials
                    ? const BomTableSpec(kind: BomReportKind.articles)
                    : null,
            graphics: [
              if (type == SheetType.form)
                DrawingElement(
                  id: newId('graphic'),
                  kind: DrawingKind.text,
                  position: const Vec2(130, 250),
                  width: 800,
                  height: 45,
                  fontSize: 32,
                  bold: true,
                  fill: '#17212B',
                  text: projectParameter,
                ),
            ],
          ),
        );
      }

      add(SheetType.form, label(Msg.templateTitleSheet));
      if (!machine) add(SheetType.singleLine, label(Msg.singleLineSchematic));
      add(SheetType.multiLine, label(Msg.templatePower), function: 'POWER');
      if (machine) {
        add(SheetType.multiLine, label(Msg.templateControl), function: 'CTRL');
        add(
          SheetType.multiLine,
          label(Msg.templateSignals),
          function: 'SIGNAL',
        );
      }
      add(SheetType.cabinetLayout, label(Msg.cabinetLayout));
      if (!machine) {
        add(SheetType.form, label(Msg.templateRatings));
        final page = pages.last;
        pages.last = page.copyWith(
          graphics: [
            DrawingElement(
              id: newId('graphic'),
              kind: DrawingKind.text,
              position: const Vec2(120, 130),
              width: 820,
              height: 38,
              fontSize: 26,
              bold: true,
              fill: '#17212B',
              text: '${layout.name} · ${page.name}',
            ),
            for (final (i, entry) in ratings.entries.indexed)
              DrawingElement(
                id: newId('graphic'),
                kind: DrawingKind.text,
                position: Vec2(120, 220 + i * 65),
                width: 820,
                height: 28,
                fontSize: 18,
                fill: '#17212B',
                text: '${label(entry.value)}   ${_placeholder(entry.key)}',
              ),
          ],
        );
      }
      add(SheetType.billOfMaterials, label(Msg.billOfMaterials));
      return EcadProject(
        id: newId('prototype'),
        name: title,
        documentLanguage: language,
        mountingLayouts: [layout],
        documentFields: {
          'drawingRevision': 'A',
          if (!machine)
            for (final key in ratings.keys) key: _placeholder(key),
        },
        pages: pages,
      );
    }

    return [build(true), build(false)];
  }
}

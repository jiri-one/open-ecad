// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

Iterable<Diagnostic> _glyphs(EcadProject project) =>
    validateProject(project).where((d) => d.code == 'pdf_missing_glyph');

EcadProject _drawing(String text) {
  DrawingElement label(String id, String layer, {double opacity = 1}) =>
      DrawingElement(
        id: id,
        kind: DrawingKind.text,
        position: const Vec2(100, 100),
        width: 180,
        height: 24,
        text: text,
        layerId: layer,
        opacity: opacity,
      );
  return EcadProject(
    id: 'drawing',
    name: 'Δ → ②',
    pages: [
      Sheet(
        id: 'page',
        name: 'Notes',
        number: '1',
        showFrame: false,
        drawingLayers: const [
          DrawingLayer(id: 'hidden', name: 'Helpers', visible: false),
          DrawingLayer(id: 'screen', name: 'Guides', printable: false),
        ],
        graphics: [
          label('caption', ''),
          label('helper', 'hidden'),
          label('guide', 'screen'),
          label('transparent', '', opacity: 0),
        ],
      ),
    ],
  );
}

void main() {
  test('each hard break starts a new cluster for a variation selector', () {
    for (final prefix in ['', 'A\n', 'A\r', 'A\r\n', 'A\u2028', 'A\u2029']) {
      final source = '$prefix\ufe0fB';
      expect(printSource(source), source);
      expect(printedGlyphText(source), prefix.isEmpty ? '�B' : 'A\n�B');
      final warning = _glyphs(_drawing(source)).single;
      expect(warning.parameters['codePoint'], 'U+FE0F');
      expect(warning.message, contains('�'));
    }
  });

  test('a selector can be omitted and replaced in the same object', () {
    const source = 'A\ufe0f\u200dB\tC\r\n\ufe0fD\ufe0f';
    final clusters = printClusters(source).toList();
    expect(clusters.map((c) => c.source).join(), source);
    expect(clusters.map((c) => c.text).join(), 'AB C\n�D');
    final warnings = validateProject(
      _drawing(source),
    ).where((d) => d.parameters['codePoint'] == 'U+FE0F');
    expect(
      warnings.map((d) => d.code),
      unorderedEquals(['pdf_ignored_control', 'pdf_missing_glyph']),
    );
  });

  test('an isolated combining mark leaves visible ink and a warning', () {
    const source = '\u0301';
    expect(printSource(source), source);
    expect(printedGlyphText(source), '�');
    final warning = validateProject(
      _drawing(source),
    ).singleWhere((d) => d.code == 'pdf_orphan_mark');
    expect(warning.graphicId, 'caption');
    expect(warning.parameters['codePoint'], 'U+0301');
    for (final language in ['cs', 'en']) {
      expect(warning.text.render(language), contains('�'));
    }
  });

  test('long labels yield between clusters even without a warning', () {
    for (final (label, count) in [('t\u030c ', 0), ('q\u0301 ', 1)]) {
      final drawing = _drawing(label * 20000);
      final checks =
          pdfGlyphWarnings(
            ProjectResolver(drawing),
            drawing.pages.single,
          ).toList();
      expect(checks.where((step) => step == null).length, greaterThan(250));
      expect(checks.whereType<Diagnostic>(), hasLength(count));
    }
  });

  test('one covered glyph keeps its original grapheme as text alternative', () {
    const source = 't\u030ci\u0301→\u0338';
    final clusters = printClusters(source).toList();
    expect(clusters.map((c) => c.text), ['ť', 'í', '↛']);
    expect(clusters.map((c) => c.source).join(), source);
    expect(
      validateProject(_drawing(source)).where((d) => d.code.startsWith('pdf_')),
      isEmpty,
    );
  });

  test('a composite warning names the complete grapheme and its object', () {
    const value = '②\u0308';
    final warnings = validateProject(
      _drawing('$value$value →\u0301 q\u0301\u0323'),
    ).where((d) => d.code == 'pdf_composite_glyph');
    expect(
      warnings.map((w) => w.parameters['character']),
      unorderedEquals([value, '→\u0301', 'q\u0301\u0323']),
    );
    final warning = warnings.singleWhere(
      (w) => w.parameters['character'] == value,
    );
    expect(warning.sheetId, 'page');
    expect(warning.graphicId, 'caption');
    expect(warning.parameters['objectId'], 'caption');
    expect(warning.parameters['codePoint'], 'U+2461 U+0308');
    for (final language in ['cs', 'en']) {
      expect(warning.text.render(language), contains(value));
    }
  });

  test('the original grapheme survives splitting replacement glyphs', () {
    const source = 'क्ष्ण्य';
    final clusters = printClusters(source).toList();
    expect(clusters.map((c) => c.source).join(), source);
    expect(clusters.map((c) => c.text), List.filled(7, '�'));
    expect(_glyphs(_drawing(source)).single.parameters['character'], source);
  });

  test('the page number is checked even when the frame is hidden', () {
    final drawing = _drawing('OK');
    final project = drawing.copyWith(
      pages: [drawing.pages.single.copyWith(number: '1\u202e23\u202c')],
    );
    final controls = validateProject(
      project,
    ).where((d) => d.code == 'pdf_ignored_control');
    expect(
      controls.map((d) => d.parameters['codePoint']),
      unorderedEquals(['U+202E', 'U+202C']),
    );
    expect(controls.map((d) => d.parameters['sheet']), everyElement('123'));
    expect(
      controls.map((d) => d.parameters['objectId']),
      everyElement('sheet.number'),
    );
  });

  test(
    'direction controls are omitted, invalid scalars have visible replacements',
    () {
      const text = '1\u202e12−34\u202c ②Z\u200b\u200d\u2060\ufeff\ufe0f';
      expect(printedGlyphText(text), '112−34 ②Z');
      expect(
        printedGlyphText('🧪\u000b\uffff\ufffe\ud800\n\ufe0f'),
        '�����\n�',
      );
      final warnings = validateProject(_drawing(text));
      expect(
        warnings
            .where((d) => d.code == 'pdf_ignored_control')
            .map((d) => d.parameters['codePoint']),
        unorderedEquals([
          'U+202E',
          'U+202C',
          'U+200B',
          'U+200D',
          'U+2060',
          'U+FEFF',
          'U+FE0F',
        ]),
      );
      for (final (char, code) in [('\uffff', 'U+FFFF'), ('\ufe0f', 'U+FE0F')]) {
        final diagnostic = _glyphs(_drawing(char)).single;
        expect(diagnostic.parameters['codePoint'], code);
        expect(diagnostic.message, contains('�'));
      }
    },
  );

  test('invalid metadata is reported even without a frame', () {
    final drawing = _drawing('OK');
    final project = drawing.copyWith(
      name: 'Name\uffff',
      description: 'Note\ufffe',
      pages: [drawing.pages.single.copyWith(name: 'Page\uffff')],
    );
    expect(
      _glyphs(project).map((w) => w.parameters['objectId']),
      unorderedEquals(['project.name', 'project.description', 'sheet.name']),
    );
  });

  test('a frame field and a graphic can share an ID and a missing glyph', () {
    final drawing = _drawing('本本');
    final sheet = drawing.pages.single;
    final page = sheet.copyWith(
      showFrame: true,
      graphics: [sheet.graphics.first.copyWith(id: 'project')],
    );
    final project = drawing.copyWith(name: '本', pages: [page]);
    expect(
      _glyphs(project).map((w) => w.graphicId),
      unorderedEquals([null, 'project']),
    );
    for (final next in [
      project.copyWith(name: 'Title'),
      project.copyWith(pages: [page.copyWith(graphics: [])]),
    ]) {
      final delta = ProjectFindings(
        next,
      ).changesSince(ProjectFindings(project));
      expect(delta.introduced, isEmpty);
      expect(
        delta.resolved.single.key.graphicId,
        next.name == 'Title' ? null : 'project',
      );
      expect(
        delta.persisting.single.key.graphicId,
        next.name == 'Title' ? 'project' : null,
      );
    }
  });

  test(
    'a drawing edit shares unchanged report rows and checks, with fresh diagnostics',
    () {
      final drawing = _drawing('本');
      final project = drawing.copyWith(
        components: [
          for (var i = 0; i < 270; i++)
            Component(
              id: 'c$i',
              designation: '-K$i',
              description: i == 0 ? '中' : 'OK',
            ),
        ],
        pages: [
          drawing.pages.single,
          Sheet(
            id: 'parts',
            name: 'Parts',
            number: '2',
            type: SheetType.billOfMaterials,
            showFrame: false,
            report: const BomTableSpec(kind: BomReportKind.components),
          ),
        ],
      );
      final engine = ProjectEngine(project);
      final old = buildReport(project, project.pages.last);
      final warning = _glyphs(project).singleWhere((d) => d.sheetId == 'parts');
      final page = project.pages.first;
      engine.execute([
        UpdateSheet(
          page.copyWith(
            graphics: [
              page.graphics.first.copyWith(text: 'OK'),
              ...page.graphics.skip(1),
            ],
          ),
        ),
      ]);
      final edited = engine.project;
      final updated = buildReport(edited, edited.pages.last);
      expect(updated.rows, same(old.rows));
      expect(updated.sourceRevision, edited.revision);
      expect(updated.diagnostics, validateProject(edited));
      expect(_glyphs(edited).single, same(warning));
      engine.execute([
        UpdateComponent(edited.components.first.copyWith(description: 'OK')),
      ]);
      final replaced = engine.project;
      expect(
        buildReport(replaced, replaced.pages.last).rows,
        isNot(same(old.rows)),
      );
      expect(_glyphs(replaced), isEmpty);
    },
  );

  test('only printed text contributes one warning per object and scalar', () {
    final project = _drawing('Ω②③⇒⎓⏚\n🧪🧪\t中');
    requireValidProject(project);
    final warnings = _glyphs(project);
    expect(
      warnings.map((w) => w.parameters['codePoint']),
      unorderedEquals(['U+1F9EA', 'U+4E2D']),
    );
    for (final d in warnings) {
      expect(d.severity, DiagnosticSeverity.warning);
      expect(d.sheetId, 'page');
      expect(d.graphicId, 'caption');
      expect(d.position, const Vec2(100, 100));
      expect(d.message, contains(d.parameters['character']));
    }
  });

  test('changing only one unsupported character resolves just its finding', () {
    final previous = ProjectFindings(_drawing('🧪中'));
    final delta = ProjectFindings(_drawing('🧪本')).changesSince(previous);
    expect(delta.introduced.single.text.parameters['character'], '本');
    expect(delta.resolved.single.text.parameters['character'], '中');
    expect(delta.persisting.single.text.parameters['character'], '🧪');
  });

  test(
    'frame fields, device labels, continuations and report cells identify their source',
    () {
      final device = syntheticDevice(
        id: 'relay',
        kind: DeviceKind.contactor,
        position: const Vec2(300, 240),
      );
      final project = EcadProject(
        id: 'panel',
        name: 'Drawing 本',
        components: [syntheticComponent(device).copyWith(description: '中')],
        continuationLinks: const [ContinuationLink(id: 'link', label: 'A🧪')],
        pages: [
          Sheet(
            id: 'wiring',
            name: 'Control',
            number: '1',
            devices: [device],
            continuations: const [
              ContinuationMarker(
                id: 'marker',
                linkId: 'link',
                position: Vec2(500, 300),
              ),
            ],
          ),
          Sheet(
            id: 'parts',
            name: 'Parts',
            number: '2',
            showFrame: false,
            type: SheetType.billOfMaterials,
            report: const BomTableSpec(
              kind: BomReportKind.components,
              note: '💡',
            ),
          ),
        ],
      );
      requireValidProject(project);
      final report = buildReport(project, project.pages.last);
      expect(report.diagnostics, validateProject(project));
      expect(
        _glyphs(project).map(
          (w) => (
            w.sheetId,
            w.parameters['objectId'],
            w.parameters['character'],
          ),
        ),
        unorderedEquals([
          ('wiring', 'project', '本'),
          ('wiring', 'relay', '中'),
          ('wiring', 'marker', '🧪'),
          ('parts', 'component_relay', '中'),
          ('parts', 'parts', '💡'),
        ]),
      );
    },
  );
}

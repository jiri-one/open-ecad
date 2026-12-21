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

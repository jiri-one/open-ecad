// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';

import '../packages/ecad_core/test/cabinet_route_fixture.dart';
import 'mechanics_test.dart' show enter, open, save, tap;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  for (final lang in ['cs', 'en']) {
    testWidgets('insert a duct, inspect its fill and undo ($lang)', (t) async {
      final original = routedPanel(withDuct: false);
      final app = await open(t, original, lang: lang);
      await tap(t, find.text(Msg.cableDuct.render()));
      await enter(t, l10n.ductName, 'K1');
      await tap(t, find.text(l10n.ductStock));
      await tap(t, find.text('stock'));
      await enter(t, l10n.cabinetRailStartX, '30');
      await enter(t, l10n.cabinetRailStartY, '40');
      await enter(t, l10n.cabinetLength, '220');
      await save(t);
      expect(
        find.textContaining(lang == 'cs' ? '62,5 %' : '62.5 %'),
        findsOneWidget,
      );
      expect(app.project, same(original));
      await save(t);
      expect(app.activeLayout!.ducts.single.name, 'K1');
      expect(CabinetRouting(app.project).routes['link']!.lengthMm, 290);
      expect(app.project.revision, 1);
      app.undo();
      expect(app.project.sameContent(original), isTrue);
    });
  }
  for (final projection in MountingProjection.values) {
    test('print the same wire and fill in $projection', () async {
      final original = routedPanel();
      final view = original.pages.first;
      final p = original.copyWith(
        pages: [
          view.copyWith(
            mountingView: view.mountingView!.copyWith(projection: projection),
          ),
          original.pages.last,
        ],
      );
      final guides = layoutDocument(p).pages.first.guides!;
      final exporter = ProjectExportService();
      final svg = exporter.svg(p);
      final visible = !projection.holesOnly;
      for (final key in [
        'duct="feed"',
        'duct-full="feed"',
        'cabinet-wire="link"',
      ]) {
        expect(svg.contains('data-$key'), visible, reason: key);
      }
      final captions = guides.labels.where(
        (e) => e.id == 'feed' && e.text.contains('62.5 %'),
      );
      expect(captions.length, visible ? 1 : 0);
      if (visible) {
        expect(captions.single.text, 'K1 · 62.5 % !');
        expect('K1 · 62.5 % !'.allMatches(svg), hasLength(1));
      }
      expect(await exporter.pdf(p), isNotEmpty);
    });
  }

  for (final report in [false, true]) {
    test(
      'overlapping cutouts still print with wiring, report=$report',
      () async {
        final p = routedPanel();
        final layout = p.mountingLayouts.single;
        final project = p.copyWith(
          mountingLayouts: [
            layout.copyWith(
              placements:
                  report ? layout.placements : [layout.placements.first],
              openings: const [
                MountingOpening(
                  id: 'circle-A',
                  centerMm: Vec2(150, 100),
                  widthMm: 20,
                ),
                MountingOpening(
                  id: 'cut',
                  centerMm: Vec2(165, 100),
                  widthMm: 18,
                  heightMm: 12,
                ),
              ],
            ),
          ],
          pages: [
            ...p.pages,
            if (report)
              Sheet(
                id: 'list',
                name: 'Wiring',
                number: '3',
                type: SheetType.billOfMaterials,
                report: const BomTableSpec(kind: BomReportKind.wiring),
              ),
          ],
        );
        final errors = validateProject(
          project,
        ).where((d) => d.severity == DiagnosticSeverity.error);
        expect(errors.single.code, 'mounting_opening_overlap');
        final service = ProjectExportService();
        final svg = service.svg(project);
        expect(svg, contains('data-opening="circle-A"'));
        expect(svg, contains('data-opening-cutout="cut"'));
        if (report) {
          expect(svg, contains('data-cabinet-wire="link"'));
          expect(svg, contains('>290.0</text>'));
        }
        expect(await service.pdf(project), isNotEmpty);
        expect(
          () => ProjectEngine(project),
          throwsA(
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              'mounting_opening_overlap',
            ),
          ),
        );
      },
    );
  }
}

// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/theme.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/widgets/diagnostic_text.dart';
import 'package:open_ecad/widgets/properties_panel.dart';

import '../packages/ecad_core/test/potential_scene.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  for (final language in ['cs', 'en']) {
    testWidgets(
      'wire properties trace the potential and both sides of a conflict ($language)',
      (tester) async {
        final original = Languages.current;
        Languages.current = language;
        addTearDown(() => Languages.current = original);
        final project = potentialChain([
          DeviceKind.breaker,
          DeviceKind.fuse,
        ], other: 'Other');
        final editor = EditorController(
          initialProject: project,
          autosaveEnabled: false,
        );
        addTearDown(editor.dispose);
        final issue =
            ProjectQueries(
              project,
            ).findings(code: 'potential_conflict').items.single;
        final diagnostic = validateProject(
          project,
        ).singleWhere((d) => d.code == 'potential_conflict');
        for (final text in [
          findingLabel(editor.resolver, issue)(),
          diagnosticText(project, diagnostic),
        ]) {
          for (final (marker, group) in [
            ('start', 'input'),
            ('end', 'output'),
          ]) {
            expect(text, contains(l10n.potentialSource('diagram', marker)));
            expect(text, contains(l10n.net(group)));
          }
        }
        editor.select({'wire1'});
        await tester.pumpWidget(
          MaterialApp(
            theme: buildEcadTheme(EcadAppearance.paper),
            home: Material(
              child: ListenableBuilder(
                listenable: editor,
                builder: (_, _) => PropertiesPanel(controller: editor),
              ),
            ),
          ),
        );
        expect(find.text(l10n.potential), findsOneWidget);
        expect(
          find.textContaining(
            language == 'cs' ? 'Konflikt potenciálů' : 'Potential conflict',
          ),
          findsOneWidget,
        );
        expect(find.textContaining(l10n.potentialPassages(1)), findsOneWidget);
        for (final (marker, scope) in [('start', 'A'), ('end', 'B')]) {
          final page = fullPageDesignation(project.pages.single);
          expect(
            find.textContaining(l10n.potentialSource(page, marker)),
            findsOneWidget,
          );
          expect(
            find.textContaining('${l10n.continuationScope} · $scope'),
            findsOneWidget,
          );
        }
        editor.select({'wire0'});
        await tester.pumpAndSettle();
        expect(find.textContaining(l10n.potentialPassages(1)), findsNothing);
        expect(find.textContaining('Supply · '), findsOneWidget);
        expect(find.textContaining('Other'), findsNothing);
        expect(editor.canUndo, isFalse);
      },
    );
  }

  test(
    'turning a potential marker keeps its name clear of the glyph and references',
    () {
      final project = potentialChain([]);
      for (final side in PortSide.values) {
        final marker = project.pages.single.continuations.first.copyWith(
          position: const Vec2(420, 350),
          direction: side,
        );
        final sheet = project.pages.single.copyWith(
          continuations: [marker],
          wires: [],
        );
        final p = project.copyWith(pages: [sheet]);
        final layout = SchematicLayout(ProjectResolver(p), sheet);
        final text = layout.markerLabels[marker.id]!;
        expect(text.names.single.text, 'Supply [A]');
        expect(
          text.nameBounds.overlaps(continuationBounds(marker)),
          isFalse,
          reason: side.name,
        );
        expect(
          text.nameBounds.overlaps(text.referenceBounds),
          isFalse,
          reason: side.name,
        );
      }
    },
  );

  test('an upright potential keeps its name when the reference is moved', () {
    final base = potentialChain([]);
    final page = base.pages.single;
    final start = page.continuations.first;
    final placed = start.copyWith(nameAnchor: const Vec2(90, -44));
    for (final reference in [null, const Vec2(-80, 56)]) {
      final marker = placed.copyWith(referenceAnchor: reference);
      final sheet = page.copyWith(
        continuations: [marker, page.continuations.last],
      );
      final project = base.copyWith(pages: [sheet]);
      final label =
          SchematicLayout(ProjectResolver(project), sheet).markerLabels[marker
              .id]!;
      final name = marker.labelTransform.toWorld(marker.nameAnchor!);
      expect(label.names.single.text, 'Supply [A]');
      expect(label.nameBounds.center, Offset(name.x, name.y));
      expect(label.referenceBounds.overlaps(label.nameBounds), isFalse);
    }
  });

  test(
    'names on adjacent horizontal rails stay inside the frame and clear of both wires',
    () {
      final base = potentialChain([]);
      final page = base.pages.single;
      final area = schematicContent(base, page);
      final x = area.left + 30;
      final pitch = 4 / SheetTransform(page).mmPerUnit;
      final sheet = page.copyWith(
        continuations: [
          for (var i = 0; i < 2; i++) ...[
            ContinuationMarker(
              id: 's$i',
              linkId: 'rail$i',
              position: Vec2(x, 320 + i * pitch),
              direction: PortSide.right,
              glyph: ContinuationGlyph.potential,
            ),
            ContinuationMarker(
              id: 't$i',
              linkId: 'other$i',
              position: Vec2(x + 420, 320 + i * pitch),
            ),
          ],
        ],
        wires: [
          for (var i = 0; i < 2; i++)
            Wire(
              id: 'wire$i',
              from: ContinuationRef(markerId: 's$i'),
              to: ContinuationRef(markerId: 't$i'),
            ),
        ],
      );
      final project = base.copyWith(
        pages: [sheet],
        continuationLinks: [
          for (var i = 0; i < 2; i++) ...[
            ContinuationLink(id: 'rail$i', label: i == 0 ? 'L1' : '+24V'),
            ContinuationLink(id: 'other$i', label: 'Ref $i'),
          ],
        ],
      );
      final layout = SchematicLayout(ProjectResolver(project), sheet);
      final obstacles = <Rect>[
        for (final marker in sheet.continuations) continuationBounds(marker),
        for (final wire in sheet.wires) ...strokeAreas(layout.routes[wire]!),
      ];
      for (var i = 0; i < 2; i++) {
        final text = layout.markerLabels['s$i']!;
        expect(text.names.single.text, i == 0 ? 'L1' : '+24V');
        final bounds = text.nameBounds;
        expect(area.intersect(bounds), bounds);
        if (i == 0) expect(bounds.bottom, lessThan(320));
        for (final obstacle in obstacles) {
          expect(bounds.overlaps(obstacle), isFalse);
        }
        obstacles.add(bounds);
      }
    },
  );
}

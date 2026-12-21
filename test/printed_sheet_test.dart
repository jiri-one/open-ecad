// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';

import '../packages/ecad_core/test/contact_image_fixture.dart';

EcadProject _lock(EcadProject project) => project.copyWith(
  pages: [for (final sheet in project.pages) sheet.copyWith(locked: true)],
);

Iterable<EcadProject> _variants(EcadProject p, Random random) sync* {
  final component = p.components.first;
  final model = component.electrical!;
  final page = p.pages[1];
  final device = page.devices[random.nextInt(page.devices.length)];
  final value = 'Value ${random.nextInt(100000)}';
  EcadProject change(Component c) =>
      p.copyWith(components: [c, ...p.components.skip(1)]);
  EcadProject edit(Sheet s) => p.copyWith(
    pages: [
      for (final other in p.pages)
        if (s.id == other.id) s else other,
    ],
  );

  yield EcadProject.fromJson(jsonDecode(jsonEncode(p)));
  yield p.copyWith(documentFields: {'drawingRevision': value});
  yield p.copyWith(documentFields: {'unused': value});
  yield p.copyWith(name: value);
  yield p.copyWith(documentLanguage: p.documentLanguage == 'en' ? 'cs' : 'en');
  yield p.copyWith(
    referenceSettings: ReferenceSettings(
      order: ReferenceOrder.values[random.nextInt(3)],
      includeDrafts: random.nextBool(),
      firstOnly: random.nextBool(),
      automaticContactImages: random.nextBool(),
      showReferences: random.nextBool(),
    ),
  );
  yield p.copyWith(
    frameTemplates: [
      p.frameTemplates.single.copyWith(
        strokeWidthMm: .2 + random.nextDouble() / 4,
      ),
    ],
  );
  yield change(component.copyWith(description: value));
  yield change(component.copyWith(note: value));
  yield change(component.copyWith(designation: '-K${random.nextInt(800) + 2}'));
  final pin = model.terminals[random.nextInt(model.terminals.length)];
  yield change(
    component.copyWith(
      electrical: model.copyWith(
        terminals: [
          for (final t in model.terminals)
            if (t == pin) t.copyWith(designation: value, signal: value) else t,
        ],
      ),
    ),
  );
  yield edit(page.copyWith(name: value));
  yield edit(page.copyWith(showFrame: false));
  yield edit(page.copyWith(documentCode: 'S', number: '101'));
  yield edit(
    page.copyWith(
      devices: [
        for (final d in page.devices)
          if (d == device)
            d.copyWith(
              position: Vec2(
                100 + random.nextDouble() * 700,
                120 + random.nextDouble() * 240,
              ),
              mirrored: random.nextBool(),
              rotation: 90.0 * random.nextInt(4),
            )
          else
            d,
      ],
    ),
  );
  if (p.articles.isNotEmpty) {
    yield p.copyWith(
      articles: [
        p.articles.first.copyWith(name: value, specification: value),
        ...p.articles.skip(1),
      ],
    );
    yield p.copyWith(
      articles: [p.articles.first.copyWith(note: value), ...p.articles.skip(1)],
    );
    yield p.copyWith(
      continuationLinks: [
        p.continuationLinks.first.copyWith(label: value),
        ...p.continuationLinks.skip(1),
      ],
    );
    final layout = p.mountingLayouts.single;
    yield p.copyWith(
      mountingLayouts: [
        layout.copyWith(
          placements: [
            layout.placements.single.copyWith(
              centerMm: Vec2(40 + random.nextDouble() * 30, 80),
            ),
          ],
        ),
      ],
    );
    yield change(
      component.copyWith(mountingSizeOverrideMm: const DimensionsMm(width: 50)),
    );
    yield edit(
      p.pages.last.copyWith(
        report: BomTableSpec(kind: BomReportKind.components, note: value),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  test(
    'equal locked print inputs imply identical SVG across generated edits',
    () {
      final random = Random(2319);
      final export = ProjectExportService();
      var equal = 0, changed = 0;
      for (final seed in [
        DemoProject.create(language: 'en'),
        DemoProject.create(language: 'cs'),
        for (final form in ContactImageForm.values)
          contactProject(
            image: ContactImageSettings(form: form),
            mirrored: random.nextBool(),
          ),
      ]) {
        final original = _lock(seed);
        final before = PrintedDocument(original);
        final sheets = {for (final s in original.pages) s.id: before.sheet(s)};
        final svg = {
          for (final s in original.pages)
            s.id: export.svg(original, sheetId: s.id),
        };
        for (final (step, next) in _variants(seed, random).indexed) {
          final project = _lock(next);
          requireValidProject(project);
          final after = PrintedDocument(project);
          for (final page in project.pages) {
            if (!sheets[page.id]!.sameAs(after.sheet(page))) {
              changed++;
              continue;
            }
            equal++;
            expect(
              export.svg(project, sheetId: page.id) == svg[page.id],
              isTrue,
              reason:
                  '${project.id} ${page.id} ${project.documentLanguage} step $step',
            );
          }
        }
      }
      expect(equal, greaterThan(60));
      expect(changed, greaterThan(60));
    },
  );
}

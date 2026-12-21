// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/editor/drawing_graphics.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/widgets/occurrence_dialog.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/contact_image_fixture.dart';
import 'clipboard_service_test.dart' show capture, prepare;
import 'function_reference_fixture.dart';
import 'mirror_test.dart' show mountEditor, rightClick, screenPoint;

SchematicLayout _layout(EcadProject project) =>
    SchematicLayout(ProjectResolver(project), project.pages.first);

ContactImageLayout _image(EcadProject project) =>
    _layout(project).contactImages['dev_coil']!;

EcadProject _wired(DeviceKind kind, ContactImageForm form) {
  final base = contactProject(
    source: kind,
    image: ContactImageSettings(form: form),
    wide: true,
  );
  final sheet = base.pages.first;
  final source = sheet.devices.single;
  final pin = definitionFor(kind).ports.last;
  final start = worldPortPosition(source, pin.id);
  return base.copyWith(
    continuationLinks: const [ContinuationLink(id: 'supply', label: 'L1')],
    pages: [
      sheet.copyWith(
        continuations: [
          ContinuationMarker(
            id: 'end',
            linkId: 'supply',
            position: Vec2(start.x, 550),
            direction: PortSide.bottom,
          ),
        ],
        wires: [
          Wire(
            id: 'wire',
            from: TerminalRef(deviceId: source.id, portId: pin.id),
            to: const ContinuationRef(markerId: 'end'),
          ),
        ],
      ),
      base.pages.last,
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    '500 sheets lay out only the visible page after changing references',
    () {
      final p = relaySheets(250, 4);
      final engine = ProjectEngine(p);
      expect(_layout(p).contactImages, isEmpty);
      final times = <int>[];
      for (var run = 0; run < 6; run++) {
        final clock = Stopwatch()..start();
        engine.execute(const [
          SetReferenceSettings(
            ReferenceSettings(
              order: ReferenceOrder.number,
              automaticContactImages: true,
            ),
          ),
        ], expectedRevision: engine.project.revision);
        expect(ProjectResolver(engine.project).addressesReady, isTrue);
        final layout = _layout(engine.project);
        times.add(clock.elapsedMicroseconds);
        expect(layout.contactImages, hasLength(4));
        for (final device in p.pages.first.devices) {
          expect(layout.contactImages[device.id]!.references, hasLength(4));
          expect(
            layout.references[device.id]!
                .where((r) => !r.contactImage)
                .map((r) => r.target.device.id),
            ['${device.componentId}_dev_other'],
          );
        }
        engine.undo();
      }
      final warm = times.skip(1).toList()..sort();
      expect(
        warm[2],
        lessThan(250000),
        reason: 'Microseconds for one update and layout: $times',
      );
    },
  );

  test(
    'a clipboard round trip keeps the manual image with the copied contact set',
    () {
      const image = ContactImageSettings(
        form: ContactImageForm.cross,
        anchor: Vec2(-180, 90),
      );
      final p = contactProject(image: image, sameSheet: true);
      final sheet = p.pages.single;
      final fragment = capture(p, sheet.devices.map((d) => d.id).toSet());
      final preview = prepare(fragment, p).preview;
      expect(preview.documentLanguage, p.documentLanguage);
      final main = preview.pages.single.devices.singleWhere(
        (d) => d.isMainFunction,
      );
      expect(main.labels.contactImage!.toJson(), image.toJson());
      final copy = _layout(preview).contactImages[main.id]!;
      expect(copy.bounds, _image(p).bounds);
      expect(copy.references, hasLength(5));
      for (final reference in copy.references) {
        expect(sheet.deviceById(reference.target.device.id), isNull);
        expect(reference.target.device.componentId, main.componentId);
      }
    },
  );

  test('links inside a contact image do not collide with their own image', () {
    final project = contactProject();
    final sheet = project.pages.first;
    expect(_image(project).references, isNotEmpty);
    final issues = checkReadability(
      ProjectResolver(project),
      sheet,
      layoutFrameGeometry(sheet.paperSizeMm, resolveSheetFrame(project, sheet)),
    );
    expect(
      issues.where(
        (issue) =>
            issue.kind == ReadabilityKind.overlap &&
            issue.item == 'dev_coil' &&
            issue.other == 'dev_coil',
      ),
      isEmpty,
    );
  });

  test('the bottom row uses the nearest free space beside a junction', () {
    final p = contactProject(
      image: const ContactImageSettings(place: ContactImagePlace.bottom),
    );
    final original = _image(p).bounds;
    final corner = ConnectionCorner(
      id: 'junction',
      position: Vec2(original.center.dx, original.center.dy),
    );
    final changed = p.copyWith(
      pages: [
        p.pages.first.copyWith(corners: [corner]),
        p.pages.last,
      ],
    );
    final shifted = _image(changed).bounds;
    expect(shifted.bottom, original.bottom);
    expect(shifted.center.dx, isNot(original.center.dx));
    expect(corner.paths.expand(strokeAreas).any(shifted.overlaps), isFalse);
  });

  test('a printed reference in a pinned contact image detects a crossing', () {
    final source = contactProject(
      image: const ContactImageSettings(
        form: ContactImageForm.cross,
        anchor: Vec2(-180, 90),
      ),
    );
    final link = _image(source).references.first.bounds;
    final line = drawingFromPoints(
      'stroke',
      DrawingGeometry(DrawingShape.line, [
        Vec2(link.left, link.center.dy),
        Vec2(link.right, link.center.dy),
      ]),
    );
    final project = source.copyWith(
      pages: [
        source.pages.first.copyWith(graphics: [line]),
        source.pages.last,
      ],
    );
    final page = layoutDocument(project).pages.first;
    expect(
      page.readability.where(
        (issue) =>
            issue.item == 'dev_coil' &&
            issue.other == line.id &&
            issue.kind == ReadabilityKind.line,
      ),
      hasLength(1),
    );
  });

  test('automatic text references avoid visible free drawing strokes', () {
    final seed = contactProject(image: null);
    final sheet = seed.pages.first;
    List<DeviceCrossReference> links(EcadProject project) =>
        _layout(project).references['dev_coil']!;
    final original = links(seed).first;
    final box = original.bounds;
    final line = drawingFromPoints(
      'stroke',
      DrawingGeometry(DrawingShape.line, [
        Vec2(box.left - 10, box.center.dy),
        Vec2(box.right + 10, box.center.dy),
      ]),
    ).copyWith(strokeWidth: 3);
    final ink = DrawingVisual(line);
    addTearDown(ink.dispose);
    final engine = ProjectEngine(seed);
    for (final opacity in [1.0, 0.0]) {
      final graphic = line.copyWith(opacity: opacity);
      engine.execute([
        AddGraphics(sheet.id, [graphic]),
      ], expectedRevision: engine.project.revision);
      final moved = links(engine.project);
      expect(moved.first.target.device.id, original.target.device.id);
      if (opacity == 0) {
        expect(moved.first.bounds, box);
      } else {
        for (final link in moved) {
          expect(ink.inkAreas.any(link.bounds.overlaps), isFalse);
        }
      }
      engine.undo();
    }
  });

  for (final place in ContactImagePlace.values) {
    test(
      'automatic ${place.name} images avoid visible drawing strokes',
      () async {
        final p = contactProject(image: ContactImageSettings(place: place));
        final before = _image(p);
        final link = before.references.first.bounds;
        final line = drawingFromPoints(
          'stroke',
          DrawingGeometry(DrawingShape.line, [
            Vec2(link.left - 10, link.center.dy),
            Vec2(link.right + 10, link.center.dy),
          ]),
        );
        EcadProject withInk(DrawingElement element) => p.copyWith(
          pages: [
            p.pages.first.copyWith(graphics: [element]),
            p.pages.last,
          ],
        );
        final changed = withInk(line);
        requireValidProject(changed);
        final moved = _image(changed);
        expect(moved.bounds.overlaps(link.inflate(10)), isFalse);
        expect(moved.bounds.top, before.bounds.top);
        expect(
          moved.references.first.target.device.id,
          before.references.first.target.device.id,
        );
        expect(
          _image(withInk(line.copyWith(opacity: 0))).bounds,
          before.bounds,
        );
        final outline = before.bounds.inflate(8);
        final frame = drawingFromPoints(
          'frame',
          DrawingGeometry(DrawingShape.rectangle, [
            Vec2(outline.left, outline.top),
            Vec2(outline.right, outline.bottom),
          ]),
        );
        expect(_image(withInk(frame)).bounds, before.bounds);
        final exporter = ProjectExportService();
        expect(
          exporter.svg(changed, sheetId: 'control'),
          contains('data-contact-image="dev_coil"'),
        );
        expect(await exporter.pdf(changed), isNotEmpty);
      },
    );
  }

  test('a diagonal stroke leaves room for the image inside the frame', () {
    final p = contactProject();
    final paper = schematicContent(p, p.pages.first);
    final line = drawingFromPoints(
      'diagonal',
      DrawingGeometry(DrawingShape.line, [
        Vec2(paper.left, paper.top),
        Vec2(paper.right, paper.bottom),
      ]),
    );
    final visual = DrawingVisual(line);
    addTearDown(visual.dispose);
    final changed = p.copyWith(
      pages: [
        p.pages.first.copyWith(graphics: [line]),
        p.pages.last,
      ],
    );
    final bounds = _image(changed).bounds;
    expect(bounds.intersect(paper), bounds);
    expect(visual.intersects(bounds), isFalse);
  });

  test(
    'a wide image fits beside two wires blocking both default positions',
    () {
      final p = contactProject(wide: true);
      final sheet = p.pages.first;
      final paper = schematicContent(p, sheet);
      final coil = sheet.devices.single.copyWith(
        position: Vec2(paper.left + 210, 220),
      );
      final control = sheet.copyWith(devices: [coil]);
      final base = p.copyWith(pages: [control, p.pages.last]);
      final positions = [
        (paper.left + symbolBounds(coil).left - 8) / 2,
        _image(base).bounds.center.dx,
      ];
      final wired = base.copyWith(
        continuationLinks: const [
          ContinuationLink(id: 'top', label: 'L1'),
          ContinuationLink(id: 'bottom', label: 'L2'),
        ],
        pages: [
          control.copyWith(
            continuations: [
              for (final (i, x) in positions.indexed) ...[
                ContinuationMarker(
                  id: 'top_$i',
                  linkId: 'top',
                  position: Vec2(x, paper.top + 6),
                  direction: PortSide.bottom,
                ),
                ContinuationMarker(
                  id: 'bottom_$i',
                  linkId: 'bottom',
                  position: Vec2(x, paper.bottom - 6),
                  direction: PortSide.top,
                ),
              ],
            ],
            wires: [
              for (final (i, _) in positions.indexed)
                Wire(
                  id: 'wire_$i',
                  from: ContinuationRef(markerId: 'top_$i'),
                  to: ContinuationRef(markerId: 'bottom_$i'),
                ),
            ],
          ),
          base.pages.last,
        ],
      );
      requireValidProject(wired);
      final area = _image(wired).bounds;
      expect(area.intersect(paper), area);
      expect(area.left, greaterThan(positions.last));
      expect(
        _layout(wired).routes.values.expand(strokeAreas).any(area.overlaps),
        isFalse,
      );
    },
  );

  test(
    'no image is implicit and changing the main occurrence removes its drawing',
    () {
      final none = contactProject(image: null);
      expect(_layout(none).contactImages, isEmpty);
      expect(
        ProjectExportService().svg(none),
        isNot(contains('data-contact-image')),
      );
      final project = contactProject();
      final engine = ProjectEngine(project)
        ..execute([const SetMainFunction('signals', 'dev_other')]);
      expect(_layout(engine.project).contactImages, isEmpty);
      engine.undo();
      expect(_image(engine.project).references, hasLength(4));
      engine.redo();
      expect(_layout(engine.project).contactImages, isEmpty);
      expect(
        _image(contactProject(source: DeviceKind.mps3)).references,
        hasLength(4),
      );
    },
  );

  test('the mirror stays upright below the pins for all coil transforms', () {
    final exporter = ProjectExportService();
    for (final angle in [0.0, 90.0, 180.0, 270.0]) {
      for (final mirror in [false, true]) {
        final project = contactProject(rotation: angle, mirrored: mirror);
        final layout = _layout(project);
        final image = _image(project);
        final coil = project.pages.first.devices.single;
        expect(image.bounds.top, greaterThan(symbolBounds(coil).bottom));
        for (final port in layout.ports[coil.id]!) {
          expect(image.bounds.overlaps(port.bounds), isFalse);
        }
        expect(image.bounds.overlaps(layout.captionAreas[coil.id]!), isFalse);
        expect(image.labels.map((l) => l.text), [
          '1 3 5',
          '2 4 6',
          '13',
          '14',
          '25',
          '26',
          '31',
          '32 34',
          '41',
          '42',
          'Spare',
        ]);
        final rects = [
          ...image.labels.map((l) => l.bounds),
          ...image.references.map((r) => r.bounds),
        ];
        for (final (i, rect) in rects.indexed) {
          expect(image.bounds.intersect(rect), rect);
          expect(rects.skip(i + 1).any(rect.overlaps), isFalse);
        }
        final svg = exporter.svg(project, sheetId: 'control');
        expect(svg, contains('data-contact-image="dev_coil"'));
        expect(svg, contains('>1 3 5</text>'));
        expect(svg, contains('>Spare</text>'));
        expect(
          svg,
          equals(
            exporter.svg(
              EcadProject.fromJson(jsonDecode(jsonEncode(project))),
              sheetId: 'control',
            ),
          ),
        );
      }
    }
  });

  test(
    'wide contact labels stay clear of outgoing coil and overload conductors',
    () {
      for (final kind in [DeviceKind.coil, DeviceKind.ol3]) {
        for (final form in ContactImageForm.values) {
          final p = _wired(kind, form);
          requireValidProject(p);
          final layout = _layout(p);
          final image = _image(p);
          final wire = layout.routes.values.single;
          expect(wire.length, greaterThan(1));
          expect(image.bounds.left, greaterThan(wire.first.x));
          for (final area in strokeAreas(wire)) {
            expect(image.bounds.overlaps(area), isFalse);
          }
          if (form == ContactImageForm.mirror) {
            expect(image.labels.first.text, 'POWER-1 POWER-3 POWER-5');
          }
        }
      }
    },
  );

  test(
    'bottom images fit the usable area and the cross shows reserves without pin text',
    () {
      for (final form in ContactImageForm.values) {
        final p = contactProject(
          image: ContactImageSettings(
            form: form,
            place: ContactImagePlace.bottom,
          ),
        );
        final sheet = p.pages.first;
        final image = _image(p);
        final content = schematicContent(p, sheet);
        expect(image.bounds.bottom, closeTo(content.bottom - 2, 1e-6));
        expect(
          image.bounds.center.dx,
          closeTo(sheet.devices.single.position.x, 1e-6),
        );
        if (form == ContactImageForm.cross) {
          expect(
            image.labels.single.text,
            translations(p.documentLanguage).spare,
          );
          final refs = image.references;
          expect(refs.map((r) => r.target.device.id), [
            'dev_power',
            'dev_open',
            'dev_change',
            'dev_closed',
            'dev_change',
          ]);
          expect(refs[0].bounds.center.dx, lessThan(refs[1].bounds.center.dx));
          expect(refs[1].bounds.center.dx, lessThan(refs[3].bounds.center.dx));
          expect(refs[2].bounds.center.dx, refs[1].bounds.center.dx);
          expect(refs[4].bounds.center.dx, refs[3].bounds.center.dx);
          expect(refs[2].bounds.top, greaterThan(refs[1].bounds.bottom));
          final svg = ProjectExportService().svg(p, sheetId: 'control');
          expect(svg, isNot(contains('>13</text>')));
          expect(svg, contains('>Spare</text>'));
        }
      }
    },
  );

  test(
    'manual position follows the symbol but stays upright and reports overflow',
    () {
      const image = ContactImageSettings(anchor: Vec2(-450, 70));
      final p = contactProject(rotation: 90, mirrored: true, image: image);
      final sheet = p.pages.first;
      expect(_image(p).bounds.center, const Offset(10, 290));
      final issues = checkReadability(
        ProjectResolver(p),
        sheet,
        layoutFrameGeometry(sheet.paperSizeMm, resolveSheetFrame(p, sheet)),
      );
      expect(
        issues.any(
          (i) => i.item == 'dev_coil' && i.kind == ReadabilityKind.outside,
        ),
        isTrue,
      );
      final device = sheet.devices.single;
      final moved = p.copyWith(
        pages: [
          sheet.copyWith(
            devices: [device.copyWith(position: const Vec2(700, 300))],
          ),
          p.pages.last,
        ],
      );
      expect(_image(moved).bounds.center, const Offset(250, 370));
    },
  );

  for (final language in ['cs', 'en']) {
    testWidgets(
      'keyboard offsets move just the image in one edit ($language)',
      (tester) async {
        final original = Languages.current;
        addTearDown(() => Languages.current = original);
        Languages.current = language;
        final p = contactProject();
        final app = await mountEditor(tester, p);
        app.select({'dev_coil'});
        app.setPanel(SidePanel.properties);
        await tester.pumpAndSettle();
        Finder field(String label) => find.widgetWithText(TextField, label);
        final x = field(l10n.contactImageOffsetX);
        final y = field(l10n.contactImageOffsetY);
        await tester.ensureVisible(x);
        await tester.enterText(x, localDecimal('-135.5'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        tester.testTextInput.enterText(localDecimal('95.25'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(y).controller!.text,
          localDecimal('95.25'),
        );
        expect(app.project, same(p));
        for (var i = 0; i < 2; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(app.undoHistory, hasLength(1));
        expect(
          app.sheet.devices.single.position,
          p.pages.first.devices.single.position,
        );
        expect(_image(app.project).bounds.center, const Offset(324.5, 315.25));
        app.undo();
        expect(app.project.sameContent(p), isTrue);
        app.redo();
        await tester.pumpAndSettle();
        await tester.ensureVisible(y);
        await tester.enterText(y, '');
        await tester.ensureVisible(find.text(l10n.applyProperties));
        await tester.tap(find.text(l10n.applyProperties));
        await tester.pumpAndSettle();
        expect(find.text(l10n.enterValidNumbers), findsOneWidget);
        expect(app.undoHistory, hasLength(1));
        await tester.ensureVisible(find.text(l10n.contactImageReset));
        await tester.tap(find.text(l10n.contactImageReset));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(l10n.applyProperties));
        await tester.tap(find.text(l10n.applyProperties));
        await tester.pumpAndSettle();
        expect(app.project.sameContent(p), isTrue);
      },
    );

    testWidgets('a reference dialog saves one reversible edit ($language)', (
      tester,
    ) async {
      final original = Languages.current;
      addTearDown(() => Languages.current = original);
      Languages.current = language;
      final p = relayViews();
      final app = await mountEditor(tester, p);
      app.setSheet('contacts');
      app.select({'dev_contact'});
      app.setPanel(SidePanel.properties);
      await tester.pumpAndSettle();
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      await tap(find.text(l10n.referenceSettings));
      await tap(find.byKey(const ValueKey('preferred-occurrence')));
      await tap(find.textContaining('· copy1').last);
      await tap(find.byKey(const ValueKey('reference-order')));
      await tap(find.text(l10n.referenceOrderNumber).last);
      await tap(find.text(l10n.showTextReferences));
      await tap(find.text(l10n.referenceFirstOnly));
      await tap(find.text(l10n.automaticContactImages));
      await tap(find.widgetWithText(FilledButton, l10n.save));
      expect(app.undoHistory, hasLength(1));
      expect(app.project.referenceSettings.order, ReferenceOrder.number);
      expect(app.project.referenceSettings.firstOnly, isTrue);
      expect(app.project.referenceSettings.showReferences, isFalse);
      expect(
        _image(app.project).references.map((r) => r.target.device.id),
        unorderedEquals(['copy1', 'other']),
      );
      expect(
        _layout(
          app.project,
        ).references['dev_coil']!.every((r) => r.contactImage),
        isTrue,
      );
      expect(app.project.pages.last.deviceById('copy1')!.preferred, isTrue);
      app.undo();
      await tester.pumpAndSettle();
      expect(app.project.sameContent(p), isTrue);
      app.redo();
      await tester.pumpAndSettle();
      expect(_image(app.project).references, hasLength(2));
    });

    testWidgets(
      'project-wide reference settings reject a stale dialog ($language)',
      (tester) async {
        final original = Languages.current;
        addTearDown(() => Languages.current = original);
        Languages.current = language;
        final app = await mountEditor(tester, contactProject(image: null));
        app.setPanel(SidePanel.properties);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(l10n.referenceSettings));
        await tester.tap(find.text(l10n.referenceSettings));
        await tester.pumpAndSettle();
        expect(find.text(l10n.referenceFunction), findsNothing);
        await tester.tap(find.text(l10n.automaticContactImages));
        await tester.pumpAndSettle();
        app.renameSheet('Renamed');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, l10n.save));
        await tester.pumpAndSettle();
        expect(
          find.text(l10n.projectOrSheetChangedCloseThisDialog),
          findsOneWidget,
        );
        expect(app.project.referenceSettings.automaticContactImages, isFalse);
        expect(app.undoHistory, hasLength(1));
      },
    );

    testWidgets(
      'properties enable a bottom cross in one undo step ($language)',
      (tester) async {
        final original = Languages.current;
        addTearDown(() => Languages.current = original);
        Languages.current = language;
        final p = contactProject(image: null);
        final app = await mountEditor(tester, p);
        app.select({'dev_coil'});
        app.setPanel(SidePanel.properties);
        await tester.pumpAndSettle();
        Future<void> tap(Finder item) async {
          await tester.ensureVisible(item);
          await tester.tap(item);
          await tester.pumpAndSettle();
        }

        await tap(find.byKey(const ValueKey('contact-image')));
        await tap(find.byKey(const ValueKey('contact-image-form')));
        await tap(find.text(l10n.contactImageCross).last);
        await tap(find.byKey(const ValueKey('contact-image-bottom')));
        await tester.ensureVisible(find.text(l10n.applyProperties));
        await tap(find.text(l10n.articleAssign));
        expect(find.text(l10n.applyBeforeArticleChange), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(app.project, same(p));
        await tap(find.text(l10n.applyProperties));
        final settings = app.sheet.devices.single.labels.contactImage!;
        expect(settings.form, ContactImageForm.cross);
        expect(settings.place, ContactImagePlace.bottom);
        expect(_image(app.project).references, hasLength(5));
        expect(app.undoHistory, hasLength(1));
        app.undo();
        await tester.pumpAndSettle();
        expect(app.project.sameContent(p), isTrue);
        app.redo();
        await tester.pumpAndSettle();
        expect(
          _image(app.project).labels.single.text,
          translations(p.documentLanguage).spare,
        );
      },
    );
  }

  testWidgets('rebinding a main view transfers preference with the binding', (
    tester,
  ) async {
    final seed = contactProject(image: null);
    final engine = ProjectEngine(seed);
    engine.execute(const [
      SetPreferredOccurrence('signals', 'dev_open'),
    ], expectedRevision: 0);
    final initial = engine.project;
    final app = await mountEditor(tester, initial);
    final source = app.sheet.devices.single;
    Future<void> tap(Finder item) async {
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    Future<void> bind() async {
      showOccurrenceDialog(
        tester.element(find.byType(Scaffold).first),
        app,
        replace: source,
      );
      await tester.pumpAndSettle();
      await tap(find.byKey(const ValueKey('relay-coil')));
      await tap(find.textContaining('13, 14').last);
      for (final (i, pin) in definitionFor(source.kind!).ports.indexed) {
        await tap(find.byKey(ValueKey('relay-open-${pin.id}')));
        await tap(find.text('${13 + i}').last);
      }
    }

    await bind();
    await tap(find.widgetWithText(FilledButton, l10n.apply));
    expect(
      find.text(l10n.assignOccurrenceToComponent),
      findsNothing,
      reason: app.status,
    );
    expect(app.sheet.devices.single.functionId, 'open');
    expect(app.project.pages.last.deviceById('dev_open')!.preferred, isFalse);
    expect(
      app.resolver.preferredOccurrence('relay', 'open')!.device.id,
      source.id,
    );
    expect(app.undoHistory, hasLength(1));
    app.undo();
    await tester.pumpAndSettle();
    expect(app.project.sameContent(initial), isTrue);
    await bind();
    app.renameSheet('Renamed');
    await tap(find.widgetWithText(FilledButton, l10n.apply));
    expect(find.text(l10n.assignOccurrenceToComponent), findsOneWidget);
    expect(app.sheet.devices.single.functionId, 'coil');
    expect(app.project.pages.last.deviceById('dev_open')!.preferred, isTrue);
  });

  testWidgets('a cross of unplaced functions has labels and no navigation', (
    tester,
  ) async {
    final seed = contactProject(image: null);
    final project = seed.copyWith(pages: [seed.pages.first]);
    final app = await mountEditor(tester, project);
    app.select({'dev_coil'});
    app.setPanel(SidePanel.properties);
    await tester.pumpAndSettle();
    for (final item in [
      find.byKey(const ValueKey('contact-image')),
      find.byKey(const ValueKey('contact-image-form')),
      find.text(l10n.contactImageCross).last,
      find.text(l10n.applyProperties),
    ]) {
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }
    final image = _image(app.project);
    expect(image.references, isEmpty);
    expect(image.labels.map((l) => l.text), List.filled(6, 'Spare'));
    expect(
      ProjectQueries(
        app.project,
      ).referenceRows('dev_coil').map((r) => r['functionId']),
      ['power', 'open', 'closed', 'change', 'reserve'],
    );
    expect(app.undoHistory, hasLength(1));
  });

  test(
    'moving and resetting an automatic image preserve inherited visibility',
    () {
      final project = contactProject(image: null).copyWith(
        referenceSettings: const ReferenceSettings(
          automaticContactImages: true,
        ),
      );
      final engine = ProjectEngine(project);
      SchematicLabel image() => _layout(engine.project)
          .editableLabels('dev_coil')
          .singleWhere((label) => label.part == LabelPart.contactImage);
      Sheet page() => engine.project.pages.first;
      void change(EcadCommand command) =>
          engine.execute([command], expectedRevision: engine.project.revision);
      const hide = SetReferenceOverrides(
        'relay',
        'coil',
        automaticContactImages: false,
      );
      const center = Offset(735, 440);
      change(image().move(page(), center));
      expect(image().hasAnchor(page()), isTrue);
      expect(page().devices.single.labels.contactImage, isNull);
      final saved = EcadProject.fromJson(
        jsonDecode(jsonEncode(engine.project)),
      );
      expect(saved.sameContent(engine.project), isTrue);
      expect(_image(saved).bounds.center, center);
      change(hide);
      expect(_layout(engine.project).contactImages, isEmpty);
      engine.undo();
      expect(_image(engine.project).bounds.center, center);
      change(image().move(page(), null));
      expect(image().hasAnchor(page()), isFalse);
      expect(engine.project.sameContent(project), isTrue);
      change(hide);
      expect(_layout(engine.project).contactImages, isEmpty);
      engine.undo();
      engine.undo();
      expect(_image(engine.project).bounds.center, center);
    },
  );

  testWidgets('a keyboard reset keeps automatic visibility', (tester) async {
    final p = contactProject(image: null).copyWith(
      referenceSettings: const ReferenceSettings(automaticContactImages: true),
    );
    final app = await mountEditor(tester, p);
    app.select({'dev_coil'});
    app.setPanel(SidePanel.properties);
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      final item = find.text(text);
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    for (final (label, value) in [
      (l10n.contactImageOffsetX, '235'),
      (l10n.contactImageOffsetY, '150'),
    ]) {
      final item = find.widgetWithText(TextField, label);
      await tester.ensureVisible(item);
      await tester.enterText(item, value);
      await tester.pumpAndSettle();
    }
    await tap(l10n.applyProperties);
    expect(_image(app.project).bounds.center, const Offset(695, 370));
    expect(app.sheet.devices.single.labels.contactImage, isNull);
    await tap(l10n.contactImageReset);
    await tap(l10n.applyProperties);
    expect(app.project.sameContent(p), isTrue);
    expect(app.undoHistory, hasLength(2));
  });

  testWidgets(
    'a contact image drags and resets independently of its coil and caption',
    (tester) async {
      final project = contactProject();
      final app = await mountEditor(tester, project);
      Offset screen(Offset offset) =>
          screenPoint(tester, app, Vec2(offset.dx, offset.dy));
      final before = _image(project).bounds;
      final caption = _layout(project).captions['dev_coil'];
      const delta = Offset(-240, 70);
      final move = await tester.startGesture(screen(before.center));
      await move.moveTo(screen(before.center + delta));
      await move.up();
      await tester.pumpAndSettle();
      expect(
        (_image(app.project).bounds.center - before.center - delta).distance,
        lessThan(.001),
      );
      expect(
        app.sheet.devices.single.position,
        project.pages.first.devices.single.position,
      );
      expect(_layout(app.project).captions['dev_coil'], caption);
      expect(app.undoHistory, hasLength(1));
      await rightClick(tester, screen(_image(app.project).bounds.center));
      await tester.tap(find.text(l10n.resetLabel));
      await tester.pumpAndSettle();
      expect(_image(app.project).bounds, before);
      expect(app.project.sameContent(project), isTrue);
      app.undo();
      expect(app.sheet.devices.single.labels.contactImage!.anchor, isNotNull);
      app.redo();
      expect(app.project.sameContent(project), isTrue);
    },
  );

  testWidgets('identical text in a contact image opens the chosen occurrence', (
    tester,
  ) async {
    final base = relayViews(wrap: true);
    final first = base.pages.first;
    final source = first.devices.single.copyWith(
      labels: DeviceLabels(
        contactImage: const ContactImageSettings(form: ContactImageForm.cross),
      ),
    );
    final p = base.copyWith(
      pages: [
        first.copyWith(devices: [source]),
        ...base.pages.skip(1),
      ],
    );
    final app = await mountEditor(tester, p);
    final links = _image(p).references;
    expect(links[0].text, links[1].text);
    expect(links.map((r) => r.target.device.id), ['dev_contact', 'other']);
    expect(
      _layout(p).references[source.id]!
          .where((r) => !r.contactImage)
          .map((r) => r.target.device.id)
          .toSet(),
      {'copy1', 'copy2'},
    );
    expect(
      _layout(p).references[source.id]!
          .where((r) => r.target.device.id == 'copy1')
          .length,
      greaterThan(1),
    );
    final center = links[1].bounds.center;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tapAt(screenPoint(tester, app, Vec2(center.dx, center.dy)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(app.sheet.id, 'contacts');
    expect(app.selectedIds, {'other'});
    expect(app.canUndo, isFalse);
  });

  testWidgets('a locked image still opens the exact contact without editing', (
    tester,
  ) async {
    final base = contactProject();
    final p = base.copyWith(
      pages: [base.pages.first.copyWith(locked: true), base.pages.last],
    );
    final app = await mountEditor(tester, p);
    final link = _image(p).references.last;
    final center = link.bounds.center;
    expect(app.viewport.canInteract, isFalse);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tapAt(screenPoint(tester, app, Vec2(center.dx, center.dy)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(app.sheet.id, link.target.sheet.id);
    expect(app.selectedIds, {link.target.device.id});
    expect(app.project, same(p));
    expect(app.canUndo, isFalse);
  });
}

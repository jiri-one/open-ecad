// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';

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
    'bottom images respect the usable area and the cross omits reserves and pin text',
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
          expect(image.labels, isEmpty);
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
          expect(svg, isNot(contains('>Spare</text>')));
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
        expect(_image(app.project).labels, isEmpty);
      },
    );
  }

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
    expect(
      links.where((r) => r.target.device.id == 'copy1').length,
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
}

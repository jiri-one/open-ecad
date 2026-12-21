// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-canvas/src/editor/tests.rs: caption, pin and continuation drags.
// openecraft-core/src/render/pin_labels/tests.rs: grouped pins, visibility,
// preferred sides, graphic clearance and transformed anchors.
// openecraft-core/src/render/tests.rs: fixed captions.
// openecraft-api/src/builtin/drawing/tests.rs: shared placement and reset.
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/editor/layout_diagnostics.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/support.dart';
import 'continuation_fixtures.dart' show continuationProject;
import 'mirror_test.dart' show mountEditor, screenPoint, rightClick;
import 'clipboard_service_test.dart' show capture, prepare;

EcadProject _project(Device d, {List<Device> extra = const []}) =>
    syntheticProject(
      id: 'p',
      name: 'Labels',
      pages: [
        Sheet(
          id: 's',
          name: 'Wiring',
          number: '1',
          showFrame: false,
          devices: [d, ...extra],
        ),
      ],
    );

SchematicLayout _layout(EcadProject project) =>
    SchematicLayout(ProjectResolver(project), project.pages.first);
Vec2 _point(Offset o) => Vec2(o.dx, o.dy);

Device _group() => block('group', const Vec2(300, 300), PortSide.top).copyWith(
  symbol: PortBlockSpec(
    width: 80,
    height: 40,
    ports: [
      for (final id in ['a', 'b', 'c'])
        BlockPort(id: id, terminalId: 't$id', side: PortSide.top, fraction: .5),
    ],
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'built-in pin labels stay clear of symbols and keep the usual side when free',
    () {
      for (final def in SymbolCatalog.definitions.where(
        (d) => !d.isLogical && !d.isTerminal,
      )) {
        final device = syntheticDevice(
          id: 'd',
          kind: def.kind,
          position: const Vec2(450, 350),
        );
        final ports = _layout(_project(device)).ports['d']!;
        for (final label in ports) {
          expect(
            label.bounds.overlaps(symbolBounds(device)),
            isFalse,
            reason: '${def.kind} ${label.text}',
          );
          if (def.kind == DeviceKind.fuse) {
            expect(label.bounds.left, greaterThan(device.position.x));
          }
        }
      }
    },
  );

  test(
    'a common point has a single label with separate electrical identities',
    () {
      final device = _group();
      final project = _project(device);
      final engine = ProjectEngine(project);
      final layout = _layout(project);
      expect(layout.ports[device.id]!.single.text, 'a/b/c');
      final label = layout
          .editableLabels(device.id)
          .singleWhere((l) => l.part == LabelPart.pin);
      const center = Offset(550, 250);
      engine.execute([label.move(project.pages.single, center)]);
      final saved = engine.project.pages.single.devices.single;
      expect(saved.labels.pins.keys, ['a']);
      expect(
        _layout(engine.project).ports[saved.id]!.single.bounds.center,
        center,
      );
      expect(
        ProjectResolver(engine.project).ports(saved).map((p) => p.node).toSet(),
        hasLength(3),
      );
      expect(
        ProjectExportService().svg(engine.project).split('>a/b/c<'),
        hasLength(2),
      );
      final paste = prepare(
        capture(engine.project, {saved.id}),
        engine.project,
      );
      expect(
        paste.preview.pages.single.devices.single.labels.toJson(),
        saved.labels.toJson(),
      );
    },
  );

  test('preferred sides turn with the symbol and give way to an obstacle', () {
    final source = block('a', const Vec2(400, 300), PortSide.top);
    final spec = source.symbol as PortBlockSpec;
    final d = source.copyWith(
      symbol: spec.copyWith(
        ports: [spec.ports.single.copyWith(labelSide: PortSide.left)],
      ),
    );
    for (final angle in [0.0, 90.0, 180.0, 270.0]) {
      for (final mirror in [true, false]) {
        final turned = d.copyWith(rotation: angle, mirrored: mirror);
        final pin = _layout(_project(turned)).ports['a']!.single;
        final local = turned.transform.toLocal(_point(pin.bounds.center));
        expect(local.x, lessThan(0), reason: '$angle $mirror');
        expect(local.y, lessThan(-10));
      }
    }
    final obstacle = block('b', const Vec2(380, 280), PortSide.left);
    final project = _project(d, extra: [obstacle]);
    expect(_layout(project).ports['a']!.single.bounds.left, greaterThan(400));
    final fixed = d.copyWith(
      labels: DeviceLabels(
        pins: const {'port': PinLabel(anchor: Vec2(-20, -20))},
      ),
    );
    expect(
      _layout(
        _project(fixed, extra: [obstacle]),
      ).ports['a']!.single.bounds.center,
      const Offset(380, 280),
    );
  });

  test('a later manual placement takes priority over an automatic label', () {
    final d = block('a', const Vec2(400, 300), PortSide.top);
    final other = block('b', const Vec2(700, 300), PortSide.top);
    final first = _layout(_project(d)).ports['a']!.single.bounds;
    final local = other.transform.toLocal(_point(first.center));
    for (final labels in [
      DeviceLabels(pins: {'port': PinLabel(anchor: local)}),
      DeviceLabels(caption: local),
    ]) {
      final fixed = other.copyWith(labels: labels);
      for (final project in [
        _project(d, extra: [fixed]),
        _project(fixed, extra: [d]),
      ]) {
        final layout = _layout(project);
        final manual =
            labels.caption == null
                ? layout.ports['b']!.single.bounds
                : layout.captions['b']!;
        expect(manual.center, first.center);
        expect(layout.ports['a']!.single.bounds.overlaps(manual), isFalse);
      }
    }
  });

  for (final name in [true, false]) {
    test(
      'a fixed continuation ${name ? "name" : "reference"} takes priority over a pin',
      () {
        final base = DemoProject.create(language: 'en');
        final sheet = base.pages.first;
        final device = sheet.devices.single;
        final pin = _layout(base).ports[device.id]!.first;
        final marker = sheet.continuations.first;
        final center = pin.bounds.center + const Offset(10, 0);
        final anchor = marker.labelTransform.toLocal(_point(center));
        final changed = marker.copyWith(
          nameAnchor: name ? anchor : null,
          referenceAnchor: name ? null : anchor,
        );
        final project = base.copyWith(
          pages: [
            sheet.copyWith(
              continuations: [changed, ...sheet.continuations.skip(1)],
            ),
            ...base.pages.skip(1),
          ],
        );
        final layout = _layout(project);
        final label = layout.markerLabels[marker.id]!;
        final fixed = name ? label.nameBounds : label.referenceBounds;
        expect(fixed.center, center);
        expect(fixed.overlaps(pin.bounds), isTrue);
        expect(fixed.overlaps(layout.ports[device.id]!.first.bounds), isFalse);
      },
    );
  }

  test('four preferred sides align a row without moving its pins', () {
    final d = block('d', const Vec2(400, 300), PortSide.top).copyWith(
      symbol: PortBlockSpec(
        width: 240,
        height: 40,
        ports: [
          for (int i = 1; i <= 4; i++)
            BlockPort(
              id: 'p$i',
              terminalId: 't$i',
              side: PortSide.top,
              fraction: i / 5,
              labelSide: PortSide.left,
            ),
        ],
      ),
    );
    final labels = _layout(_project(d)).ports['d']!;
    expect(labels.map((l) => l.bounds.top).toSet(), hasLength(1));
    expect(
      labels.every((l) => l.bounds.right < l.port.geometry.point.x),
      isTrue,
    );
  });

  test(
    'local caption and pin anchors survive turns, reflection and export as upright text',
    () async {
      final device = _group().copyWith(
        labels: DeviceLabels(
          caption: const Vec2(120, 60),
          pins: const {'a': PinLabel(anchor: Vec2(90, -85))},
        ),
      );
      final export = ProjectExportService();
      for (final angle in [0.0, 90.0, 180.0, 270.0]) {
        for (final mirror in [true, false]) {
          final d = device.copyWith(rotation: angle, mirrored: mirror);
          final project = EcadProject.fromJson(
            jsonDecode(jsonEncode(_project(d))),
          );
          final layout = _layout(project);
          final tag = layout.captions[d.id]!;
          final pin = layout.ports[d.id]!.single;
          expect(_point(tag.center), d.transform.toWorld(d.labels.caption!));
          expect(
            _point(pin.bounds.center),
            d.transform.toWorld(d.labels.pins['a']!.anchor!),
          );
          final svg = export.svg(project);
          final match =
              RegExp(
                r'<text x="([^ "]+)[^"]*" y="([^"]+)" font-size="9"[^>]*>a/b/c</text>',
              ).firstMatch(svg)!;
          expect(double.parse(match.group(1)!), closeTo(pin.bounds.left, 1e-5));
          expect(
            double.parse(match.group(2)!),
            closeTo(pin.baselines.single, 1e-5),
          );
          expect(
            svg.substring(0, match.start).lastIndexOf('</g>'),
            greaterThan(svg.indexOf('data-device="group"')),
          );
          if (mirror && angle == 90) {
            expect(await export.pdf(project), isNotEmpty);
          }
        }
      }
    },
  );

  test('hiding a designation preserves its port, wire path and net', () {
    final base = wiredPoles();
    final sheet = base.pages.single;
    final d = sheet.devices.first;
    final resolver = ProjectResolver(base);
    final before = resolver.ports(d).first;
    final first = sheet.wires.first;
    final label = _layout(
      base,
    ).editableLabels('q').firstWhere((l) => l.portId == before.ref.portId);
    final engine = ProjectEngine(base)
      ..execute([label.editPin(sheet, (p) => p.copyWith(hidden: true))]);
    final saved = engine.project.pages.single;
    final after = ProjectResolver(engine.project);
    expect(
      _layout(engine.project).ports['q']!.any((l) => l.port.ref == before.ref),
      isFalse,
    );
    expect(
      after.port(saved.devices.first, before.ref.portId)!.geometry.point,
      before.geometry.point,
    );
    expect(
      after.wirePath(saved, saved.wires.first),
      resolver.wirePath(sheet, first),
    );
    expect(
      ConnectivityIndex.build(
        engine.project,
      ).connected(before.node, after.nodeFor(saved, first.to)!),
      isTrue,
    );
    expect(
      ProjectExportService().svg(engine.project),
      contains('cx="280" cy="290" r="2.4"'),
    );
  });

  for (final lang in ['cs', 'en']) {
    testWidgets(
      'drag and reset a grouped pin and the caption independently ($lang)',
      (tester) async {
        final old = Languages.current;
        addTearDown(() => Languages.current = old);
        Languages.current = lang;
        final base = _project(_group());
        final app = await mountEditor(tester, base);
        Offset screen(Offset offset) =>
            screenPoint(tester, app, _point(offset));
        Rect pin() => _layout(app.project).ports['group']!.single.bounds;
        Rect tag() => _layout(app.project).captions['group']!;
        final start = pin();
        final caption = tag();
        final gesture = await tester.startGesture(screen(start.center));
        await gesture.moveTo(screen(const Offset(220, 200)));
        await tester.pump();
        expect(app.project, same(base));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await gesture.up();
        await tester.pump();
        expect(app.canUndo, isFalse);
        final move = await tester.startGesture(screen(start.center));
        await move.moveTo(screen(const Offset(220, 200)));
        await move.up();
        await tester.pumpAndSettle();
        expect(
          (pin().center - const Offset(220, 200)).distance,
          lessThan(.001),
        );
        expect(app.sheet.devices.single.labels.pins.keys, ['a']);
        expect(app.sheet.devices.single.position, const Vec2(300, 300));
        expect(tag(), caption);
        expect(app.undoHistory, hasLength(1));
        await rightClick(tester, screen(pin().center));
        await tester.tap(find.text(l10n.resetLabel));
        await tester.pumpAndSettle();
        expect(pin(), start);
        expect(
          app.sheet.devices.single.toJson(),
          base.pages.single.devices.single.toJson(),
        );
        await tester.dragFrom(screen(tag().center), const Offset(80, 60));
        await tester.pumpAndSettle();
        expect(tag(), isNot(caption));
        expect(pin(), start);
        expect(app.sheet.devices.single.position, const Vec2(300, 300));
        app.undo();
        await tester.pump();
        expect(tag(), caption);
        app.redo();
        await tester.pump();
        expect(tag(), isNot(caption));
      },
    );
  }

  testWidgets('inspecting an overrun leaves the selection and history intact', (
    tester,
  ) async {
    final d = _group().copyWith(
      labels: DeviceLabels(caption: const Vec2(-500, 0)),
    );
    final app = await mountEditor(tester, _project(d));
    app.select({d.id});
    await tester.pumpAndSettle();
    final before = screenPoint(tester, app, d.position);
    final warning = tester.getCenter(find.byType(LayoutDiagnostics));
    const delta = Offset(-80, -70);
    final pan = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await pan.addPointer(location: warning);
    await pan.down(warning);
    await pan.moveTo(warning + delta);
    await pan.up();
    await pan.removePointer();
    await tester.pumpAndSettle();
    expect(screenPoint(tester, app, d.position) - before, delta);
    expect(find.text(l10n.layoutWarnings), findsNothing);
    await tester.tap(find.byType(LayoutDiagnostics));
    await tester.pumpAndSettle();
    expect(find.text(l10n.layoutWarnings), findsOneWidget);
    expect(app.selectedIds, {d.id});
    expect(app.canUndo, isFalse);
  });

  testWidgets('pin menu converts the page side and restores hidden labels', (
    tester,
  ) async {
    final app = await mountEditor(
      tester,
      _project(_group().copyWith(mirrored: true)),
    );
    List<PortAnnotation> pins() => _layout(app.project).ports['group']!;
    Offset screen(Offset at) => screenPoint(tester, app, _point(at));
    Future<void> choose(Offset at, String action) async {
      await rightClick(tester, screen(at));
      await tester.tap(find.text(action).last);
      await tester.pumpAndSettle();
    }

    await choose(pins().single.bounds.center, l10n.left);
    final left = pins().single.bounds;
    expect(left.right, lessThan(300));
    expect(app.sheet.devices.single.labels.pins['a']!.side, PortSide.right);
    await choose(left.center, l10n.hidePinLabel);
    expect(pins(), isEmpty);
    await choose(const Offset(300, 300), l10n.showPinLabels);
    expect(pins().single.bounds, left);
    await choose(left.center, l10n.autoLabelSide);
    expect(app.sheet.devices.single.labels.automatic, isTrue);
    expect(app.undoHistory, hasLength(4));
  });

  testWidgets(
    'a terminal number follows the reflected arm and the strip keeps its own anchor',
    (tester) async {
      final base = terminalProject({'x': const Vec2(500, 400)});
      final sheet = base.pages.single;
      final d = sheet.devices.single;
      final terminal = d.copyWith(
        symbol: (d.symbol as TerminalSymbolSpec).copyWith(
          sides: {PortSide.left},
        ),
        labels: DeviceLabels(caption: const Vec2(60, -55)),
      );
      final project = base.copyWith(
        pages: [
          sheet.copyWith(devices: [terminal]),
        ],
      );
      final app = await mountEditor(tester, project);
      List<SchematicTextLine> labels() => _layout(app.project).terminals['x']!;
      Offset screen(Offset at) => screenPoint(tester, app, _point(at));
      final caption = labels().first.bounds;
      expect(caption.center, const Offset(560, 345));
      final number = labels().last.bounds;
      final gesture = await tester.startGesture(screen(number.center));
      await gesture.moveTo(screen(const Offset(460, 460)));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(labels().first.bounds, caption);
      expect(
        (labels().last.bounds.center - const Offset(460, 460)).distance,
        lessThan(.001),
      );
      app.select({'x'});
      app.mirrorSelection();
      await tester.pumpAndSettle();
      expect(
        (labels().last.bounds.center - const Offset(540, 460)).distance,
        lessThan(.001),
      );
      expect(labels().first.bounds.center, const Offset(440, 345));
      expect(
        worldPortPosition(app.sheet.devices.single, 'left'),
        const Vec2(510, 400),
      );
      for (final dx in [-9.0, 9.0]) {
        final drag = await tester.startGesture(screen(Offset(502 + dx, 370)));
        await drag.moveTo(screen(Offset(500 + dx, 402)));
        await drag.up();
        await tester.pumpAndSettle();
        expect(app.selectedIds, dx < 0 ? isEmpty : equals({'x'}));
      }
      app.undo();
      await tester.pumpAndSettle();
      expect(labels().first.bounds, caption);
      app.undo();
      await tester.pumpAndSettle();
      expect(labels().last.bounds, number);
    },
  );

  testWidgets(
    'a continuation name and reference move separately with the wire fixed',
    (tester) async {
      final base = continuationProject(sameSheet: 0);
      final app = await mountEditor(tester, base);
      final marker = app.sheet.continuationById('source')!;
      final wire = app.sheet.wires.single;
      final points = app.resolver.wirePath(app.sheet, wire);
      ContinuationCrossReference read() =>
          _layout(app.project).markerLabels['source']!;
      final name = read().nameBounds;
      final reference = read().referenceBounds;
      await rightClick(tester, screenPoint(tester, app, _point(name.center)));
      expect(tester.takeException(), isNull);
      await tester.dragFrom(
        screenPoint(tester, app, _point(name.center)),
        const Offset(0, -65),
      );
      await tester.pumpAndSettle();
      expect(read().nameBounds, isNot(name));
      expect(read().referenceBounds, reference);
      final moved = read().nameBounds;
      await tester.dragFrom(
        screenPoint(tester, app, _point(reference.center)),
        const Offset(0, 70),
      );
      await tester.pumpAndSettle();
      expect(read().nameBounds, moved);
      expect(read().referenceBounds, isNot(reference));
      expect(app.sheet.continuationById('source')!.position, marker.position);
      expect(app.resolver.wirePath(app.sheet, app.sheet.wires.single), points);
      expect(app.undoHistory, hasLength(2));
      final loaded = EcadProject.fromJson(jsonDecode(jsonEncode(app.project)));
      expect(_layout(loaded).markerLabels['source']!.nameBounds, moved);
      final paste = prepare(capture(loaded, {'source'}), loaded);
      const mirror = SymbolTransform(mirrored: true);
      final changed = paste.transformed(mirror);
      final mirrored = _layout(changed.preview).markerLabels.values.single;
      final original = _layout(paste.preview).markerLabels.values.single;
      expect(
        mirrored.nameBounds.center.dx,
        closeTo(2 * paste.anchor.x - original.nameBounds.center.dx, .001),
      );
      expect(
        mirrored.referenceBounds.center.dx,
        closeTo(2 * paste.anchor.x - original.referenceBounds.center.dx, .001),
      );
      expect(
        changed.transformed(mirror).preview.toJson(),
        paste.preview.toJson(),
      );
      expect(ProjectExportService().svg(loaded), contains('>SIGNAL</text>'));
      expect(
        await tester.runAsync(() => ProjectExportService().pdf(loaded)),
        isNotEmpty,
      );
    },
  );
}

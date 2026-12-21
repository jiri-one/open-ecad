import 'model_fixtures.dart';
import 'package:open_ecad/l10n/language.dart';
import 'print_pixels.dart';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/services/ecad_services.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _palette = CanvasPalette(
  background: Colors.white,
  paper: Colors.white,
  ink: Colors.black,
  muted: Colors.black,
  grid: Colors.black,
  selection: Colors.black,
  wire: Colors.black,
  sheetBorder: Colors.black,
  highContrast: true,
);

Future<Iterator<Invocation>> _draws(
  WidgetTester tester,
  DeviceKind kind,
) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SymbolPreview(kind: kind, palette: _palette, size: 64),
      ),
    ),
  );
  final painter = tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!;
  final canvas = TestRecordingCanvas();
  painter.paint(canvas, const Size(64, 64));
  return canvas.invocations
      .map((call) => call.invocation)
      .where((i) => i.memberName.toString().contains('draw'))
      .iterator;
}

Offset _offset(Vec2 v) => Offset(v.x, v.y);

void _compareGlyph(SymbolDefinition d, Iterator<Invocation> draws) {
  final elements =
      RegExp(
        r'<(?:path|circle|text)\b[^>]+>',
      ).allMatches(ProjectExportService.symbolSvg(d.kind)).iterator;
  final key = d.kind.key;
  for (final shape in d.graphics) {
    expect(elements.moveNext(), isTrue, reason: key);
    final svg = elements.current[0]!;
    final filled = switch (shape) {
      SymbolPath(:final filled) || SymbolCircle(:final filled) => filled,
      SymbolText() => false,
    };
    if (shape is! SymbolText) {
      expect(svg.contains('fill='), filled, reason: key);
    }
    for (final style in [
      if (filled) PaintingStyle.fill,
      PaintingStyle.stroke,
    ]) {
      expect(draws.moveNext(), isTrue, reason: key);
      final args = draws.current.positionalArguments;
      final call = draws.current.memberName;
      if (shape is! SymbolText) {
        expect((args.last as Paint).style, style, reason: key);
      }
      switch (shape) {
        case SymbolPath(:final points, :final closed):
          final numbers =
              RegExp(r'-?\d+(?:\.\d+)?')
                  .allMatches(svg.split('"')[1])
                  .map((m) => double.parse(m[0]!))
                  .toList();
          expect(numbers, hasLength(points.length * 2), reason: key);
          expect(svg.contains(' Z'), closed, reason: key);
          for (final (i, p) in points.indexed) {
            expect(numbers[i * 2], closeTo(p.x, 1e-6), reason: key);
            expect(numbers[i * 2 + 1], closeTo(p.y, 1e-6), reason: key);
          }
          if (points.length == 2) {
            expect(call, #drawLine, reason: key);
            expect(args.take(2), points.map(_offset), reason: key);
          } else {
            expect(call, #drawPath, reason: key);
            final metric = (args.first as Path).computeMetrics().single;
            expect(metric.isClosed, closed, reason: key);
            var length = 0.0;
            for (final (i, p) in points.indexed) {
              if (i > 0) length += p.distanceTo(points[i - 1]);
              final at = metric.getTangentForOffset(length)!.position;
              expect((at - _offset(p)).distance, lessThan(.001), reason: key);
            }
            if (closed) length += points.first.distanceTo(points.last);
            expect(metric.length, closeTo(length, .001), reason: key);
          }
        case SymbolCircle(:final center, :final radius):
          expect(call, #drawCircle, reason: key);
          expect(args.take(2), [_offset(center), radius], reason: key);
          final values = RegExp(
            r'(?:cx|cy|r)="([^"]+)"',
          ).allMatches(svg).map((m) => double.parse(m[1]!));
          expect(values, [
            closeTo(center.x, 1e-6),
            closeTo(center.y, 1e-6),
            closeTo(radius, 1e-6),
          ], reason: key);
        case SymbolText(:final centered, :final position):
          expect(call, #drawParagraph, reason: key);
          final paragraph = args[0] as ui.Paragraph;
          final offset = args[1] as Offset;
          expect(
            offset.dx + (centered ? paragraph.maxIntrinsicWidth / 2 : 0),
            closeTo(position.x, .001),
            reason: key,
          );
          expect(
            offset.dy + paragraph.alphabeticBaseline,
            closeTo(shape.baseline, .001),
            reason: key,
          );
          expect(
            svg,
            contains('text-anchor="${centered ? 'middle' : 'start'}"'),
            reason: key,
          );
      }
    }
  }
  expect(draws.moveNext(), isFalse, reason: key);
  expect(elements.moveNext(), isFalse, reason: key);
}

Device _device(String designation, DeviceKind kind, double x, double y) =>
    testBuiltin(
      id: designation.substring(1).toLowerCase(),
      kind: kind,
      designation: designation,
      position: Vec2(x, y),
    );

Wire _wire(String id, Device from, String fromPort, Device to, String toPort) =>
    Wire(
      id: id,
      from: TerminalRef(deviceId: from.id, portId: fromPort),
      to: TerminalRef(deviceId: to.id, portId: toPort),
    );

Future<(EditorController, Finder)> _openLibrary(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final app = EditorController();
  addTearDown(app.dispose);
  await tester.pumpWidget(OpenEcadApp(controller: app));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(Tab, 'Značky'));
  await tester.pumpAndSettle();
  final search = find.byWidgetPredicate(
    (widget) =>
        widget is TextField && widget.decoration?.hintText == 'Najít značku…',
  );
  return (app, search);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('create a project copy, preview and place it in one step', (
    tester,
  ) async {
    final (app, search) = await _openLibrary(tester);
    final project = app.project;
    await tester.tap(find.text('Vlastní značky'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kopírovat značku IEC'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Zkušební vzor');
    await tester.enterText(find.byType(TextFormField).at(1), 'Zařízení');
    await tester.tap(find.text('Zkontrolovat změny'));
    await tester.pumpAndSettle();
    expect(app.project, same(project));
    await tester.tap(
      find.widgetWithText(FilledButton, translations('cs').apply),
    );
    await tester.pumpAndSettle();
    expect(app.project.customSymbols.single.name, 'Zkušební vzor');
    expect(app.project.customSymbols.single.library, 'Zařízení');
    await tester.enterText(search, 'zarizeni');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zkušební vzor').last);
    await tester.pumpAndSettle();
    expect(app.placingDevice!.snapshot!.name, 'Zkušební vzor');
    app.undo();
    expect(app.project.customSymbols, isEmpty);
    expect(app.placingDevice, isNull);
  });

  testWidgets('canvas and vector export use every IEC primitive', (
    tester,
  ) async {
    for (final d in SymbolCatalog.definitions) {
      _compareGlyph(d, await _draws(tester, d.kind));
    }
  });

  testWidgets('library finds, describes and places the new symbols', (
    tester,
  ) async {
    final (app, search) = await _openLibrary(tester);
    for (final (query, labels, subtitle) in [
      ('tripolovy jistic', ['Třípólový jistič'], 'Q · 6 připojovacích bodů'),
      (
        'transformator proudu',
        ['Transformátor proudu'],
        'T · 4 připojovací body',
      ),
      ('pojistka', ['Pojistka'], 'F · 2 připojovací body'),
      ('metr', ['Ampérmetr', 'Voltmetr'], 'P · 2 připojovací body'),
      ('rozpinaci kontakt', ['Rozpínací kontakt'], 'K · 2 připojovací body'),
      ('spínací tlačítko', ['Spínací tlačítko'], 'S · 2 připojovací body'),
      ('odpojovač', ['Odpojovač', 'Třípólový odpojovač'], null),
    ]) {
      await tester.enterText(search, query);
      await tester.pumpAndSettle();
      for (final label in labels) {
        expect(find.text(label), findsOneWidget, reason: query);
      }
      if (subtitle != null) {
        expect(find.text(subtitle), findsWidgets, reason: query);
      }
    }

    await tester.enterText(search, 'třípólový jistič');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Třípólový jistič'));
    await tester.pumpAndSettle();
    expect(app.mode, CanvasMode.place);
    expect(app.placingKind, DeviceKind.threePoleBreaker);
    final count = app.sheet.devices.length;
    await tester.tapAt(tester.getCenter(find.byType(SchematicCanvas)));
    await tester.pumpAndSettle();
    expect(app.sheet.devices, hasLength(count + 1));
    final placed = app.sheet.devices.last;
    expect(placed.kind, DeviceKind.threePoleBreaker);
    expect(app.componentFor(placed).designation, matches(RegExp(r'^-Q\d+$')));
    expect(app.selectedIds, {placed.id});
    app.cancelTool();
    app.rotateSelection();
    await tester.pumpAndSettle();
    expect(app.sheet.deviceById(placed.id)!.rotation, 90);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('library groups symbols and filters actual pole variants', (
    tester,
  ) async {
    final (app, search) = await _openLibrary(tester);
    expect(find.text('Cívky a relé'), findsWidgets);
    await tester.enterText(search, 'CI\u0301VKA RELE');
    await tester.pumpAndSettle();
    expect(find.text('Cívka relé'), findsOneWidget);
    expect(find.text('Jistič'), findsNothing);
    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    for (final (filter, breaker, disconnector, poles) in [
      ('1P', DeviceKind.breaker, DeviceKind.disconnector, '1P'),
      ('2P', DeviceKind.cb2, DeviceKind.isol2, '2P'),
      ('4P', DeviceKind.cb4, DeviceKind.isol4, '4P'),
      (
        '3P',
        DeviceKind.threePoleBreaker,
        DeviceKind.threePoleDisconnector,
        '3P',
      ),
    ]) {
      await tester.tap(
        find.descendant(
          of: find.byType(SegmentedButton<int?>),
          matching: find.text(filter),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cívka relé'), findsNothing);
      for (final kind in [breaker, disconnector]) {
        final label = SymbolCatalog.definitionFor(kind).label;
        await tester.enterText(search, label);
        await tester.pumpAndSettle();
        final tile = find.byTooltip('Vložit: $label');
        expect(
          find.descendant(of: tile, matching: find.text(poles)),
          findsOneWidget,
        );
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(app.placingKind, kind);
      }
    }
    await tester.enterText(search, ' jistic ');
    await tester.pumpAndSettle();
    expect(find.text('Třípólový jistič'), findsOneWidget);
    expect(find.text('Jistič'), findsNothing);
    await tester.tap(find.text('Vše'));
    await tester.pumpAndSettle();
    expect(find.text('Jistič'), findsOneWidget);
    await tester.enterText(search, 'odpojovac 3P');
    await tester.pumpAndSettle();
    expect(find.text('Třípólový odpojovač'), findsOneWidget);
    expect(find.text('Odpojovač'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('category filter and Czech search select from one group', (
    tester,
  ) async {
    final (app, search) = await _openLibrary(tester);
    await tester.tap(find.text('Všechny kategorie').hitTestable().first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jištění a ochrany').hitTestable().last);
    await tester.pumpAndSettle();
    await tester.enterText(search, 'proudovy chranic');
    await tester.pumpAndSettle();
    expect(find.text('Cívka relé'), findsNothing);
    await tester.tap(find.text('Dvoupólový proudový chránič'));
    await tester.pumpAndSettle();
    expect(app.placingKind, DeviceKind.rcd2);
    await tester.enterText(search, 'civka');
    await tester.pumpAndSettle();
    expect(find.text('Žádná odpovídající značka.'), findsOneWidget);
  });

  testWidgets('library terminal opens the strip and port chooser', (
    tester,
  ) async {
    final (app, search) = await _openLibrary(tester);
    final project = app.project;
    await tester.enterText(search, 'Svorka');
    await tester.pumpAndSettle();
    expect(find.text('Svorky'), findsWidgets);
    await tester.tap(find.byTooltip('Vložit: Svorka'));
    await tester.pumpAndSettle();
    expect(find.text('Vložit průchozí svorku'), findsOneWidget);
    expect(find.text('Svorkovnice'), findsOneWidget);
    await tester.tap(find.text('Zrušit'));
    await tester.pumpAndSettle();
    expect(app.placingKind, isNull);
    expect(app.project, same(project));
  });

  testWidgets('wire tool and selection address individual poles', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final breaker = _device('-Q1', DeviceKind.threePoleBreaker, 400, 300);
    final fuse = _device('-F1', DeviceKind.fuse, 420, 420);
    final sheet = Sheet(
      id: 'poles',
      name: 'Póly',
      number: '1',
      devices: [breaker, fuse],
    );
    final controller = SchematicViewportController();
    final pairs = <(WireEndpoint, WireEndpoint)>[];
    var selection = <String>{};
    Future<void> mount(CanvasMode mode) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SchematicCanvas(
            sheet: sheet,
            selectedIds: selection,
            mode: mode,
            showGrid: true,
            palette: _palette,
            controller: controller,
            onSelectionChanged: (ids) => selection = ids,
            onMoveDevices: (_) {},
            onPlaceDevice: (_, _) {},
            onConnect: (from, to, _) => pairs.add((from, to)),
            onDeleteWire: (_) {},
          ),
        ),
      );
      controller.reset();
      await tester.pump();
    }

    await mount(CanvasMode.wire);
    // Canvas and sheet coordinates coincide at zoom 1 on this viewport.
    final pole = worldPortPosition(breaker, '6');
    final input = worldPortPosition(fuse, 'in');
    expect(pole.x, input.x);
    await tester.tapAt(Offset(pole.x + 3, pole.y));
    await tester.tapAt(Offset(input.x, input.y - 2));
    expect(pairs, [
      (
        const TerminalRef(deviceId: 'q1', portId: '6'),
        const TerminalRef(deviceId: 'f1', portId: 'in'),
      ),
    ]);

    await mount(CanvasMode.select);
    await tester.tapAt(const Offset(431, 300));
    expect(selection, {'q1'}, reason: 'A click beside the third pole.');
    expect(tester.takeException(), isNull);
  });

  test('local assistant inserts the new kinds from Czech and English', () {
    final project = testDemoProject();
    final assistant = AssistantService();
    for (final (prompt, kind, designation) in [
      ('Přidej pojistku F3', DeviceKind.fuse, 'F3'),
      ('Přidej čtyřpólový jistič', DeviceKind.cb4, null),
      ('Vlož přepínací kontakt', DeviceKind.contactChangeover, null),
      ('Vlož proudový chránič', DeviceKind.rcd2, null),
      ('Vlož motorový spouštěč', DeviceKind.mps3, null),
      ('Přidej cívku relé', DeviceKind.coil, null),
      ('Přidej rozpínací tlačítko', DeviceKind.pushbuttonNc, null),
      ('Vlož RCBO 3P+N', DeviceKind.rcbo3n, null),
      ('Vlož rezistor R3', DeviceKind.res, 'R3'),
      ('Vlož rozpínací kontakt', DeviceKind.contactNc, null),
      ('Přidej spínací kontakt', DeviceKind.contactNo, null),
      ('Přidej tlačítko S5', DeviceKind.pushbuttonNo, 'S5'),
      ('Přidej třípólový jistič Q7', DeviceKind.threePoleBreaker, 'Q7'),
      ('Add a three-pole disconnector', DeviceKind.threePoleDisconnector, null),
      ('Přidej odpojovač', DeviceKind.disconnector, null),
      ('Přidej jistič B16', DeviceKind.breaker, null),
      ('Přidej transformátor proudu TA7', DeviceKind.currentTransformer, 'TA7'),
      ('Add current transformer', DeviceKind.currentTransformer, null),
      ('Přidej transformátor T2', DeviceKind.transformer, 'T2'),
      ('Přidej ampérmetr PA9', DeviceKind.ammeter, 'PA9'),
      ('Add voltmeter P4', DeviceKind.voltmeter, 'P4'),
    ]) {
      final proposal = assistant.propose(
        prompt,
        project: project,
        sheetId: 'sheet_power',
      );
      expect(
        proposal.supported,
        isTrue,
        reason: '$prompt: ${proposal.message}',
      );
      final device = proposal.preview(project).pages.first.devices.last;
      expect(device.kind, kind, reason: prompt);
      expect(
        proposal
            .preview(project)
            .componentById(device.componentId)!
            .designation,
        (designation == null ? null : '-$designation') ??
            matches(
              RegExp('^-${SymbolCatalog.definitionFor(kind).prefix}\\d+\$'),
            ),
        reason: prompt,
      );
    }
  });

  test(
    'a renamed PLC address stays inside the same symbol in both renderers',
    () {
      final seed = createBuiltinComponent(
        componentId: 'c',
        deviceId: 'd',
        kind: DeviceKind.plcIn,
        designation: '-A1',
        position: const Vec2(200, 200),
      );
      final electrical = seed.component.electrical!;
      final project = EcadProject(
        id: 'p',
        name: 'PLC',
        components: [
          seed.component.copyWith(
            electrical: electrical.copyWith(
              terminals: [
                electrical.terminals.single.copyWith(designation: 'I11.2'),
              ],
            ),
          ),
        ],
        pages: [
          Sheet(id: 's', name: 'PLC', number: '1', devices: [seed.device]),
        ],
      );
      final text =
          ProjectResolver(
            project,
          ).builtinGraphics(seed.device).whereType<SymbolText>().single;
      expect(text.text, 'I11.2');
      expect(
        text.size * text.text.length,
        lessThanOrEqualTo(geometryFor(seed.device).width),
      );
      final svg = ProjectExportService().svg(project);
      expect(svg, isNot(contains('>I0.0</text>')));
      expect(svg, contains('>I11.2</text></g>'));
    },
  );

  for (final (language, verb) in [('en', 'Insert'), ('cs', 'Vlož')]) {
    test('every $language name selects its physical or logical symbol', () {
      final original = Languages.current;
      Languages.current = language == 'en' ? 'cs' : 'en';
      addTearDown(() => Languages.current = original);
      final assistant = AssistantService();
      final project = EcadProject(
        id: 'p',
        name: 'IEC',
        pages: [Sheet(id: 's', name: 'IEC', number: '1')],
      );
      for (final d in SymbolCatalog.definitions) {
        final proposal = assistant.propose(
          '$verb ${d.labelFor(language)}',
          project: project,
          sheetId: 's',
          insertionPoint: const Vec2(213, 302),
        );
        expect(
          proposal.supported,
          isTrue,
          reason: '${d.kind.key} ${proposal.message}',
        );
        final preview = proposal.preview(project);
        if (d.isLogical) {
          expect(preview.components, isEmpty);
          final marker = preview.pages.single.continuations.single;
          expect(marker.glyph, d.glyph);
          expect(preview.continuationLinks.single.label, d.defaultLabel);
          expect(marker.position, const Vec2(210, 300));
        } else {
          final device = preview.pages.single.devices.single;
          expect(device.kind, d.kind, reason: d.kind.key);
          expect(device.position, const Vec2(210, 300), reason: d.kind.key);
          expect(preview.components.single.terminal != null, d.isTerminal);
        }
      }
    });
  }

  test('model proposals may use every kind from the request schema', () async {
    List<Object?>? offered;
    final client = MockClient((request) async {
      final dynamic body = jsonDecode(request.body);
      final dynamic context = jsonDecode(
        body['messages'][1]['content'] as String,
      );
      expect(context['symbols'], {
        for (final d in SymbolCatalog.definitions) d.kind.name: d.label,
      });
      offered =
          body['format']['properties']['actions']['items']['anyOf'][0]['properties']['kind']['enum']
              as List<Object?>;
      return http.Response(
        jsonEncode({
          'message': {
            'content': jsonEncode({
              'label': 'Měření proudu',
              'message': 'Transformátor proudu a ampérmetr.',
              'actions': [
                {'op': 'insert_device', 'kind': 'currentTransformer'},
                {'op': 'insert_device', 'kind': 'ammeter', 'designation': 'P7'},
              ],
            }),
          },
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    addTearDown(client.close);
    final project = testDemoProject();
    final proposal = await AssistantService(
      httpClient: client,
    ).proposeWithOllama(
      'Přidej měření proudu.',
      project: project,
      sheetId: 'sheet_power',
      settings: const AiProviderSettings(),
    );
    expect(offered, DeviceKind.values.map((kind) => kind.name).toList());
    expect(proposal.supported, isTrue, reason: proposal.message);
    final added = proposal.preview(project).pages.first.devices.reversed;
    expect(
      proposal
          .preview(project)
          .componentById(added.first.componentId)!
          .designation,
      '-P7',
    );
    expect(added.first.kind, DeviceKind.ammeter);
    expect(added.elementAt(1).kind, DeviceKind.currentTransformer);
  });

  test('SVG and PDF exports attach wires to the exact pole terminals', () async {
    final breaker = _device('-Q1', DeviceKind.threePoleBreaker, 200, 200);
    final fuses = [
      for (final (index, x) in [180.0, 200.0, 220.0].indexed)
        _device('-F${index + 1}', DeviceKind.fuse, x, 330),
    ];
    final currentTransformer = _device(
      '-T1',
      DeviceKind.currentTransformer,
      500,
      200,
    );
    final ammeter = _device('-P1', DeviceKind.ammeter, 420, 200);
    final others = [
      for (final (index, kind)
          in DeviceKind.values
              .where((k) => !definitionFor(k).isLogical)
              .indexed)
        _device(
          '-${SymbolCatalog.definitionFor(kind).prefix}${index + 10}',
          kind,
          100.0 + index % 3 * 350,
          90.0 + (index ~/ 3) % 4 * 180,
        ),
    ];
    final wires = [
      for (final (index, pole) in ['2', '4', '6'].indexed)
        _wire('pole_$index', breaker, pole, fuses[index], 'in'),
      _wire('secondary_out', currentTransformer, 's1', ammeter, 'in'),
      _wire('secondary_back', ammeter, 'out', currentTransformer, 's2'),
    ];
    final logical = SymbolCatalog.definitions.where((d) => d.isLogical);
    final project = testProject(
      id: 'export_project',
      name: 'Měření a jištění',
      pages: [
        Sheet(
          id: 'export_sheet',
          name: 'Silové obvody',
          number: '1',
          devices: [breaker, ...fuses, currentTransformer, ammeter],
          wires: wires,
          continuations: [
            for (final (i, d) in logical.indexed)
              ContinuationMarker(
                id: 'm_$i',
                linkId: 'l_$i',
                glyph: d.glyph,
                position: Vec2(100.0 + (i % 4) * 220, 450.0 + (i ~/ 4) * 90),
              ),
          ],
        ),
        for (var i = 0; i < others.length; i += 12)
          Sheet(
            id: 's_$i',
            name: 'IEC',
            number: 'IEC$i',
            devices: others.skip(i).take(12).toList(),
          ),
      ],
    ).copyWith(
      continuationLinks: [
        for (final (i, d) in logical.indexed)
          ContinuationLink(id: 'l_$i', label: d.label),
      ],
    );
    expect(
      ProjectExportService.symbolSvg(DeviceKind.ammeter),
      contains('>A</text>'),
    );
    expect(
      ProjectExportService.symbolSvg(DeviceKind.voltmeter),
      contains('>V</text>'),
    );
    final exporter = ProjectExportService();
    await ExportFonts.load();
    final svg = exporter.svg(project);
    for (final kind in DeviceKind.values) {
      expectPrintedSymbol(svg, kind);
    }
    for (final label in [
      'Třípólový jistič',
      'Třípólový odpojovač',
      'Pojistka',
      'Odpojovač',
      'Transformátor proudu',
      'Rozpínací kontakt',
      'Spínací tlačítko',
      'Ampérmetr',
      'Voltmetr',
    ]) {
      expect(svg, contains('>$label</text>'));
    }
    String n(double value) =>
        value.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '');
    final devices = {
      for (final device in project.pages.first.devices) device.id: device,
    };
    for (final wire in wires) {
      final from = worldPortPosition(
        devices[wire.from.ownerId]!,
        (wire.from as TerminalRef).portId,
      );
      final to = worldPortPosition(
        devices[wire.to.ownerId]!,
        (wire.to as TerminalRef).portId,
      );
      expect(
        svg,
        contains(
          RegExp(
            '<polyline points="${n(from.x)},${n(from.y)} [^"]*${n(to.x)},${n(to.y)}"',
          ),
        ),
        reason: wire.id,
      );
    }

    final pdf = await exporter.pdf(project);
    expect(utf8.decode(pdf.take(5).toList()), '%PDF-');
    expect(pdf.length, greaterThan(10000));
  });
}

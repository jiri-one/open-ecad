// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/dialogs.dart';
import 'package:open_ecad/app/theme.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/generated/app_localizations.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/assistant_service.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/interface_preferences.dart';
import 'package:open_ecad/services/pdf_conversion.dart';
import 'package:open_ecad/services/project_import.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/project_storage.dart'
    show projectStorageToken;
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/widgets/assistant_panel.dart';
import 'package:open_ecad/widgets/frame_settings.dart';
import 'package:open_ecad/widgets/project_panel.dart';
import 'package:open_ecad/widgets/properties_panel.dart';
import 'package:open_ecad/widgets/workspace_panels.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tooltip_finder.dart';

final _czech = RegExp('[áčďéěíňóřšťúůýž]', caseSensitive: false);

String _visibleText(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '')
    .join('\n');

Future<String> pdfText(Uint8List bytes, String python) async =>
    (await pdfPageTexts(bytes, python)).join('\n');

Future<List<String>> pdfPageTexts(Uint8List bytes, String python) async {
  final process = await Process.start(python, [
    '-I',
    '-c',
    '''
import json
import sys
import pymupdf
doc = pymupdf.open(stream=sys.stdin.buffer.read(), filetype="pdf")
print(json.dumps([page.get_text() for page in doc]))
''',
  ]);
  final text = process.stdout.transform(utf8.decoder).join();
  final error = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(bytes);
  await process.stdin.close();
  expect(await process.exitCode, 0, reason: await error);
  return (jsonDecode(await text) as List).cast<String>();
}

class _FailingPersistence extends ProjectPersistence {
  bool fail = true;
  @override
  Future<String> saveWorkingCopy(
    WorkingCopy copy, {
    EncodedProject? encoded,
  }) async {
    if (fail) projectStorageToken('{"storageToken":42}');
    return 'saved';
  }
}

Future<void> _changeInterfaceLanguage(WidgetTester tester, String other) async {
  await tester.tap(findTooltip(l10n.applicationSettings));
  await tester.pumpAndSettle();
  await tester.tap(find.text(l10n.interfacePreferencesMenu));
  await tester.pumpAndSettle();
  expect(find.text(l10n.language), findsOneWidget);
  if (Languages.current == 'en') {
    expect(_visibleText(tester), isNot(matches(_czech)));
  }
  await tester.tap(find.byKey(const ValueKey('interface-language')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(translations(other).languageName).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(l10n.save));
  await tester.pumpAndSettle();
  expect(Languages.current, other);
}

void main() {
  test(
    'only the header changes language in CSV, including for large quantities',
    () {
      final demo = DemoProject.create();
      final project = demo.copyWith(
        components: [
          for (final component in demo.components)
            if (component.id == 'material_run')
              component.copyWith(
                quantity: const Quantity.millimetres(12345678),
                description: 'A 2,75 / 12.5',
              )
            else
              component,
        ],
      );
      final export = ProjectExportService();
      for (final id in ['sheet_bom', 'sheet_components']) {
        List<String> rows(String language) => export
            .csv(project.copyWith(documentLanguage: language), sheetId: id)
            .split('\r\n');
        final en = rows('en'), cs = rows('cs');
        expect(cs.first, isNot(en.first));
        expect(cs.skip(1), en.skip(1));
        expect(cs.join(), contains('"12345.678"'));
        if (id == 'sheet_components') {
          expect(cs.join(), contains('A 2,75 / 12.5'));
        }
      }
    },
  );
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  tearDown(() => Languages.current = 'cs');
  test(
    'counts distinguish singular, small groups, fractions and other values',
    () {
      final cs = translations('cs'), en = translations('en');
      expect(cs.andMore(1), 'a 1 další…');
      expect(cs.andMore(3), 'a 3 další…');
      expect(cs.andMore(21), 'a 21 dalších…');
      expect(cs.articleContents(1, 0), '1 funkce · 0 součástí');
      expect(cs.articleContents(4, 2), '4 funkce · 2 součásti');
      expect(cs.articleContents(5, 1), '5 funkcí · 1 součást');
      expect(en.articleContents(1, 1), '1 function · 1 part');
      expect(en.articleContents(0, 3), '0 functions · 3 parts');
      expect(en.articleRoleEntry('A', 1), 'A · 1 pc');
      expect(en.articleRoleEntry('A', 2), 'A · 2 pcs');
      expect(cs.drawingUnitCount(1), '1 jednotka výkresu');
      expect(cs.drawingUnitCount(2), '2 jednotky výkresu');
      expect(cs.drawingUnitCount(5.5), '5,5 jednotky výkresu');
      expect(cs.drawingUnitCount(21), '21 jednotek výkresu');
      expect(en.drawingUnitCount(1), '1 drawing unit');
      expect(en.drawingUnitCount(2.5), '2.5 drawing units');
    },
  );
  test('system fallback, supported languages and saved preference', () async {
    expect(
      AppLocalizations.supportedLocales.map((l) => l.languageCode),
      unorderedEquals(Languages.supported),
    );
    expect(Languages.resolve('cs_CZ.UTF-8'), 'cs');
    expect(Languages.resolve('zz'), 'en');
    SharedPreferences.setMockInitialValues({
      InterfacePreferences.languageKey: 'cs',
    });
    await InterfacePreferences.initializeLanguage();
    expect(Languages.current, 'cs');
    final settings = InterfacePreferences();
    addTearDown(settings.dispose);
    await settings.save(1, language: 'en');
    Languages.current = 'cs';
    await InterfacePreferences.initializeLanguage();
    expect(Languages.current, 'en');
    final app = EditorController(startEmpty: true, autosaveEnabled: false);
    addTearDown(app.dispose);
    expect(app.project.documentLanguage, 'en');
    await settings.save(1, language: 'cs');
    expect(app.project.documentLanguage, 'en');
    expect(l10n.connectionPointCount(2), '2 připojovací body');
    expect(l10n.connectionPointCount(5), '5 připojovacích bodů');
  });

  test(
    'PDF import preserves bookmark titles even when they look generated',
    () async {
      Languages.current = 'cs';
      final input = EcadProject(
        id: 'pdf',
        name: 'PDF',
        pages: [
          for (final n in [1, 2])
            Sheet(id: 's$n', name: 'Page $n', number: '$n', sourcePage: n),
        ],
      );
      final converted = PdfConversion(
        jsonEncode(input.toJson()),
        generatedPageNames: {2},
        warningMessages: [pdfWarning('textSplit', 2)],
      );
      final result = await computeLocalized(decodeImportedPdf, converted);
      expect(converted.warnings, ['${l10n.pdfTextSplit} (2)']);
      expect(result.pages.map((s) => s.name), ['Page 1', 'Strana 2']);
      expect(result.description, contains('Grafika z PDF'));
      expect(
        EcadProject.fromJson(
          result.toJson(),
        ).copyWith(documentLanguage: 'en').pages.map((s) => s.name),
        ['Page 1', 'Page 2'],
      );
    },
  );

  testWidgets('suggested names follow the document language until edited', (
    tester,
  ) async {
    Languages.current = 'en';
    final app = EditorController(startEmpty: true, autosaveEnabled: false);
    addTearDown(app.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildEcadTheme(EcadAppearance.paper),
        home: const Scaffold(body: SizedBox()),
      ),
    );
    for (final custom in [false, true]) {
      final result = showNewSheetDialog(
        tester.element(find.byType(Scaffold)),
        documentLanguage: 'en',
        initialType: SheetType.billOfMaterials,
      );
      await tester.pumpAndSettle();
      if (custom) {
        await tester.enterText(find.byType(TextField), 'Example');
        await tester.enterText(find.byType(TextField), 'Bill of materials');
      }
      await tester.tap(find.text(l10n.createSheet));
      await tester.pumpAndSettle();
      final request = (await result)!;
      app.addSheet(type: request.type, name: request.name);
    }
    final engine = ProjectEngine(EcadProject.fromJson(app.project.toJson()));
    engine.execute([const SetDocumentLanguage('cs')]);
    expect(engine.project.name, 'Nový projekt');
    expect(engine.project.pages.map((p) => p.name), [
      'První vícepólové schéma',
      'Kusovník',
      'Bill of materials',
    ]);
    final svg = ProjectExportService().svg(
      engine.project,
      sheetId: engine.project.pages.first.id,
    );
    expect(svg, contains('První vícepólové schéma'));
    expect(svg, isNot(contains('First multi-line diagram')));
    engine.undo();
    expect(engine.project.pages.first.name, 'First multi-line diagram');
    engine.execute([
      const RenameProject('New project'),
      RenameSheet(engine.project.pages.first.id, 'First multi-line diagram'),
      const SetDocumentLanguage('cs'),
    ]);
    expect(engine.project.name, 'New project');
    expect(engine.project.pages.first.name, 'First multi-line diagram');
  });

  test(
    'Czech insertion and continuation labels use consistent terminology',
    () {
      final labels = translations('cs');
      expect(
        Msg.insertIntoWireAt('A', 'B', 'Pojistka', 1, 2).render('cs'),
        'Vložení do vodiče A – B: Pojistka, bod (x = 1, y = 2).',
      );
      for (final text in [
        labels.noMatchingContinuationAddAnotherMarkerTo,
        labels.noCounterpartAddAnotherMarkerToThis,
        labels.reconnectingChangesTheElectricalNetOfThis,
        labels.noCounterpartYetInsertAMarkerElsewhere,
        labels.sheetMarkers('A', '01', 2),
        labels.anotherMarkerOnThisNet,
        labels.removeMarker,
        Msg.continuationHasNoLocalWire.render('cs'),
      ]) {
        expect(text.toLowerCase(), contains('pokračovací'));
        expect(text.toLowerCase(), isNot(contains('marker')));
      }
      expect(
        Msg.continuationHasNoLocalWire.render('cs'),
        contains('není připojen vodičem'),
      );
    },
  );

  test('symbol captions follow the document until explicitly renamed', () {
    Languages.current = 'cs';
    final seed = createBuiltinComponent(
      componentId: 'c1',
      deviceId: 'd1',
      kind: DeviceKind.fuse,
      designation: '-F1',
      position: const Vec2(200, 200),
    );
    final project = EcadProject(
      id: 'example',
      name: 'A',
      documentLanguage: 'en',
      components: [seed.component],
      pages: [
        Sheet(id: 's1', name: 'Sheet A', number: '1', devices: [seed.device]),
      ],
    );
    final saved = project.toJson();
    final restored = EcadProject.fromJson(saved);
    final export = ProjectExportService();
    final name = definitionFor(DeviceKind.fuse);
    expect(export.svg(restored), contains(name.labelFor('en')));
    expect(export.svg(restored), isNot(contains(name.labelFor('cs'))));
    Languages.current = 'en';
    expect(restored.toJson(), saved);
    expect(
      export.svg(restored.copyWith(documentLanguage: 'cs')),
      contains(name.labelFor('cs')),
    );
    final electrical = restored.components.single.electrical!;
    final custom = electrical.functions.single.copyWith(
      name: name.labelFor('cs'),
    );
    final renamed = ComponentFunction.fromJson(custom.toJson());
    expect(renamed.nameFor('en'), name.labelFor('cs'));
    expect(renamed.symbolKind, DeviceKind.fuse);
    expect(
      () => ComponentFunction.fromJson({...custom.toJson(), 'name': false}),
      throwsA(isA<EcadException>()),
    );
  });

  testWidgets(
    'switching languages reformats untouched coordinates and keeps edits',
    (tester) async {
      Languages.current = 'cs';
      SharedPreferences.setMockInitialValues({
        InterfacePreferences.languageKey: 'cs',
      });
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final demo = DemoProject.create(language: 'en');
      final sheet = demo.pages.first, device = sheet.devices.first;
      final x = device.position.x + .5;
      final project = demo.copyWith(
        pages: [
          sheet.copyWith(
            devices: [
              device.copyWith(position: Vec2(x, device.position.y)),
              ...sheet.devices.skip(1),
            ],
          ),
          ...demo.pages.skip(1),
        ],
      );
      final app = EditorController(
        initialProject: project,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(OpenEcadApp(controller: app));
      await tester.pumpAndSettle();
      app.select({device.id});
      app.setPanel(SidePanel.properties);
      await tester.pumpAndSettle();
      final field = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == l10n.xPosition,
      );
      String value() => tester.widget<TextField>(field).controller!.text;
      Future<void> replace() async {
        final button = find.text(l10n.replaceSymbols);
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      expect(value(), contains(','));
      await _changeInterfaceLanguage(tester, 'en');
      expect(value(), x.toString());
      await replace();
      expect(find.text(l10n.applyBeforeReplacing), findsNothing);
      expect(find.text(l10n.chooseReplacement), findsOneWidget);
      await tester.tap(find.text(l10n.cancel).last);
      await tester.pumpAndSettle();
      await tester.enterText(field, '12.75');
      await _changeInterfaceLanguage(tester, 'cs');
      expect(value(), '12.75');
      await replace();
      expect(find.text(l10n.applyBeforeReplacing), findsOneWidget);
      await tester.enterText(field, '12,3,');
      await replace();
      expect(find.text(l10n.chooseReplacement), findsNothing);
      await tester.enterText(field, x.toStringAsFixed(2));
      await replace();
      expect(find.text(l10n.chooseReplacement), findsOneWidget);
      expect(app.project, same(project));
    },
  );

  testWidgets(
    'changing language keeps drafts, panels, tabs and the canvas view',
    (tester) async {
      Languages.current = 'cs';
      SharedPreferences.setMockInitialValues({
        InterfacePreferences.languageKey: 'cs',
      });
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final project = DemoProject.create(language: 'en');
      final app = EditorController(
        initialProject: project,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(OpenEcadApp(controller: app));
      await tester.pumpAndSettle();
      final workspace =
          tester
              .widget<EditorWorkspace>(find.byType(EditorWorkspace))
              .workspace!;
      workspace.openSheet(app, project.pages[1].id);
      workspace.openSheet(app, project.pages.first.id);
      final tabs = workspace.tabs;
      final active = workspace.activeTab;
      expect(tabs, hasLength(2));
      final selected = app.sheet.devices.first.id;
      app.select({selected});
      app.viewport.reset();
      app.viewport.zoomIn();
      await tester.pumpAndSettle();
      final before = app.viewport.worldViewport!;
      final drag = await tester.startGesture(
        tester.getCenter(find.byType(SchematicCanvas)),
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await drag.moveBy(const Offset(63, 45));
      await drag.up();
      await tester.pumpAndSettle();
      final viewport = app.viewport.worldViewport!;
      final zoom = app.viewport.zoom;
      expect(viewport.center, isNot(before.center));
      expect(zoom, closeTo(1.2, 1e-6));
      await tester.tap(find.text(l10n.symbols));
      await tester.pumpAndSettle();
      Finder fields(Type panel) => find.descendant(
        of: find.byType(panel),
        matching: find.byType(TextField),
      );
      String value(Finder field) =>
          tester.widget<TextField>(field).controller!.text;
      final search = fields(ProjectPanel);
      final prompt = fields(AssistantPanel);
      const draft = 'Přidej motorový vývod';
      await tester.enterText(search, 'fuse');
      await tester.pumpAndSettle();
      await tester.enterText(prompt, draft);
      await _changeInterfaceLanguage(tester, 'en');
      expect(value(prompt), draft);
      expect(value(search), 'fuse');
      expect(
        tester.widget<TextField>(search).decoration!.hintText,
        l10n.findSymbol,
      );
      expect(find.text(l10n.symbols), findsOneWidget);
      expect(app.sidePanel, SidePanel.assistant);
      expect(app.viewport.zoom, zoom);
      expect(app.viewport.worldViewport, viewport);
      expect(app.selectedIds, {selected});
      expect(workspace.tabs, tabs);
      expect(workspace.activeTab, active);
      await tester.tap(findTooltip(l10n.showProjectAndLibrary));
      await tester.tap(findTooltip(l10n.showProperties));
      await tester.pumpAndSettle();
      final description = fields(PropertiesPanel).at(1);
      await tester.enterText(description, 'New description');
      final coordinate = fields(PropertiesPanel).at(2);
      await tester.enterText(coordinate, '1,2,');
      await tester.tap(find.text(l10n.applyProperties));
      await tester.pumpAndSettle();
      expect(find.text(l10n.enterValidNumbers), findsOneWidget);
      final widerView = app.viewport.worldViewport;
      await _changeInterfaceLanguage(tester, 'cs');
      expect(value(description), 'New description');
      expect(value(coordinate), '1,2,');
      expect(find.text(l10n.enterValidNumbers), findsOneWidget);
      expect(find.text(translations('en').enterValidNumbers), findsNothing);
      expect(app.sidePanel, SidePanel.properties);
      expect(
        tester
            .widget<WorkspacePanels>(find.byType(WorkspacePanels))
            .showProject,
        isFalse,
      );
      expect(app.viewport.worldViewport, widerView);
      expect(app.selectedIds, {selected});
      expect(app.project, same(project));
      expect(app.conversation, isEmpty);
      app.setPanel(SidePanel.assistant);
      await tester.pumpAndSettle();
      expect(value(prompt), draft);
    },
  );

  test(
    'local feedback keeps the original validation and translates again after edits',
    () async {
      Languages.current = 'cs';
      final app = EditorController(
        initialProject: DemoProject.create(language: 'en'),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await app.sendPrompt('??');
      final help = app.conversation.last;
      expect(help.text, l10n.theLocalParserDoesNotRecogniseThis);
      await app.sendPrompt('Delete selection');
      final rejection = app.conversation.last;
      expect(rejection.text, Msg.selectADeviceInTheDrawingFirst.render());
      await app.sendPrompt('Zkontroluj projekt');
      final validation = app.conversation.last;
      final original = validation.text;
      final status = app.status;
      expect(original, contains('• '));
      expect(original, isNot(contains('Closure')));
      expect(app.diagnostics, isNotEmpty);
      Languages.current = 'en';
      expect(app.status, isNot(status));
      expect(app.status, isNot(l10n.ready));
      expect(app.status, isNot(matches(_czech)));
      expect(validation.detail, l10n.projectValidation);
      expect(validation.text, startsWith('Validation complete'));
      expect(validation.text, isNot(matches(_czech)));
      expect(help.text, l10n.theLocalParserDoesNotRecogniseThis);
      expect(rejection.text, Msg.selectADeviceInTheDrawingFirst.render());
      expect(app.conversation[4].text, 'Zkontroluj projekt');
      app.renameProject('Custom');
      expect(app.diagnostics, isEmpty);
      Languages.current = 'cs';
      expect(validation.text, original);
      expect(app.status, l10n.projectRenamed);
      expect(app.undoHistory.single.label, app.status);
      expect(app.project.name, 'Custom');
    },
  );

  for (final language in ['cs', 'en']) {
    final english = language == 'en';
    final other = english ? 'cs' : 'en';
    test('motor feeder, circuit and Czech equivalents agree in $language', () {
      Languages.current = language;
      final project = EcadProject(
        id: 'p',
        name: 'A',
        pages: [Sheet(id: 's', name: 'A', number: '1')],
      );
      for (final prompt in [
        'Add a motor feeder',
        'Add a motor circuit',
        'Please add a 5.5 kW motor feeder.',
        'Draw a motor circuit with a circuit breaker and a contactor',
        'Create motor branch',
        'Přidej motorový vývod',
        'Prosím vytvoř motorový vývod 2,75 kW',
        'Nakresli zapojení motoru s jističem a stykačem',
      ]) {
        final result = AssistantService().propose(
          prompt,
          project: project,
          sheetId: 's',
        );
        expect(result.canApply, isTrue, reason: result.message);
        final sheet = result.preview(project).pages.single;
        expect(sheet.devices.map((d) => d.kind), [
          DeviceKind.threePoleBreaker,
          DeviceKind.main3,
          DeviceKind.motor,
        ]);
        expect(sheet.wires, hasLength(10));
      }
    });
    test('motor drive for a breaker inserts only its symbol in $language', () {
      Languages.current = language;
      final project = EcadProject(
        id: 'p',
        name: 'A',
        pages: [Sheet(id: 's', name: 'A', number: '1')],
      );
      for (final prompt in [
        'Insert motor drive for circuit breaker',
        'Insert motor operator of a circuit breaker',
        'Please insert a motor drive for the circuit-breaker.',
        'Vlož motorový pohon jističe',
        'Vloz\u030C motorovy\u0301 pohon jistic\u030Ce',
      ]) {
        final result = AssistantService().propose(
          prompt,
          project: project,
          sheetId: 's',
        );
        expect(result.canApply, isTrue, reason: result.message);
        final sheet = result.preview(project).pages.single;
        expect(
          sheet.devices.single.kind,
          DeviceKind.coilMotorOperator,
          reason: prompt,
        );
        expect(sheet.wires, isEmpty, reason: prompt);
      }
    });
    test('local commands in both languages use $language replies', () {
      Languages.current = language;
      final project = DemoProject.create(language: other);
      final parser = AssistantService();
      for (final prompt in ['Insert fuse F7', 'Vlož pojistku F7']) {
        final result = parser.propose(
          prompt,
          project: project,
          sheetId: project.pages.first.id,
        );
        expect(result.canApply, isTrue, reason: result.message);
        expect(
          result.message,
          contains(english ? 'Changes ready' : 'Počet připravených změn'),
        );
        expect(
          result.preview(project).components.last.designation,
          contains('F7'),
        );
      }
      for (final prompt in ['Validate project', 'Zkontroluj projekt']) {
        final result = parser.propose(
          prompt,
          project: project,
          sheetId: project.pages.first.id,
        );
        expect(result.action, AssistantAction.validate);
        expect(
          result.message,
          contains(english ? 'Check designations' : 'kontrolu označení'),
        );
      }
    });
    testWidgets(
      'wire insertion from $language keeps labels live through undo and redo',
      (tester) async {
        Languages.current = language;
        SharedPreferences.setMockInitialValues({
          InterfacePreferences.languageKey: language,
        });
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final devices = [
          for (final (id, y) in [('1', 150.0), ('2', 500.0)])
            createBuiltinComponent(
              componentId: 'c$id',
              deviceId: 'q$id',
              kind: DeviceKind.breaker,
              designation: '-Q$id',
              position: Vec2(300, y),
            ),
        ];
        final project = EcadProject(
          id: 'p',
          name: 'Routing',
          components: [for (final item in devices) item.component],
          pages: [
            Sheet(
              id: 's',
              name: 'Sheet',
              number: '1',
              showFrame: false,
              devices: [for (final item in devices) item.device],
              wires: [
                Wire(
                  id: 'W1',
                  from: const TerminalRef(deviceId: 'q1', portId: 'out'),
                  to: const TerminalRef(deviceId: 'q2', portId: 'in'),
                ),
              ],
            ),
          ],
        );
        final app = EditorController(
          initialProject: project,
          autosaveEnabled: false,
        )..setTerminalTool({PortSide.top, PortSide.bottom}, strip: null);
        addTearDown(app.dispose);
        await tester.pumpWidget(OpenEcadApp(controller: app));
        await tester.pumpAndSettle();
        const point = Vec2(300, 300);
        expect(app.previewWireInsertion(DeviceKind.terminal, point)?.id, 'W1');
        await _changeInterfaceLanguage(tester, other);
        expect(
          app.status,
          l10n.clickInTheDrawing(definitionFor(DeviceKind.terminal).label),
        );
        app.placeTerminal(point);
        await tester.pumpAndSettle();
        expect(app.sheet.wires, hasLength(2));
        final inserted = app.project;
        const cs = 'Vložena svorka -X1:1 do vodiče';
        const en = 'Terminal -X1:1 inserted into wire';
        expect(app.status, english ? cs : en);
        expect(app.undoHistory.single.label, app.status);
        expect(app.undoLabel, app.status);
        await _changeInterfaceLanguage(tester, language);
        expect(app.project, same(inserted));
        expect(app.status, english ? en : cs);
        expect(app.undoHistory.single.label, app.status);
        app.undo();
        await tester.pumpAndSettle();
        expect(app.redoLabel, english ? en : cs);
        await _changeInterfaceLanguage(tester, other);
        expect(app.status, l10n.changeUndone);
        expect(app.redoHistory.single.label, english ? cs : en);
        expect(app.redoLabel, english ? cs : en);
        app.redo();
        expect(app.sheet.wires, hasLength(2));
        expect(app.undoLabel, english ? cs : en);
        expect(app.status, l10n.changeRedone);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
    testWidgets(
      'active proposal switches from $language without rebuilding commands',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          InterfacePreferences.languageKey: language,
        });
        Languages.current = language;
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final app = EditorController(
          initialProject: EcadProject(
            id: 'p',
            name: 'A',
            pages: [Sheet(id: 's', name: 'A', number: '1')],
          ),
          autosaveEnabled: false,
        );
        addTearDown(app.dispose);
        await tester.pumpWidget(OpenEcadApp(controller: app));
        await tester.pumpAndSettle();
        const prompt = 'Add a motor feeder';
        await app.sendPrompt(prompt);
        await tester.pumpAndSettle();
        final proposal = app.proposal!;
        final preview = app.proposalPreview!;
        final previous = proposal.label;
        final response = proposal.message;
        expect(previous, l10n.motorBranch);
        expect(find.text(previous), findsOneWidget);
        expect(proposal.commands, hasLength(24));
        await _changeInterfaceLanguage(tester, other);
        expect(app.proposal, same(proposal));
        expect(app.proposalPreview, same(preview));
        expect(app.proposalIsCurrent, isTrue);
        expect(app.conversation.first.text, prompt);
        expect(
          app.conversation.last.text,
          l10n.changesReadyReviewThePreviewAndConfirm(24),
        );
        expect(app.conversation.last.detail, l10n.localCommands);
        expect(proposal.message, app.conversation.last.text);
        expect(proposal.message, isNot(response));
        expect(app.status, l10n.proposalReadyForReview);
        expect(find.text(previous), findsNothing);
        expect(find.text(l10n.motorBranch), findsOneWidget);
        expect(find.text(l10n.applyChanges), findsOneWidget);
        expect(
          tester
              .widgetList<SelectableText>(find.byType(SelectableText))
              .map((w) => w.data),
          contains(proposal.message),
        );
        app.applyProposal();
        expect(app.project.toJson(), preview.toJson());
        expect(app.undoHistory.single.label, l10n.motorBranch);
        await tester.pumpAndSettle();
        await _changeInterfaceLanguage(tester, language);
        expect(app.status, previous);
        expect(app.undoHistory.single.label, previous);
        expect(app.conversation.last.text, l10n.assistantApplied(previous));
        expect(app.conversation.last.detail, l10n.projectUpdated);
        expect(app.conversation.first.text, prompt);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
    testWidgets('workspace, settings and live language switch in $language', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        InterfacePreferences.languageKey: language,
      });
      Languages.current = language;
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = _FailingPersistence();
      final app = EditorController(autosaveEnabled: false, persistence: store);
      addTearDown(app.dispose);
      await tester.pumpWidget(OpenEcadApp(controller: app));
      await tester.pumpAndSettle();
      final text = _visibleText(tester);
      expect(text, contains(english ? 'Sheets' : 'Listy'));
      expect(
        text,
        isNot(contains(english ? 'Zkontroluj projekt' : 'Validate project')),
      );
      if (english) expect(text, isNot(matches(_czech)));
      final workspace = tester.element(find.byType(EditorWorkspace));
      final newSheet = showNewSheetDialog(workspace, documentLanguage: other);
      await tester.pumpAndSettle();
      expect(
        find.text(english ? 'Create sheet' : 'Vytvořit list'),
        findsOneWidget,
      );
      expect(find.text(Msg.newSchematic.render(other)), findsOneWidget);
      expect(find.text(english ? 'Nový list' : 'New sheet'), findsNothing);
      await tester.tap(find.text(l10n.cancel));
      await tester.pumpAndSettle();
      expect(await newSheet, isNull);
      final help = showHelpDialog(workspace);
      await tester.pumpAndSettle();
      expect(
        find.text(english ? 'Open ECAD controls' : 'Ovládání Open ECAD'),
        findsOneWidget,
      );
      expect(
        find.text(translations(other).currentKeyboardShortcuts),
        findsNothing,
      );
      if (english) expect(_visibleText(tester), isNot(matches(_czech)));
      await tester.tap(find.text(l10n.gotIt));
      await tester.pumpAndSettle();
      await help;
      await tester.runAsync(() async {
        expect(await app.retryAutosave(), isFalse);
      });
      await tester.pumpAndSettle();
      final previousError = l10n.autosaveFailed(
        l10n.invalidLocalProjectVersion,
      );
      expect(findTooltip(previousError), findsWidgets);
      await _changeInterfaceLanguage(tester, other);
      expect(findTooltip(previousError), findsNothing);
      expect(
        findTooltip(l10n.autosaveFailed(l10n.invalidLocalProjectVersion)),
        findsWidgets,
      );
      expect(app.status, app.autosaveError);
      store.fail = false;
      await tester.runAsync(() async {
        expect(await app.retryAutosave(), isTrue);
      });
      await tester.pumpAndSettle();
      expect(app.status, l10n.autosaved);
      expect(
        findTooltip(english ? 'Nastavení programu' : 'Application settings'),
        findsOneWidget,
      );
      expect(app.project.documentLanguage, language);
      final context = tester.element(find.byType(EditorWorkspace));
      final dialog = editFrameSettings(context, app);
      await tester.pumpAndSettle();
      expect(find.text(l10n.documentLanguage), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('document-language')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(translations(other).languageName).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('frame-save')));
      await tester.pumpAndSettle();
      expect((await dialog)?.documentLanguage, other);
      expect(app.project.documentLanguage, other);
      expect(tester.takeException(), isNull);
    });
    test('SVG, PDF and CSV use $language when UI is $other', () async {
      Languages.current = other;
      final project = DemoProject.create(
        language: language,
      ).copyWith(documentFields: {'issueDate': '2026-03-17'});
      final export = ProjectExportService();
      final svg = export.svg(project);
      final csv = export.csv(project, sheetId: 'sheet_bom');
      expect(csv, contains(english ? 'Manufacturer' : 'Výrobce'));
      for (final id in ['sheet_bom', 'sheet_components']) {
        final data = export.csv(project, sheetId: id);
        expect(data, contains('"2.75"'));
        expect(data, isNot(contains('"2,75"')));
        final report = buildReport(project, project.sheetById(id)!);
        expect(
          report.rows.expand((row) => row.cells),
          contains(english ? '2.75' : '2,75'),
        );
      }
      final pdf = await export.pdf(project);
      expect(pdf, isNotEmpty);
      final python = Platform.environment['ECAD_PDF_PYTHON'];
      for (final text in [
        RegExp(
          r'<text\b[^>]*>([^<]*)</text>',
        ).allMatches(svg).map((m) => m[1]).join('\n'),
        if (python != null) await pdfText(pdf, python),
      ]) {
        expect(text, contains(english ? 'Project:' : 'Projekt:'));
        expect(text, contains(english ? '17/3/2026' : '17. 3. 2026'));
        expect(text, contains(english ? 'see ' : 'viz '));
        expect(text, contains(english ? 'Bill of materials' : 'Kusovník'));
        expect(
          text,
          isNot(contains(english ? 'Kusovník' : 'Bill of materials')),
        );
        if (english) expect(text, isNot(matches(_czech)));
      }
    });
  }
}

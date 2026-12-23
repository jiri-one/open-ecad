// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/assistant_service.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/cabinet_fixture.dart';
import '../packages/ecad_core/test/mechanics_fixture.dart';
import '../packages/ecad_core/test/junction_scene.dart' as junction;
import '../packages/ecad_core/test/support.dart' show block, syntheticProject;
import 'clipboard_workspace_test.dart' show shortcut;
import 'continuation_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var text = '';
  Completer<void>? write;
  setUp(() {
    text = '';
    write = null;
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          switch (call.method) {
            case 'Clipboard.setData':
              if (write != null) await write!.future;
              text = (call.arguments as Map)['text'] as String;
            case 'Clipboard.getData':
              return {'text': text};
          }
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  EditorController open([EcadProject? project]) {
    final app = EditorController(
      initialProject: project ?? DemoProject.create(),
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    return app;
  }

  test(
    'pasting supplied parts reuses the destination assembly or fails before editing',
    () {
      final random = Random(620);
      final sample = mechanicsProject();
      for (var trial = 0; trial < 40; trial++) {
        final different = trial.isOdd;
        final allowed = trial % 4 < 2;
        final owner = different ? 'other' : 'box';
        final first = sample.mountingLayouts.single.copyWith(
          rails: [],
          busbars: [],
          measures: [],
          openings: [sample.mountingLayouts.single.openings.first],
          placements: [
            benchItem.copyWith(
              railId: null,
              centerMm: Vec2(
                40 + random.nextInt(170).toDouble(),
                55 + random.nextInt(135).toDouble(),
              ),
            ),
          ],
        );
        final second = first.copyWith(
          id: 'side',
          name: 'Side',
          enclosureComponentId: owner,
          surfaceComponentId: null,
          placements: [],
          openings: [],
        );
        final p = sample.copyWith(
          components: [
            for (final c in sample.components)
              if (c.id == 'one')
                c.copyWith(
                  procurement: const Procurement(
                    source: ProcurementSource.included,
                    includedInComponentId: 'box',
                  ),
                )
              else
                c,
            if (different)
              const Component(
                id: 'other',
                designation: '-E2',
                articleId: 'alt',
              ),
          ],
          articles: [
            for (final a in sample.articles)
              if (a.id == 'part_box')
                a.copyWith(
                  composition: ArticleComposition(
                    parts: [
                      ArticlePart(
                        articleId: 'part_one',
                        role: ArticlePartRole.assemblyMember,
                        count: allowed ? 2 : 1,
                      ),
                    ],
                  ),
                )
              else
                a,
            if (different)
              Article(
                id: 'alt',
                name: 'Second box',
                massKg: 9,
                unit: QuantityUnit.piece,
                composition: ArticleComposition(
                  parts: [
                    if (allowed)
                      const ArticlePart(
                        articleId: 'part_one',
                        role: ArticlePartRole.assemblyMember,
                      ),
                  ],
                ),
              ),
          ],
          mountingLayouts: [first, second],
          pages: [
            sample.pages.first,
            sample.pages.last.copyWith(
              mountingView: sample.pages.last.mountingView!.copyWith(
                layoutId: second.id,
              ),
            ),
          ],
        );
        requireValidProject(p);
        final engine = ProjectEngine(p);
        final fragment = SchematicFragment.capture(
          project: p,
          sheet: p.pages.first,
          selectedIds: {'first'},
          sessionId: 's',
          instanceId: 'i',
          generation: 0,
        );
        ClipboardPlacement prepare() => fragment.prepare(
          project: p,
          target: p.pages.last,
          sessionId: 's',
          instanceId: 'i',
          generation: 0,
        );
        if (!allowed) {
          expect(
            prepare,
            throwsA(
              isA<EcadException>().having(
                (e) => e.code,
                'code',
                'mounting_supply_conflict',
              ),
            ),
          );
          expect(engine.project, same(p));
          continue;
        }
        Map<String, int> boxes(EcadProject project) => {
          for (final row in buildBom(project).articles)
            if ({'part_box', 'alt'}.contains(row.articleId))
              row.articleId!: row.toPurchase.knownBaseUnits,
        };
        double mass(EcadProject project) =>
            ProjectQueries(project).cabinetTotals(first.id).massKg! +
            (different
                ? ProjectQueries(project).cabinetTotals(second.id).massKg!
                : 0);
        engine.execute(prepare().commandsAt(Vec2.zero));
        final after = engine.project;
        final dest = after.mountingLayouts.last;
        final item = dest.placements.single;
        expect(
          after
              .componentById(item.componentId)!
              .procurement
              .includedInComponentId,
          owner,
        );
        expect(dest.openings.single.ownerId, item.id);
        expect(after.components.length, p.components.length + 1);
        expect(boxes(after), boxes(p));
        expect(mass(after), mass(p));
        expect(mass(after), different ? 19 : 10);
        engine.undo();
        expect(engine.project.sameContent(p), isTrue);
        engine.redo();
        expect(engine.project.sameContent(after), isTrue);
      }
    },
  );

  test(
    'mounting clipboard remaps owners and stock on the chosen surface',
    () async {
      final sample = mechanicsProject();
      final source = open(
        sample.copyWith(
          articles: [
            for (final a in sample.articles) a.copyWith(note: 'Omit this note'),
          ],
        ),
      );
      source.selectAll();
      await source.copySelectionToClipboard();
      expect(text, isNotEmpty, reason: source.status);
      expect(text, isNot(contains('Omit this note')));
      final original = cabinetProject(rails: [], placements: []);
      final target = open(original);
      await target.beginClipboardPaste();
      expect(target.pastePreview, isNull);
      final copied = target.project.mountingLayouts.single;
      expect(copied.id, 'panel');
      expect(copied.surfaceComponentId, 'plate');
      expect(copied.openings, hasLength(3), reason: target.status);
      final placement = copied.placements.single;
      expect(placement.id, isNot('first'));
      expect(placement.railId, copied.rails.first.id);
      expect(copied.openings.first.ownerId, placement.id);
      expect(copied.openings[1].ownerId, isNull);
      expect(copied.openings.last.ownerId, copied.busbars.single.id);
      expect(copied.measures.single.fromMm, testMeasure.fromMm);
      expect(copied.busbars.single.id, isNot('bar'));
      expect(copied.measures.single.id, isNot('span'));
      final stock =
          target.project.componentById(
            copied.busbars.single.materialComponentId!,
          )!;
      expect(target.project.articleById(stock.articleId!)!.name, 'Test bar');
      target.undo();
      expect(target.project.sameContent(original), isTrue);
    },
  );

  Sheet page(String id, String number) =>
      Sheet(id: id, name: id, number: number, showFrame: false);

  EcadProject issued() {
    final p = junction.scene(crossing: false);
    final engine = ProjectEngine(p)..execute([
      WireNumbering(
        p,
      ).preview(fixed: [(wireId: 'rail', number: 'TW09')]).command,
    ]);
    return engine.project;
  }

  const rail = {'west', 'east', 'rail'};

  test(
    'two cuts survive reopening and consume their own fragment in either order',
    () async {
      for (final first in [0, 1]) {
        final original = junction.scene();
        final e =
            ProjectEngine(original)
              ..execute([
                WireNumbering(original)
                    .preview(
                      fixed: [
                        (wireId: 'rail', number: 'TW09'),
                        (wireId: 'drop', number: 'NEXT26'),
                      ],
                    )
                    .command,
              ])
              ..execute([const MoveWireNumber('rail', Vec2(12, -4))]);
        final app = open(e.project);
        final fragments = <String>[];
        for (final ids in [
          rail,
          {'north', 'south', 'drop'},
        ]) {
          app.select(ids);
          await app.copySelectionToClipboard(cut: true);
          fragments.add(text);
        }
        final saved = EcadProject.fromJson(jsonDecode(jsonEncode(app.project)));
        requireValidProject(saved);
        expect(saved.sameContent(app.project), isTrue);
        final moves = saved.wireNumbers!.pendingMoves;
        expect(moves.map((m) => m.bindings.single.number), ['TW09', 'NEXT26']);
        final reopened = open(saved);
        for (final i in [first, 1 - first]) {
          final before = reopened.project;
          text = fragments[i];
          await reopened.beginClipboardPaste(inPlace: true);
          final move = moves[i];
          final b = move.bindings.single;
          expect(
            WireNumbering(reopened.project).bindingFor(b.wireId)?.toJson(),
            b.toJson(),
            reason: reopened.status,
          );
          expect(
            WireNumberTransfer.resume(reopened.project, move.fragmentId),
            isNull,
          );
          reopened.undo();
          expect(reopened.project.sameContent(before), isTrue);
          reopened.redo();
          requireValidProject(reopened.project);
        }
        expect(reopened.project.wireNumbers!.pendingMoves, isEmpty);
        expect(
          reopened.project.wireNumbers!.bindings.map((b) => b.toJson()),
          unorderedEquals(
            e.project.wireNumbers!.bindings.map((b) => b.toJson()),
          ),
        );
        final released = open(saved);
        released.executeEdit([const EndWireMove()], () => l10n.wireEndMove);
        expect(released.project.wireNumbers!.pendingMoves, isEmpty);
        released.undo();
        expect(released.project.sameContent(saved), isTrue);
        final json = jsonDecode(jsonEncode(saved));
        final items = json['wireNumbers']['pendingMoves'];
        items[0]['fragmentId'] = items[1]['fragmentId'];
        expect(
          () => requireValidProject(EcadProject.fromJson(json)),
          throwsA(isA<EcadException>()),
        );
      }
    },
  );

  test(
    'a cut keeps its binding across reopening and consumes the move once',
    () async {
      final original = issued();
      final app = open(original)..select(rail);
      await app.copySelectionToClipboard(cut: true);
      expect(text, isNot(contains('TW09')));
      final saved = EcadProject.fromJson(jsonDecode(jsonEncode(app.project)));
      expect(saved.sameContent(app.project), isTrue);
      final reopened = open(saved);
      final move = saved.wireNumbers!.pendingMoves.single;
      expect(move.bindings.single.number, 'TW09');
      await reopened.beginClipboardPaste(inPlace: true);
      final book = reopened.project.wireNumbers!;
      expect(
        book.bindings.single.toJson(),
        original.wireNumbers!.bindings.single.toJson(),
        reason: reopened.status,
      );
      expect(book.pendingMoves, isEmpty);
      expect(
        WireNumberTransfer.resume(reopened.project, move.fragmentId),
        isNull,
      );
      reopened.undo();
      expect(reopened.project.sameContent(saved), isTrue);
      reopened.redo();
      expect(reopened.project.wireNumbers!.bindings.single.fixed, isTrue);
      expect(reopened.project.wireNumbers!.pendingMoves, isEmpty);
    },
  );

  test(
    'replacing clipboard data permits an explicit release without a permanent reservation',
    () async {
      final app = open(issued())..select(rail);
      await app.copySelectionToClipboard(cut: true);
      app.select({'north'});
      await app.copySelectionToClipboard();
      expect(text, isNot(contains('"cut":true')));
      final pending = app.project;
      expect(
        pending.wireNumbers!.pendingMoves.single.bindings.single.number,
        'TW09',
      );
      app.executeEdit([const EndWireMove()], () => l10n.wireEndMove);
      expect(app.project.wireNumbers!.pendingMoves, isEmpty);
      expect(app.project.wireNumbers!.series.reserved, isEmpty);
      app.undo();
      expect(app.project.sameContent(pending), isTrue);
    },
  );

  test(
    'moving a numbered path through the clipboard keeps its identity only once',
    () async {
      final original = issued();
      final app = open(original)..select(rail);
      final issuedNumber = original.wireNumbers!.bindings.single;
      await app.copySelectionToClipboard(cut: true);
      expect(app.project.wireNumbers!.bindings, isEmpty, reason: app.status);
      expect(app.project.wireNumbers!.series.reserved, isEmpty);
      expect(
        app.project.wireNumbers!.pendingMoves.single.bindings.single.number,
        'TW09',
      );
      expect(text, isNot(contains('TW09')));
      await app.beginClipboardPaste(inPlace: true);
      expect(
        app.project.wireNumbers!.bindings,
        hasLength(1),
        reason: app.status,
      );
      final pasted = app.project.wireNumbers!.bindings.single;
      expect(
        (pasted.id, pasted.number, pasted.fixed),
        (issuedNumber.id, 'TW09', true),
      );
      expect(app.project.wireNumbers!.series.reserved, isEmpty);
      app.select(rail);
      app.duplicateSelection(multiple: (count: 2, step: const Vec2(0, 120)));
      final copied = app.project.wireNumbers!.bindings;
      expect(copied.map((b) => b.id).toSet(), hasLength(3), reason: app.status);
      expect(copied.map((b) => b.number), unorderedEquals(['TW09', '1', '2']));
      expect(copied.where((b) => b.fixed).single.id, pasted.id);
      app.undo();
      expect(app.project.wireNumbers!.bindings.single.id, pasted.id);
      app.undo();
      expect(app.project.wireNumbers!.bindings, isEmpty);
      app.undo();
      expect(app.project.sameContent(original), isTrue);
    },
  );

  test(
    'a sheet copy, duplicate or saved template only carries the numbering flag',
    () {
      final source = issued();
      final app = open(source);
      expect(app.duplicateSheet(), isTrue, reason: app.status);
      expect(app.project.wireNumbers!.bindings.map((v) => v.number), [
        'TW09',
        '1',
      ]);
      final template = SheetTemplates.capture(
        source,
        source.pages.single,
        'Rail',
      );
      expect(jsonEncode(template), isNot(contains('TW09')));
      final original = syntheticProject(
        id: 'other',
        name: 'Other',
        pages: [page('new', '1')],
      );
      final target = open(original);
      expect(
        target.copySheetFrom(source, source.pages.single.id),
        isTrue,
        reason: target.status,
      );
      expect(target.project.wireNumbers!.bindings.single.number, '1');
      expect(
        target.insertSheetTemplate(
          SheetTemplate.fromJson(jsonDecode(jsonEncode(template))),
        ),
        isTrue,
        reason: target.status,
      );
      expect(target.project.wireNumbers!.bindings.map((b) => b.number), [
        '1',
        '2',
      ]);
      target.undo();
      target.undo();
      expect(target.project.sameContent(original), isTrue);
    },
  );

  for (final block in [true, false]) {
    test(
      'a numbered selection pasted in an unnumbered project uses a fresh series, block=$block',
      () async {
        final source = open(issued())..select(rail);
        await source.copySelectionToClipboard();
        final p = syntheticProject(
          id: 'other',
          name: 'Other',
          pages: [page('new', '1')],
        );
        final target = open(p);
        await target.beginClipboardPaste(asBlock: block, inPlace: !block);
        if (block) {
          expect(target.pastePreview, isNotNull, reason: target.status);
          expect(
            target.placeClipboard(const Vec2(500, 400)),
            isTrue,
            reason: target.status,
          );
        }
        expect(target.project.wireNumbers, isNotNull, reason: target.status);
        final issuedNumber = target.project.wireNumbers!.bindings.single;
        expect((issuedNumber.number, issuedNumber.fixed), ('1', false));
        target.undo();
        expect(target.project.sameContent(p), isTrue);
      },
    );
  }

  test('all copy paths reject a new wire to an unrelated free port', () async {
    const bad = Vec2(200, 400);
    const good = Vec2(200, 550);
    final moving = block('moving', const Vec2(200, 300), PortSide.right);
    final foreign = block('foreign', const Vec2(800, 400), PortSide.left);
    final sheet = page('diagram', '1').copyWith(
      devices: [
        moving,
        foreign,
        block(
          'stop',
          const Vec2(300, 300),
          PortSide.right,
        ).copyWith(manualPorts: ManualPorts(['port'])),
        block('free', const Vec2(700, 300), PortSide.left),
      ],
    );
    final original = syntheticProject(id: 'p', name: 'Circuit', pages: [sheet]);
    final source = syntheticProject(
      id: 's',
      name: 'Source',
      pages: [
        page('source', '2').copyWith(devices: [moving.copyWith(position: bad)]),
      ],
    );
    expect(AutoConnect.wires(sheet), isEmpty);
    const selected = {'moving'};
    final origin = open(source)..select(selected);
    await origin.copySelectionToClipboard();
    final app = open(original);
    await app.beginClipboardPaste(inPlace: true);
    expect(app.project, same(original));
    expect(app.status, contains(Msg.pasteWiringConflict.render()));
    expect(app.pastePreview, isNull);
    await app.beginClipboardPaste();
    expect(app.pastePreview, isNotNull);
    expect(
      app.pastePreview!
          .commandsAt(good)
          .whereType<AddDevice>()
          .single
          .copyGroup,
      isNotEmpty,
    );
    expect(app.placeClipboard(bad), isFalse);
    expect(app.canUndo, isFalse);
    expect(app.placeClipboard(good), isTrue, reason: app.status);
    expect(AutoConnect.wires(app.sheet), isEmpty);

    final safeSource = open(
      source.copyWith(
        pages: [
          source.pages.single.copyWith(
            devices: [moving.copyWith(position: good)],
          ),
        ],
      ),
    )..select(selected);
    await safeSource.copySelectionToClipboard();
    final inPlace = open(original);
    await inPlace.beginClipboardPaste(inPlace: true);
    expect(inPlace.sheet.devices.last.position, good, reason: inPlace.status);
    expect(AutoConnect.wires(inPlace.sheet), isEmpty);
    expect(inPlace.canUndo, isTrue);

    final batch = open(original)..select(selected);
    batch.duplicateSelection(multiple: (count: 2, step: const Vec2(0, 100)));
    expect(batch.status, contains(Msg.pasteWiringConflict.render()));
    expect(batch.project, same(original));
    expect(batch.canUndo, isFalse);
    batch.duplicateSelection(multiple: (count: 2, step: const Vec2(0, 150)));
    expect(
      batch.sheet.devices,
      hasLength(sheet.devices.length + 2),
      reason: batch.status,
    );
    expect(AutoConnect.wires(batch.sheet), isEmpty);
    batch.undo();
    expect(batch.project.sameContent(original), isTrue);

    const actions = [
      {'op': 'duplicate_selected'},
    ];
    final assistant = AssistantService().fromActions(
      actions,
      project: original,
      sheetId: sheet.id,
      selectedDeviceIds: selected,
    );
    final preview = ActionPlan.build(
      AssistantActions.decodeBatch(actions),
      project: original,
      sheetId: sheet.id,
      selectedDeviceIds: selected,
    );
    final conflict = throwsA(
      isA<EcadException>().having(
        (e) => e.code,
        'code',
        'paste_wiring_conflict',
      ),
    );
    for (final commands in [
      duplicateSchematicSelection(original, sheet, selected),
      assistant.commands,
      preview.commands,
    ]) {
      final inserted = commands.whereType<AddDevice>().single;
      expect(inserted.copyGroup, isNotEmpty);
      expect(inserted.device.position, isNot(const Vec2(360, 300)));
      final engine = ProjectEngine(original);
      final forced = [
        for (final c in commands)
          EcadCommand.fromJson({
            ...c.toJson(),
            if (c is AddDevice)
              'device': c.device.copyWith(position: bad).toJson(),
          }),
      ];
      expect(() => engine.execute(forced), conflict);
      expect(engine.project, same(original));
      expect(engine.canUndo, isFalse);
      final ordinary = ProjectEngine(original)..execute([
        for (final c in forced)
          EcadCommand.fromJson(c.toJson()..remove('copyGroup')),
      ]);
      expect(
        AutoConnect.automaticWires(ordinary.project.pages.single),
        hasLength(1),
      );
      engine.execute(commands);
      expect(AutoConnect.wires(engine.project.pages.single), isEmpty);
    }

    final copied = open(original);
    expect(
      copied.copySheetFrom(source, 'source'),
      isTrue,
      reason: copied.status,
    );
    expect(AutoConnect.wires(copied.sheet), isEmpty);
    expect(copied.project.pages.first, same(sheet));
    final edits = SheetTemplates.copyContents(
      original,
      source.pages.single,
      page('copy', '2'),
      origin: source,
      sameDocument: false,
    );
    final engine = ProjectEngine(original);
    expect(edits.whereType<AddSheet>().single.copied, isTrue);
    expect(
      () => engine.execute([
        ...edits.map((c) => EcadCommand.fromJson(c.toJson())),
        AddDevice('copy', foreign.copyWith(id: 'intruder')),
      ]),
      conflict,
    );
    expect(engine.project, same(original));
    engine.execute(edits);
    expect(AutoConnect.wires(engine.project.pages.last), isEmpty);
  });

  test(
    'multiple copies have independent numbered continuation networks',
    () async {
      final sheet = page('s', '1').copyWith(
        devices: [block('source', const Vec2(200, 300), PortSide.right)],
        continuations: const [
          ContinuationMarker(
            id: 'm',
            linkId: 'link',
            position: Vec2(500, 300),
            direction: PortSide.left,
          ),
        ],
      );
      final original = syntheticProject(
        id: 'p',
        name: 'Circuit',
        pages: [sheet],
      ).copyWith(
        continuationLinks: const [
          ContinuationLink(id: 'link', label: 'SIGNAL'),
        ],
      );
      const ids = {'source', 'm'};
      const step = Vec2(0, 160);
      final copies =
          multipleSchematicCopies(original, sheet, ids, 2, step).commands;
      final groups =
          copies.whereType<AddDevice>().map((c) => c.copyGroup).toSet();
      expect(groups, hasLength(2));
      expect(groups, isNot(contains(null)));
      expect(
        copies
            .whereType<AddContinuationMarker>()
            .map((c) => c.copyGroup)
            .toSet(),
        groups,
      );
      final app = open(original)..select(ids);
      app.duplicateSelection(multiple: (count: 2, step: step));
      expect(app.sheet.devices, hasLength(3), reason: app.status);
      expect(
        app.sheet.continuations.map((m) => m.linkId).toSet(),
        hasLength(3),
      );
      expect(app.project.continuationLinks.map((l) => l.label), [
        'SIGNAL',
        'SIGNAL (2)',
        'SIGNAL (3)',
      ]);
      expect(AutoConnect.automaticWires(app.sheet), hasLength(3));
      final graph = ConnectivityIndex.forEditing(app.project);
      final nodes = [
        for (final d in app.sheet.devices)
          graph.portNodes[TerminalRef(deviceId: d.id, portId: 'port')]!,
      ];
      for (var i = 0; i < nodes.length; i++) {
        for (var j = 0; j < i; j++) {
          expect(graph.connected(nodes[i], nodes[j]), isFalse);
        }
      }
      final duplicated = app.project;
      app.undo();
      expect(app.project.sameContent(original), isTrue);
      app.redo();
      expect(app.project.sameContent(duplicated), isTrue);
      app.undo();
      app.select(ids);
      await app.copySelectionToClipboard();
      await app.beginClipboardPaste();
      expect(
        app.placeClipboard(const Vec2(200, 460)),
        isTrue,
        reason: app.status,
      );
      expect(app.sheet.continuations.last.linkId, 'link');
      expect(app.project.continuationLinks, hasLength(1));
    },
  );

  test(
    'a later command cannot silently break a copied automatic connection',
    () {
      final sheet = page('s', '1').copyWith(
        devices: [
          block('a', const Vec2(200, 300), PortSide.right),
          block('b', const Vec2(800, 300), PortSide.left),
        ],
      );
      final project = syntheticProject(
        id: 'p',
        name: 'Circuit',
        pages: [sheet],
      );
      final copy =
          multipleSchematicCopies(
            project,
            sheet,
            {'a', 'b'},
            1,
            const Vec2(0, 100),
          ).commands;
      final added = copy.whereType<AddDevice>().toList();
      final engine = ProjectEngine(project);
      final move = MoveDevices('s', {
        added.last.device.id: const Vec2(800, 500),
      });
      expect(
        () => engine.execute([
          for (final c in [...copy, move]) EcadCommand.fromJson(c.toJson()),
        ]),
        throwsA(
          isA<EcadException>().having(
            (e) => e.code,
            'code',
            'paste_wiring_conflict',
          ),
        ),
      );
      expect(engine.project, same(project));
      expect(engine.canUndo, isFalse);
      engine.execute([
        ...copy,
        MoveDevices('s', {
          for (final c in added)
            c.device.id: c.device.position + const Vec2(0, 100),
        }),
      ]);
      expect(
        AutoConnect.automaticWires(engine.project.pages.single),
        hasLength(2),
      );
    },
  );

  test(
    'an explicit wire can connect a new copy within the same transaction',
    () {
      final sheet = page('s', '1').copyWith(
        devices: [
          block('a', const Vec2(200, 300), PortSide.right),
          block('b', const Vec2(800, 400), PortSide.left),
        ],
      );
      final project = syntheticProject(
        id: 'p',
        name: 'Circuit',
        pages: [sheet],
      );
      final copy =
          multipleSchematicCopies(
            project,
            sheet,
            {'a'},
            1,
            const Vec2(0, 200),
          ).commands;
      final device = copy.whereType<AddDevice>().single.device;
      final connect = Connect(
        's',
        from: TerminalRef(deviceId: device.id, portId: 'port'),
        to: const TerminalRef(deviceId: 'b', portId: 'port'),
      );
      for (final explicit in [connect, AddWire('s', connect.wire)]) {
        final engine = ProjectEngine(project)..execute([
          for (final c in [...copy, explicit]) EcadCommand.fromJson(c.toJson()),
        ]);
        final placed = engine.project;
        expect(
          AutoConnect.wires(placed.pages.single).single.id,
          connect.wire.id,
        );
        engine.undo();
        expect(engine.project.sameContent(project), isTrue);
        engine.redo();
        expect(engine.project.sameContent(placed), isTrue);
      }
    },
  );

  test('separately safe copies must also remain separate from one another', () {
    final original = syntheticProject(
      id: 'p',
      name: 'Circuit',
      pages: [
        page('diagram', '1').copyWith(
          devices: [
            block('west', const Vec2(200, 300), PortSide.right),
            block('east', const Vec2(200, 200), PortSide.left),
            block('barrier', const Vec2(350, 300), PortSide.top),
          ],
        ),
      ],
    );
    final app = open(original)..select({'west', 'east'});
    const step = Vec2(300, 100);
    for (final offset in [step, step * 2]) {
      final one = multipleSchematicCopies(
        original,
        app.sheet,
        app.selectedIds,
        1,
        offset,
      );
      final engine = ProjectEngine(original)..execute(one.commands);
      expect(AutoConnect.wires(engine.project.pages.single), isEmpty);
    }
    app.duplicateSelection(multiple: (count: 2, step: step));
    expect(app.project, same(original));
    expect(app.status, contains(Msg.pasteWiringConflict.render()));
    expect(app.canUndo, isFalse);
  });

  test(
    'a fallback report number skips occupied continuations across sections',
    () {
      final source = EcadProject(
        id: 'source',
        name: 'Source',
        pages: [
          page('report', '1').copyWith(
            type: SheetType.billOfMaterials,
            report: const BomTableSpec(kind: BomReportKind.articles),
          ),
        ],
      );
      final target = EcadProject(
        id: 'target',
        name: 'Target',
        sections: const [SheetSection(id: 's', name: 'Group', number: '2')],
        pages: [
          page('first', '1'),
          page('other', '2.2').copyWith(sectionId: 's'),
        ],
      );
      final app = open(target);
      expect(app.copySheetFrom(source, 'report'), isTrue, reason: app.status);
      expect(app.sheet.number, '3');
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(app.project.sameContent(target), isTrue);
    },
  );

  test(
    'a contact required as a supplier carries its article and the entire chain',
    () {
      final base = DemoProject.create();
      final breaker = createBuiltinComponent(
        componentId: 'child',
        deviceId: 'breaker',
        kind: DeviceKind.breaker,
        designation: '-Q20',
        position: const Vec2(250, 500),
      );
      final contact = base.sheetById('sheet_contact')!;
      final relay = base.componentById('component_relay')!;
      Procurement suppliedBy(String id) => Procurement(
        source: ProcurementSource.included,
        includedInComponentId: id,
      );
      final source = base.copyWith(
        pages: [
          for (final p in base.pages)
            if (p.id == contact.id)
              p.copyWith(devices: [...p.devices, breaker.device])
            else
              p,
        ],
        components: [
          for (final c in base.components)
            if (c.id == relay.id)
              c.copyWith(procurement: suppliedBy('parent'))
            else
              c,
          const Component(id: 'parent', designation: '-K99'),
          breaker.component.copyWith(procurement: suppliedBy(relay.id)),
        ],
      );
      requireValidProject(source);
      final original = EcadProject(
        id: 'target',
        name: 'Target',
        pages: [page('landing', '01')],
      );
      final app = open(original);
      expect(app.copySheetFrom(source, contact.id), isTrue, reason: app.status);
      final child =
          app.project.componentById(app.sheet.devices.last.componentId)!;
      final copiedRelay =
          app.project.componentById(child.procurement.includedInComponentId!)!;
      expect(copiedRelay.auxiliaryOnly, isFalse);
      expect(copiedRelay.articleId, app.project.articles.single.id);
      expect(app.project.components, hasLength(3));
      final parent =
          app.project.componentById(
            copiedRelay.procurement.includedInComponentId!,
          )!;
      expect(parent.id, isNot('parent'));
      expect(parent.designation, '-K99');
      expect(
        app.bom.articles.expand((row) => row.componentIds),
        contains(copiedRelay.id),
      );
      app.undo();
      expect(app.project.sameContent(original), isTrue);
    },
  );

  for (final pair in [false, true]) {
    test(
      'a cut keeps free pins open and internal automatic wires intact, pair $pair',
      () async {
        final original = syntheticProject(
          id: 'project',
          name: 'Circuit',
          pages: [
            page('source', '1').copyWith(
              devices: [
                block('west', const Vec2(200, 300), PortSide.right),
                if (pair) block('east', const Vec2(800, 300), PortSide.left),
              ],
            ),
            page('target', '2').copyWith(
              devices: [
                block(
                  'foreign',
                  const Vec2(500, 300),
                  pair ? PortSide.right : PortSide.left,
                ),
              ],
            ),
          ],
        );
        final app = open(original)..selectAll();
        await app.copySelectionToClipboard(cut: true);
        expect(app.sheet.devices, isEmpty, reason: app.status);
        app.setSheet('target');
        final cut = app.project;
        await app.beginClipboardPaste(inPlace: true);
        expect(app.project, same(cut));
        expect(app.status, contains(Msg.pasteWiringConflict.render()));
        expect(app.undoHistory, hasLength(1));
        await app.beginClipboardPaste();
        final preview = app.pastePreview!;
        expect(preview.allowsPosition(preview.anchor), isFalse);
        expect(app.placeClipboard(preview.anchor), isFalse);
        expect(app.pastePreview, same(preview));
        expect(
          app.placeClipboard(const Vec2(200, 500)),
          isTrue,
          reason: app.status,
        );
        final wires = AutoConnect.wires(app.sheet);
        expect(wires, hasLength(pair ? 1 : 0));
        if (pair) {
          expect(wires.single.isAutomatic, isTrue);
          expect(
            {wires.single.from.ownerId, wires.single.to.ownerId},
            {'west', 'east'},
          );
        }
        expect(app.sheet.deviceById('west'), isNotNull);
        app.undo();
        app.undo();
        expect(app.project.sameContent(original), isTrue);
      },
    );
  }

  test(
    'only the first paste of a cut uses the original continuation network',
    () async {
      final app = open()..select({'dev_coil', 'marker_a', 'wire_coil'});
      await app.copySelectionToClipboard(cut: true);
      await app.beginClipboardPaste();
      expect(
        app.placeClipboard(const Vec2(700, 500)),
        isTrue,
        reason: app.status,
      );
      final moved = app.project;
      expect(app.sheet.continuationById('marker_a')!.linkId, 'link_signal');
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.wires, hasLength(2), reason: app.status);
      final copy = app.sheet.devices.last;
      expect(copy.componentId, isNot('component_relay'));
      expect(app.sheet.continuations.last.linkId, isNot('link_signal'));
      final index = ConnectivityIndex.build(app.project);
      ElectricalNode node(String id) =>
          index.portNodes[TerminalRef(deviceId: id, portId: 'a1')]!;
      expect(index.connected(node('dev_coil'), node(copy.id)), isFalse);
      app.undo();
      expect(app.project.sameContent(moved), isTrue);
    },
  );

  test(
    'a partial crossing cannot overwrite the clipboard or delete wiring',
    () async {
      final base = junction.scene();
      final engine = ProjectEngine(base)..execute([
        JunctionPlacement(base, 'diagram', junction.cross).choices().single,
      ]);
      final original = engine.project;
      final app = open(original);
      text = 'untouched';
      for (final ids in [
        {'junction'},
        {'junction', 'west', 'east', 'north'},
      ]) {
        app.select(ids);
        await app.copySelectionToClipboard(cut: true);
        expect(app.status, contains(l10n.cutCrossingEnds));
        expect(app.project, same(original));
        expect(text, 'untouched');
        expect(app.canUndo, isFalse);
      }
      app.selectAll();
      await app.copySelectionToClipboard(cut: true);
      expect(app.sheet.corners, isEmpty, reason: app.status);
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.corners.single.id, 'junction', reason: app.status);
      expect(app.sheet.wires, hasLength(4));
      app.undo();
      app.undo();
      expect(app.project.sameContent(original), isTrue);
    },
  );

  test(
    'a cut can retain an undrawn supplier without exposing its private note',
    () async {
      final seed = createBuiltinComponent(
        componentId: 'child',
        deviceId: 'Q',
        kind: DeviceKind.breaker,
        designation: '-Q1',
        position: const Vec2(200, 300),
      );
      final original = EcadProject(
        id: 'p',
        name: 'Circuit',
        pages: [
          page('source', '1').copyWith(devices: [seed.device]),
          page('target', '2'),
        ],
        components: [
          const Component(
            id: 'parent',
            designation: '-Q2',
            note: 'supplier secret',
          ),
          seed.component.copyWith(
            procurement: const Procurement(
              source: ProcurementSource.included,
              includedInComponentId: 'parent',
            ),
          ),
        ],
      );
      final app = open(original)..select({'Q'});
      await app.copySelectionToClipboard(cut: true);
      expect(app.sheet.devices, isEmpty, reason: app.status);
      expect(text, isNot(contains('supplier secret')));
      app.setSheet('target');
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.devices.single.componentId, 'child', reason: app.status);
      expect(app.project.components, hasLength(2));
      expect(
        app.project.componentById('child')!.procurement.includedInComponentId,
        'parent',
      );
      expect(app.project.componentById('parent')!.note, 'supplier secret');
      await app.beginClipboardPaste();
      expect(
        app.placeClipboard(const Vec2(500, 400)),
        isTrue,
        reason: app.status,
      );
      final duplicate = app.componentFor(app.sheet.devices.last);
      final supplier = duplicate.procurement.includedInComponentId!;
      expect(supplier, isNot('parent'));
      expect(app.project.componentById(supplier)!.note, isEmpty);
    },
  );

  test('multiple copies must fit the resolved layer stroke', () {
    final drawing = page('drawing', '1').copyWith(
      width: 1100,
      height: 780,
      drawingLayers: const [
        DrawingLayer(id: 'thick', name: 'Thick', lineWidth: 40),
      ],
      graphics: [
        DrawingElement(
          id: 'line',
          kind: DrawingKind.path,
          position: const Vec2(1040, 300),
          width: 0,
          height: 60,
          stroke: '#000000',
          strokeWidth: 1,
          layerId: 'thick',
          path: [
            PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
            PathSegment(verb: PathVerb.lineTo, points: [const Vec2(0, 60)]),
          ],
        ),
      ],
    );
    final app = open(
      EcadProject(id: 'project', name: 'Drawing', pages: [drawing]),
    )..select({'line'});
    final edge = schematicContent(app.project, app.sheet).right;
    app.duplicateSelection(
      multiple: (count: 1, step: Vec2(edge - 1040 - 10, 0)),
    );
    expect(app.sheet.graphics, hasLength(1));
    expect(app.status, contains(l10n.copyOutsideSheet));
    expect(app.canUndo, isFalse);
    app.duplicateSelection(
      multiple: (count: 1, step: Vec2(edge - 1040 - 24, 0)),
    );
    expect(app.sheet.graphics, hasLength(2), reason: app.status);
  });

  test('sheet transfer skips numbers reserved for report continuations', () {
    final source = EcadProject(
      id: 'source',
      name: 'Source',
      pages: [page('drawing', '01.2')],
    );
    final original = EcadProject(
      id: 'target',
      name: 'Target',
      pages: [
        page('report', '01').copyWith(
          type: SheetType.billOfMaterials,
          report: const BomTableSpec(kind: BomReportKind.articles),
        ),
      ],
    );
    final app = open(original);
    expect(app.copySheetFrom(source, 'drawing'), isTrue, reason: app.status);
    expect(app.sheet.number, '02');
    expect(app.undoHistory, hasLength(1));
    app.undo();
    expect(app.project.sameContent(original), isTrue);
  });

  test('one sheet can carry a thousand components in one undo step', () {
    final source = syntheticProject(
      id: 'source',
      name: 'Source',
      pages: [
        page('drawing', '2').copyWith(
          width: 12000,
          height: 9000,
          devices: [
            for (var n = 0; n < 1000; n++)
              block(
                'part-$n',
                Vec2(200.0 + (n % 40) * 260, 200.0 + (n ~/ 40) * 280),
                PortSide.right,
              ),
          ],
        ),
      ],
    );
    requireValidProject(source);
    requireProjectFileSize(source);
    final before = EcadProject(
      id: 'target',
      name: 'Target',
      pages: [page('landing', '1')],
    );
    final app = open(before);
    expect(app.copySheetFrom(source, 'drawing'), isTrue, reason: app.status);
    final inserted = app.project;
    expect(app.sheet.devices, hasLength(1000));
    expect(inserted.components, hasLength(1000));
    expect(app.undoHistory, hasLength(1));
    app.undo();
    expect(app.project.sameContent(before), isTrue);
    app.redo();
    expect(app.project.sameContent(inserted), isTrue);
  });

  for (final grazing in [false, true]) {
    test(
      'reject rotation that changes a block near a ${grazing ? 'body' : 'row boundary'}',
      () async {
        final source = page('source', '1').copyWith(
          devices: [
            block('Q1', const Vec2(200, 300), PortSide.right),
            if (grazing) ...[
              block('Q2', const Vec2(800, 300.0000006), PortSide.left),
              block('Q3', const Vec2(500, 309.9900003), PortSide.bottom),
            ] else ...[
              block('Q2', const Vec2(500, 300.0000006), PortSide.left),
              block('Q3', const Vec2(800, 300.0000012), PortSide.right),
            ],
          ],
        );
        final project = syntheticProject(
          id: 'p',
          name: 'Circuit',
          pages: [source, page('target', '2')],
        );
        final app = open(project)..select({'Q1', 'Q2', 'Q3'});
        await app.copySelectionToClipboard();
        app.setSheet('target');
        await app.beginClipboardPaste(asBlock: true);
        const position = Vec2(1100, 650);
        final original = app.pastePreview!;
        expect(
          AutoConnect.automaticWires(original.preview.pages.single),
          hasLength(1),
        );
        expect(original.allowsPosition(position), isTrue);
        app.rotateSelection();
        app.rotateSelection();
        final rejected = app.pastePreview!;
        expect(
          AutoConnect.automaticWires(rejected.preview.pages.single),
          isEmpty,
        );
        expect(app.status, Msg.blockWiringChanged.render());
        expect(rejected.allowsPosition(position), isFalse);
        expect(
          () => rejected.commandsAt(position),
          throwsA(
            isA<EcadException>().having(
              (error) => error.code,
              'code',
              'block_wiring_changed',
            ),
          ),
        );
        expect(app.placeClipboard(position), isFalse);
        expect(app.status, contains(Msg.blockWiringChanged.render()));
        expect(app.pastePreview, same(rejected));
        expect(app.project, same(project));
        expect(app.canUndo, isFalse);
        app.rotateSelection();
        app.rotateSelection();
        if (grazing) {
          app.mirrorSelection();
          expect(app.pastePreview!.allowsPosition(position), isFalse);
          expect(app.placeClipboard(position), isFalse);
          app.mirrorSelection();
        }
        expect(app.pastePreview!.allowsPosition(position), isTrue);
        expect(app.placeClipboard(position), isTrue, reason: app.status);
        expect(
          AutoConnect.automaticWires(app.sheet).single.joins(
            TerminalRef(deviceId: app.sheet.devices.first.id, portId: 'port'),
            TerminalRef(deviceId: app.sheet.devices[1].id, portId: 'port'),
          ),
          isTrue,
        );
        app.undo();
        expect(app.project.sameContent(project), isTrue);
      },
    );
  }

  test(
    'translation cannot silently round an automatic pair out of tolerance',
    () async {
      final source = page('source', '1').copyWith(
        devices: [
          block('Q1', const Vec2(200, 300), PortSide.right),
          block('Q2', const Vec2(500, 300.000001), PortSide.left),
        ],
      );
      final project = syntheticProject(
        id: 'p',
        name: 'Circuit',
        pages: [source, page('target', '2').copyWith(height: 6000)],
      );
      final app = open(project)..select({'Q1', 'Q2'});
      await app.copySelectionToClipboard();
      app.setSheet('target');
      await app.beginClipboardPaste(asBlock: true);
      final copy = app.pastePreview!;
      const unsafe = Vec2(500, 4200);
      expect(copy.allowsPosition(unsafe), isFalse);
      expect(app.placeClipboard(unsafe), isFalse);
      expect(app.project, same(project));
      expect(
        app.placeClipboard(const Vec2(500, 700)),
        isTrue,
        reason: app.status,
      );
      expect(AutoConnect.automaticWires(app.sheet), hasLength(1));
    },
  );

  test(
    'the preview protects manual waypoints inside a target symbol',
    () async {
      final source = page('source', '1').copyWith(
        devices: [
          block('a', const Vec2(200, 300), PortSide.right),
          block('b', const Vec2(800, 300), PortSide.left),
        ],
        wires: [
          Wire(
            id: 'w',
            from: const TerminalRef(deviceId: 'a', portId: 'port'),
            to: const TerminalRef(deviceId: 'b', portId: 'port'),
            waypoints: const [Vec2(500, 300)],
          ),
        ],
      );
      final target = page(
        'target',
        '2',
      ).copyWith(devices: [block('stop', const Vec2(500, 300), PortSide.top)]);
      final project = syntheticProject(
        id: 'p',
        name: 'Circuit',
        pages: [source, target],
      );
      final app = open(project)..select({'a', 'b'});
      await app.copySelectionToClipboard();
      app.setSheet(target.id);
      await app.beginClipboardPaste(asBlock: true);
      final preview = app.pastePreview!;
      expect(preview.allowsPosition(preview.anchor), isFalse);
      expect(app.placeClipboard(preview.anchor), isFalse);
      expect(app.project, same(project));
      expect(app.pastePreview, same(preview));
      final safe = preview.anchor + const Vec2(0, 200);
      expect(preview.allowsPosition(safe), isTrue);
      expect(app.placeClipboard(safe), isTrue, reason: app.status);
      expect(app.sheet.wires.single.waypoints, [const Vec2(500, 500)]);
    },
  );

  test(
    'a local block keeps its article when two sources share technical data',
    () async {
      final demo = DemoProject.create();
      final chosen = demo.articles.first.copyWith(
        sourceUrl: 'https://example.org/selected',
      );
      final project = demo.copyWith(
        articles: [
          chosen.copyWith(
            id: 'alternative',
            sourceUrl: 'https://example.org/other',
          ),
          chosen,
          ...demo.articles.skip(1),
        ],
      );
      final app = open(project)..select({'dev_coil'});
      await app.copySelectionToClipboard();
      expect(text, isNot(contains('example.org')));
      await app.beginClipboardPaste(asBlock: true);
      expect(app.pastePreview!.preview.components.single.articleId, chosen.id);
      expect(
        app.placeClipboard(const Vec2(700, 500)),
        isTrue,
        reason: app.status,
      );
      expect(app.componentFor(app.sheet.devices.last).articleId, chosen.id);
      expect(app.project.articles, project.articles);
    },
  );

  testWidgets('a peer added from an orphan block marker restores both links', (
    tester,
  ) async {
    final base = continuationProject();
    final source = base.pages.first;
    final target = base.pages.last;
    final paired = base.copyWith(
      pages: [source.copyWith(wires: []), target],
      continuationLinks: [
        for (final link in base.continuationLinks)
          link.id == 'network'
              ? link.copyWith(mode: ContinuationMode.pairs)
              : link,
      ],
    );
    final app = continuationController(paired);
    final workspace = await mountContinuations(tester, app, panel: true);
    app.select({'source'});
    await app.copySelectionToClipboard();
    workspace.openSheet(app, target.id);
    await app.beginClipboardPaste(asBlock: true);
    expect(
      app.placeClipboard(const Vec2(500, 400)),
      isTrue,
      reason: app.status,
    );
    final orphan = app.sheet.continuations.last;
    expect(orphan.pairGroup, isNotNull);
    expect(ContinuationIndex(app.project).counterparts(orphan), isEmpty);
    app.select({orphan.id});
    app.setPanel(SidePanel.properties);
    await tester.pumpAndSettle();
    await continuationClick(tester, l10n.anotherMarkerOnThisNet);
    await tester.enterText(
      find.byKey(const ValueKey('continuation-picker-search')),
      source.id,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey(('continuation-picker-sheet', source.id))),
    );
    await tester.pumpAndSettle();
    expect(app.sheet.id, source.id);
    await tester.tapAt(continuationPoint(tester, app, const Vec2(400, 400)));
    await tester.pumpAndSettle();
    await continuationClick(tester, l10n.save);
    final peer = app.sheet.continuations.last;
    expect(peer.id, isNot(orphan.id));
    expect(peer.linkId, orphan.linkId);
    expect(peer.pairGroup, orphan.pairGroup);
    final index = ContinuationIndex(app.project);
    expect(index.counterparts(orphan).single.marker.id, peer.id);
    expect(index.counterparts(peer).single.marker.id, orphan.id);
    expect(app.placingContinuationPairGroup, isNull);
    app.undo();
    expect(ContinuationIndex(app.project).counterparts(orphan), isEmpty);
    app.redo();
    expect(
      ContinuationIndex(app.project).counterparts(orphan).single.marker.id,
      peer.id,
    );
    await unmountContinuations(tester);
  });

  test(
    'partial and rotated block copies keep only original pairs on their common net',
    () async {
      final source = page('source', '1').copyWith(
        continuations: [
          for (final (i, id) in ['a', 'b', 'c', 'd'].indexed)
            ContinuationMarker(
              id: id,
              linkId: 'l',
              position: Vec2(200.0 * (i + 1), i.isEven ? 200 : 400),
            ),
        ],
      );
      final project = syntheticProject(
        id: 'p',
        name: 'Circuit',
        pages: [source, page('target', '2')],
      ).copyWith(
        continuationLinks: const [
          ContinuationLink(id: 'l', label: 'L', mode: ContinuationMode.pairs),
        ],
      );
      final app = open(project)..select({'a', 'c'});
      await app.copySelectionToClipboard();
      app.setSheet('target');
      await app.beginClipboardPaste(asBlock: true);
      expect(
        app.placeClipboard(const Vec2(400, 300)),
        isTrue,
        reason: app.status,
      );
      final partial = app.project;
      for (final m in app.sheet.continuations) {
        expect(ContinuationIndex(partial).counterparts(m), isEmpty);
        expect(ContinuationIndex(partial).hasCounterpart(m), isFalse);
      }
      expect(
        app.sheet.continuations.map((m) => m.linkId).toSet(),
        hasLength(1),
      );
      expect(app.sheet.continuations.first.linkId, isNot('l'));
      app.setSheet(source.id);
      app.select({'a', 'b', 'c', 'd'});
      await app.copySelectionToClipboard();
      final fragment = SchematicFragment.decode(text);
      expect(fragment.pairs, {'a': 'b', 'c': 'd'});
      expect(
        () => SchematicFragment.decode(text.replaceFirst('"a":"b"', '"a":"d"')),
        throwsA(isA<EcadException>()),
      );
      app.setSheet('target');
      await app.beginClipboardPaste(asBlock: true);
      app.rotateSelection();
      expect(
        app.placeClipboard(const Vec2(1200, 400)),
        isTrue,
        reason: app.status,
      );
      final saved = EcadProject.fromJson(jsonDecode(jsonEncode(app.project)));
      final index = ContinuationIndex(saved);
      final rotated = saved.pages.last.continuations.skip(2).toList();
      expect(rotated.map((m) => m.linkId).toSet(), hasLength(1));
      for (final (i, m) in rotated.indexed) {
        expect(index.counterparts(m).single.marker.id, rotated[i ^ 1].id);
      }
      final changed = saved.copyWith(
        pages: [
          saved.pages.first,
          saved.pages.last.copyWith(
            continuations: [
              for (final m in saved.pages.last.continuations)
                m.copyWith(pairGroup: null),
            ],
          ),
        ],
      );
      expect(saved.sameContent(changed), isFalse);
      app.undo();
      expect(app.project.sameContent(partial), isTrue);
      app.redo();
      expect(app.project.sameContent(saved), isTrue);
    },
  );

  testWidgets(
    'an independent block waits for a click on another sheet and inserts once',
    (tester) async {
      final app = continuationController();
      final workspace = await mountContinuations(tester, app);
      app.select({'same-0'});
      await app.copySelectionToClipboard();
      workspace.openSheet(app, 'target-sheet');
      app.viewport.focus();
      await tester.pumpAndSettle();
      final original = app.project;
      await shortcut(tester, LogicalKeyboardKey.keyK);
      await tester.pumpAndSettle();
      tester.testTextInput.enterText(l10n.pasteIndependentBlock);
      await tester.pumpAndSettle();
      await continuationClick(tester, l10n.pasteIndependentBlock);
      final preview = app.pastePreview;
      expect(preview, isNotNull, reason: app.status);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      const point = Vec2(660, 450);
      final position = continuationPoint(tester, app, point);
      await mouse.moveTo(position);
      await tester.pumpAndSettle();
      expect(app.project, same(original));
      expect(app.pastePreview, same(preview));
      expect(app.viewport.pastePosition, point);
      await tester.tapAt(position);
      await tester.pumpAndSettle();
      final inserted = app.project;
      expect(app.pastePreview, isNull, reason: app.status);
      expect(app.sheet.continuations, hasLength(2));
      final marker = app.sheet.continuations.last;
      expect(marker.linkId, isNot('network'));
      expect(marker.manualOnly, isTrue);
      expect(marker.position, point);
      expect(app.selectedIds, {marker.id});
      expect(app.undoLabel, l10n.pasteIndependentBlock);
      app.undo();
      expect(app.project.sameContent(original), isTrue);
      app.redo();
      expect(app.project.sameContent(inserted), isTrue);
      await mouse.removePointer();
      await unmountContinuations(tester);
    },
  );

  test(
    'transformed blocks keep isolated links and leave ordinary paste untouched',
    () async {
      final app = open(continuationProject())..select({'source', 'same-0'});
      await app.copySelectionToClipboard();
      final initial = app.project;
      await app.beginClipboardPaste(asBlock: true);
      app.cancelClipboardPreview();
      expect(app.project, same(initial));
      expect(app.canUndo, isFalse);
      await app.beginClipboardPaste(asBlock: true);
      app.mirrorSelection();
      app.rotateSelection();
      final preview = app.pastePreview!;
      expect(preview.isBlock, isTrue);
      expect(app.placeClipboard(const Vec2(950, 700)), isFalse);
      expect(app.pastePreview, same(preview));
      expect(app.project, same(initial));
      expect(
        app.placeClipboard(const Vec2(1600, 1000)),
        isTrue,
        reason: app.status,
      );
      final firstLink = app.sheet.continuations.last.linkId;
      expect(firstLink, isNot('network'));
      expect(
        app.sheet.continuations
            .skip(2)
            .every((m) => m.linkId == firstLink && m.manualOnly),
        isTrue,
      );
      await app.beginClipboardPaste(asBlock: true);
      expect(
        app.placeClipboard(const Vec2(1200, 1200)),
        isTrue,
        reason: app.status,
      );
      expect(
        app.sheet.continuations.last.linkId,
        isNot(anyOf('network', firstLink)),
      );
      await app.beginClipboardPaste();
      expect(
        app.placeClipboard(const Vec2(1200, 500)),
        isTrue,
        reason: app.status,
      );
      expect(app.sheet.continuations.last.linkId, 'network');
      expect(app.sheet.continuations.last.manualOnly, isFalse);
    },
  );

  test(
    'a block facing a free pin on another project stays disconnected',
    () async {
      final source = open(
        syntheticProject(
          id: 'from',
          name: 'Source',
          pages: [
            page('drawing', '1').copyWith(
              devices: [block('Q1', const Vec2(200, 300), PortSide.right)],
            ),
          ],
        ),
      )..select({'Q1'});
      final app = open(
        syntheticProject(
          id: 'to',
          name: 'Target',
          pages: [
            page('drawing', '1').copyWith(
              devices: [block('Q1', const Vec2(800, 300), PortSide.left)],
            ),
          ],
        ),
      );
      await source.copySelectionToClipboard();
      final initial = app.project;
      await app.beginClipboardPaste(asBlock: true);
      expect(app.project, same(initial));
      final preview = app.pastePreview!;
      expect(preview.allowsPosition(preview.anchor), isTrue);
      expect(app.placeClipboard(preview.anchor), isTrue, reason: app.status);
      expect(app.componentFor(app.sheet.devices.last).designation, '-Q2');
      expect(AutoConnect.wires(app.sheet), isEmpty);
      expect(app.sheet.devices.first.manualPorts.ids, isEmpty);
      expect(app.sheet.devices.last.manualPorts.ids, {'port'});
      expect(source.sheet.devices.single.manualPorts.ids, isEmpty);
      app.undo();
      expect(app.project.sameContent(initial), isTrue);
    },
  );

  test(
    'an independent block never consumes a pending cut or its IDs',
    () async {
      final app = open()..select({'dev_coil'});
      await app.copySelectionToClipboard(cut: true);
      await app.beginClipboardPaste(asBlock: true);
      expect(
        app.placeClipboard(const Vec2(600, 300)),
        isTrue,
        reason: app.status,
      );
      final copy = app.sheet.devices.single;
      expect(copy.id, isNot('dev_coil'));
      expect(copy.componentId, isNot('component_relay'));
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.devices.last.id, 'dev_coil', reason: app.status);
      expect(app.sheet.devices.last.componentId, 'component_relay');
    },
  );

  testWidgets(
    'paste follows the pointer, then the last click when the pointer leaves',
    (tester) async {
      final app = continuationController();
      await mountContinuations(tester, app);
      await selectContinuation(tester, app);
      await shortcut(tester, LogicalKeyboardKey.keyC);
      const click = Vec2(1220, 980);
      const hover = Vec2(1380, 910);
      await tester.tapAt(continuationPoint(tester, app, click));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(continuationPoint(tester, app, hover));
      await shortcut(tester, LogicalKeyboardKey.keyV);
      await tester.pumpAndSettle();
      expect(app.viewport.pastePosition, hover);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(app.viewport.pastePosition, click);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.sheet.continuations.last.position, click);
      await mouse.removePointer();
      await unmountContinuations(tester);
    },
  );

  testWidgets('a keyboard cursor can place a paste over the last click', (
    tester,
  ) async {
    final app = continuationController();
    await mountContinuations(tester, app);
    await selectContinuation(tester, app);
    await shortcut(tester, LogicalKeyboardKey.keyC);
    await tester.tapAt(continuationPoint(tester, app, const Vec2(1220, 980)));
    app.viewport.toggleKeyboardCursor();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final cursor = app.viewport.keyboardPoint;
    expect(cursor, isNotNull);
    await shortcut(tester, LogicalKeyboardKey.keyV);
    await tester.pumpAndSettle();
    expect(app.viewport.pastePosition, cursor);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(app.sheet.continuations.last.position, cursor, reason: app.status);
    await unmountContinuations(tester);
  });

  testWidgets(
    'first Ctrl+V on another sheet keeps coordinates, including after undo',
    (tester) async {
      final app = continuationController(DemoProject.create());
      final workspace = await mountContinuations(tester, app);
      final coil = app.sheet.devices.single;
      app.select({coil.id});
      app.viewport.focus();
      await tester.pump();
      await shortcut(tester, LogicalKeyboardKey.keyC);
      final target = app.project.pages[1];
      app.addSheet();
      final empty = app.activeSheetId;
      expect(empty, isNot(target.id));
      workspace.openSheet(app, empty);
      await tester.pumpAndSettle();
      app.viewport.focus();
      await tester.pump();
      await shortcut(tester, LogicalKeyboardKey.keyV);
      await tester.pumpAndSettle();
      expect(app.sheet.devices.single.position, coil.position);
      final inserted = app.project;
      expect(app.sheet.devices.single.id, isNot(coil.id));
      await shortcut(tester, LogicalKeyboardKey.keyV);
      expect(app.pastePreview, isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      app.undo();
      expect(app.sheet.devices, isEmpty);
      app.redo();
      expect(app.project.sameContent(inserted), isTrue);
      app.undo();
      await tester.pumpAndSettle();
      await shortcut(tester, LogicalKeyboardKey.keyV);
      await tester.pumpAndSettle();
      expect(app.sheet.devices.single.position, coil.position);
      await unmountContinuations(tester);
    },
  );

  test(
    'cross-project paste keeps positions and free tags despite identical IDs',
    () async {
      final source = open()..select({'dev_coil'});
      final original = source.project;
      await source.copySelectionToClipboard();
      final target = open(
        EcadProject(
          id: original.id,
          name: 'Target',
          pages: [Sheet(id: source.sheet.id, name: 'Target', number: '1')],
        ),
      );
      text = '${text.replaceAll('\n', '\r\n')}\r\n';
      await target.beginClipboardPaste();
      expect(target.pastePreview, isNull, reason: target.status);
      final copy = target.sheet.devices.single;
      expect(copy.position, source.sheet.devices.single.position);
      expect(copy.id, isNot('dev_coil'));
      expect(copy.componentId, isNot('component_relay'));
      expect(target.project.components.single.designation, '-K1');
      expect(target.project.articles.single.id, isNot('article_relay'));
      expect(
        target.project.components.single.articleId,
        target.project.articles.single.id,
      );
      expect(source.project, same(original));
      final after = target.project;
      target.undo();
      expect(target.project.articles, isEmpty);
      expect(target.project.components, isEmpty);
      target.redo();
      expect(target.project.sameContent(after), isTrue);
    },
  );

  test(
    'a body outside the frame falls back to placement and explicit paste refuses it',
    () async {
      final source = open()..select({'dev_coil'});
      await source.copySelectionToClipboard();
      final target = open(
        EcadProject(
          id: 'target',
          name: 'Target',
          pages: [
            Sheet(
              id: 'small',
              name: 'Small',
              number: '1',
              showFrame: false,
              width: 301,
              height: 300,
              paperSizeMm: const SizeMm(width: 301, height: 300),
            ),
          ],
        ),
      );
      expect(
        symbolBounds(source.sheet.devices.single).right,
        greaterThan(schematicContent(target.project, target.sheet).right),
      );
      await target.beginClipboardPaste();
      expect(target.pastePreview, isNotNull);
      expect(target.canUndo, isFalse);
      await target.beginClipboardPaste(inPlace: true);
      expect(target.pastePreview, isNull);
      expect(target.canUndo, isFalse);
      expect(target.status, l10n.copyOutsideSheet);
    },
  );

  testWidgets(
    'Ctrl+X moves a main function with the original identity exactly once',
    (tester) async {
      final app = continuationController(DemoProject.create());
      await mountContinuations(tester, app);
      final before = app.project;
      app.select({'dev_coil'});
      app.viewport.focus();
      await tester.pump();
      await shortcut(tester, LogicalKeyboardKey.keyX);
      await tester.pumpAndSettle();
      expect(app.sheet.devices, isEmpty, reason: app.status);
      expect(app.project.pages[1].devices, hasLength(2));
      expect(
        app.resolver.mainOccurrence('component_relay')!.device.id,
        'dev_contact',
      );
      await shortcut(tester, LogicalKeyboardKey.keyV);
      expect(app.pastePreview!.selectedIds, {'dev_coil'});
      app.placeClipboard(const Vec2(600, 300));
      final after = app.project;
      expect(
        app.resolver.mainOccurrence('component_relay')!.device.id,
        'dev_coil',
      );
      expect(
        app.componentFor(app.sheet.devices.single).articleId,
        'article_relay',
      );
      expect(app.project.components.length, before.components.length);
      expect(app.project.pages[1].devices.first.componentId, 'component_relay');
      app.undo();
      app.undo();
      expect(app.project.sameContent(before), isTrue);
      app.redo();
      app.redo();
      expect(app.project.sameContent(after), isTrue);
      await tester.pumpAndSettle();
      await shortcut(tester, LogicalKeyboardKey.keyV, shift: true);
      await tester.pumpAndSettle();
      expect(app.sheet.devices, hasLength(2), reason: app.status);
      expect(app.sheet.devices.last.id, isNot('dev_coil'));
      expect(app.componentFor(app.sheet.devices.last).designation, '-K2');
      expect(
        app.sheet.devices.last.position,
        before.pages.first.devices.single.position,
      );
      await unmountContinuations(tester);
    },
  );

  test(
    'cut moves an explicitly chosen main function beside its auxiliary',
    () async {
      final app = open();
      app.setSheet('sheet_contact');
      expect(app.setMainFunction(app.activeSheetId, 'dev_reference'), isTrue);
      app.select({'dev_reference'});
      await app.copySelectionToClipboard(cut: true);
      expect(
        app.resolver.mainOccurrence('component_relay')!.device.id,
        'dev_coil',
      );
      await app.beginClipboardPaste();
      expect(app.placeClipboard(const Vec2(300, 250)), isFalse);
      app.cancelClipboardPreview();
      await app.beginClipboardPaste(inPlace: true);
      expect(
        app.resolver.mainOccurrence('component_relay')!.device.id,
        'dev_reference',
      );
      expect(app.sheet.devices.last.isMainFunction, isTrue);
      expect(
        app.project.components,
        hasLength(DemoProject.create().components.length),
      );
    },
  );

  test(
    'a cut cannot replace a different main function chosen before paste',
    () async {
      final app = open()..setSheet('sheet_contact');
      expect(app.setMainFunction(app.activeSheetId, 'dev_reference'), isTrue);
      app.select({'dev_reference'});
      await app.copySelectionToClipboard(cut: true);
      expect(app.setMainFunction(app.activeSheetId, 'dev_contact'), isTrue);
      final before = app.project;
      await app.beginClipboardPaste();
      expect(app.pastePreview, isNull);
      expect(app.project, same(before));
      expect(app.status, contains(Msg.aComponentCanHaveOnlyOneMain.render()));
      app.undo();
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.devices.last.id, 'dev_reference');
    },
  );

  test(
    'manual wires stay internal, and a cut cannot remove an unrepresented wire',
    () async {
      final app = open()..select({'dev_coil', 'wire_coil'});
      await app.copySelectionToClipboard(cut: true);
      expect(app.canUndo, isFalse);
      expect(text, isEmpty);
      app.select({'dev_coil', 'marker_a', 'wire_coil'});
      await app.copySelectionToClipboard(cut: true);
      final pending = text;
      expect(app.sheet.wires, isEmpty);
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.wires.single.id, 'wire_coil');
      expect(app.sheet.wires.single.to.ownerId, 'dev_coil');
      expect(app.sheet.wires.single.from.ownerId, 'marker_a');
      final foreign = open(
        EcadProject(
          id: 'other',
          name: 'Other',
          pages: [Sheet(id: 'empty', name: 'Empty', number: '1')],
        ),
      );
      text = pending;
      await foreign.beginClipboardPaste(inPlace: true);
      expect(foreign.sheet.wires.single.id, isNot('wire_coil'));
      expect(
        foreign.sheet.wires.single.to.ownerId,
        foreign.sheet.devices.single.id,
      );
      expect(foreign.sheet.continuations.single.linkId, isNot('link_signal'));
    },
  );

  for (final stale in [
    'write failed',
    'selection',
    'sheet',
    'inactive',
    'revision',
  ]) {
    test('cut cannot delete after $stale', () async {
      final app = open()..select({'dev_coil'});
      write = Completer<void>();
      var active = true;
      final cut = app.copySelectionToClipboard(
        cut: true,
        isActive: () => active,
      );
      switch (stale) {
        case 'selection':
          app.select({'marker_a'});
        case 'sheet':
          app.setSheet('sheet_contact');
        case 'inactive':
          active = false;
        case 'revision':
          app.renameSheet('Renamed');
      }
      final before = app.project;
      if (stale == 'write failed') {
        write!.completeError(PlatformException(code: 'failed'));
      } else {
        write!.complete();
      }
      await cut;
      expect(app.project, same(before));
      expect(app.project.pages.first.devices.single.id, 'dev_coil');
    });
  }

  testWidgets(
    'multiple copies have distinct tags and a single reversible history entry',
    (tester) async {
      final app = continuationController(DemoProject.create());
      await mountContinuations(tester, app);
      final before = app.project;
      app.select({'dev_coil'});
      app.viewport.focus();
      await tester.pump();
      await shortcut(tester, LogicalKeyboardKey.keyD, shift: true);
      await tester.pumpAndSettle();
      await tester.enterText(continuationField(l10n.numberOfCopies), '3');
      await tester.enterText(continuationField(l10n.copyStepX), '190');
      await tester.enterText(continuationField(l10n.copyStepY), '0');
      await continuationClick(tester, l10n.apply);
      expect(app.selectedIds, hasLength(3), reason: app.status);
      final copies = app.sheet.devices.skip(1);
      expect(copies.map((d) => d.id).toSet(), app.selectedIds);
      expect(copies.map((d) => app.componentFor(d).designation), [
        '-K2',
        '-K3',
        '-K4',
      ]);
      expect(copies.map((d) => d.position), const [
        Vec2(490, 250),
        Vec2(680, 250),
        Vec2(870, 250),
      ]);
      expect(
        app.bom.articles
            .singleWhere((a) => a.articleId == 'article_relay')
            .requiredTotal
            .knownBaseUnits,
        4,
      );
      final after = app.project;
      expect(app.undoHistory.single.label, l10n.multipleCopiesCreated);
      app.undo();
      expect(app.project.sameContent(before), isTrue);
      app.redo();
      expect(app.project.sameContent(after), isTrue);
      await unmountContinuations(tester);
    },
  );

  test('a late collision and an invalid count refuse the entire batch', () {
    final app =
        open()
          ..setSheet('sheet_contact')
          ..select({'dev_contact'});
    final before = app.project;
    for (final options in [
      (count: 2, step: const Vec2(150, 0)),
      (count: 21, step: const Vec2(10, 0)),
      (count: 1, step: Vec2.zero),
      (count: 3, step: const Vec2(500, 0)),
    ]) {
      app.duplicateSelection(multiple: options);
      expect(app.project, same(before));
      expect(app.canUndo, isFalse);
      expect(app.selectedIds, {'dev_contact'});
    }
  });

  test(
    'a modified clipboard cannot consume or replay a pending move',
    () async {
      final app = open()..select({'dev_coil'});
      await app.copySelectionToClipboard(cut: true);
      final original = text;
      text = text.replaceFirst('"description":""', '"description":"other"');
      expect(text, isNot(original));
      await app.beginClipboardPaste(inPlace: true);
      final changed = app.sheet.devices.single;
      expect(changed.id, isNot('dev_coil'));
      expect(app.componentFor(changed).description, 'other');
      app.undo();
      text = original;
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.devices.single.id, 'dev_coil');
      app.undo();
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.devices.single.id, isNot('dev_coil'));
    },
  );

  test(
    'renaming preserves incoming free tags, supply links and the target catalogue',
    () async {
      final origin = StructureContext(
        functionPath: ['SRC'],
        locationPath: ['OLD'],
      );
      final destination = StructureContext(
        functionPath: ['DST'],
        locationPath: ['NEW'],
      );
      final seeds = [
        for (final n in [1, 2])
          createBuiltinComponent(
            componentId: 'item$n',
            deviceId: 'device$n',
            kind: DeviceKind.breaker,
            designation: '-Q$n',
            articleId: 'part',
            position: Vec2(200.0 * n, 300),
          ),
      ];
      const article = Article(
        id: 'part',
        name: 'Breaker',
        unit: QuantityUnit.piece,
      );
      final source = open(
        EcadProject(
          id: 'source',
          name: 'Source',
          components: [
            for (final (index, seed) in seeds.indexed)
              seed.component.copyWith(
                designation: null,
                reference: ComponentReference(
                  context: origin,
                  localDesignation: 'Q${index + 1}',
                ),
                procurement:
                    index == 0
                        ? const Procurement()
                        : const Procurement(
                          source: ProcurementSource.included,
                          includedInComponentId: 'item1',
                        ),
              ),
          ],
          articles: [article],
          pages: [
            Sheet(
              id: 's',
              name: 'Sheet',
              number: '1',
              structure: origin,
              devices: [for (final seed in seeds) seed.device],
            ),
          ],
        ),
      )..select({'device1', 'device2'});
      final target = open(
        EcadProject(
          id: 'target',
          name: 'Target',
          components: const [
            Component(id: 'existing', designation: '=dst+new-q1'),
          ],
          articles: [article.copyWith(id: 'kept', note: 'Local note')],
          pages: [
            Sheet(id: 's', name: 'Sheet', number: '1', structure: destination),
          ],
        ),
      );
      final before = target.project;
      await source.copySelectionToClipboard();
      await target.beginClipboardPaste(inPlace: true);
      expect(target.sheet.devices, hasLength(2), reason: target.status);
      final copies = target.project.components.skip(1);
      expect(copies.map((c) => c.designation), ['=DST+NEW-Q3', '=DST+NEW-Q2']);
      expect(copies.last.procurement.includedInComponentId, copies.first.id);
      expect(copies.map((c) => c.articleId), ['kept', 'kept']);
      expect(target.project.articles.single.note, 'Local note');
      final after = target.project;
      final preview = DeviceNumbering(after).preview(sheetId: target.sheet.id);
      expect(preview.changes[copies.first.id]!.full, '=DST+NEW-Q2');
      expect(preview.changes[copies.last.id]!.full, '=DST+NEW-Q3');
      final numbered = ProjectEngine(after)..execute([preview.command]);
      expect(nextLocalDesignation(numbered.project, destination, 'Q'), 'Q4');
      target.undo();
      expect(target.project.sameContent(before), isTrue);
      target.redo();
      expect(target.project.sameContent(after), isTrue);
    },
  );

  test(
    'a terminal collision preserves the other incoming numbers on the target strip',
    () async {
      TerminalStrip strip(String id, String label) => TerminalStrip(
        id: id,
        reference: ComponentReference(localDesignation: label),
      );
      final terminals = [
        for (final (i, label) in ['1', '2', 'PE'].indexed)
          createTerminalComponent(
            componentId: 'item$i',
            deviceId: 'device$i',
            stripId: 'source',
            number: label,
            position: Vec2(200.0 * (i + 1), 300),
          ),
      ];
      final source = open(
        EcadProject(
          id: 'original',
          name: 'Original',
          terminalStrips: [strip('source', 'X1')],
          components: [for (final terminal in terminals) terminal.component],
          pages: [
            Sheet(
              id: 's',
              name: 'Sheet',
              number: '1',
              devices: [for (final terminal in terminals) terminal.device],
            ),
          ],
        ),
      )..selectAll();
      final target = open(
        EcadProject(
          id: 'target',
          name: 'Target',
          terminalStrips: [strip('source', 'X9'), strip('local', 'X1')],
          components: const [Component(id: 'assigned', designation: '-X1:1')],
          pages: [Sheet(id: 's', name: 'Sheet', number: '1')],
        ),
      );
      await source.copySelectionToClipboard();
      await target.beginClipboardPaste(inPlace: true);
      expect(target.sheet.devices, hasLength(3), reason: target.status);
      final assignments = target.project.components
          .skip(1)
          .map((c) => c.terminal!);
      expect(assignments.map((t) => t.number), ['3', '2', 'PE']);
      expect(assignments.map((t) => t.stripId).toSet(), {'local'});
      expect(target.project.terminalStrips, hasLength(2));
    },
  );

  test(
    'a locked sheet can supply a copy but never be cut or pasted into',
    () async {
      final demo = DemoProject.create();
      final source = demo.copyWith(
        pages: [demo.pages.first.copyWith(locked: true), ...demo.pages.skip(1)],
      );
      final app = open(source)..select({'dev_coil'});
      text = 'prior';
      await app.copySelectionToClipboard(cut: true);
      expect(text, 'prior');
      await app.copySelectionToClipboard();
      expect(
        SchematicFragment.decode(text).sheet.devices.single.id,
        'dev_coil',
      );
      await app.beginClipboardPaste();
      expect(app.pastePreview, isNull);
      app.duplicateSelection(multiple: (count: 2, step: const Vec2(200, 0)));
      expect(app.canUndo, isFalse);
      expect(app.project, same(source));
    },
  );

  test(
    'a whole sheet keeps its draft, frame and layers with fresh identities',
    () {
      final demo = DemoProject.create();
      final frame = demo.frameTemplates.single.copyWith(name: 'Custom');
      const profile = SheetProfile(
        id: 'draft',
        name: 'Draft',
        base: SheetType.multiLine,
        analysed: false,
      );
      final original = demo.pages.first.copyWith(
        number: '08',
        locked: true,
        profileId: profile.id,
        drawingLayers: const [
          DrawingLayer(id: 'notes', name: 'Notes', locked: true),
        ],
        graphics: [
          DrawingElement(
            id: 'caption',
            layerId: 'notes',
            kind: DrawingKind.text,
            position: const Vec2(480, 480),
            text: 'A',
            width: 40,
            height: 25,
          ),
        ],
      );
      final source = demo.copyWith(
        frameTemplates: [frame],
        sheetProfiles: [profile],
        pages: [original, ...demo.pages.skip(1)],
      );
      final snapshot = jsonEncode(source);
      final target = open(
        demo.copyWith(
          sheetProfiles: const [
            SheetProfile(
              id: 'draft',
              name: 'Draft',
              base: SheetType.multiLine,
              analysed: true,
            ),
          ],
          sections: const [SheetSection(id: 's', name: 'Section', number: '9')],
          pages: [
            demo.pages.first.copyWith(sectionId: 's', number: '9.01'),
            ...demo.pages.skip(1),
          ],
        ),
      );
      final before = target.project;
      expect(
        target.copySheetFrom(source, original.id),
        isTrue,
        reason: target.status,
      );
      final after = target.project;
      final page = target.sheet;
      expect(page, same(after.pages[1]));
      expect(page.number, '9.08');
      expect(page.name, original.name);
      expect(page.locked, isFalse);
      expect(page.id, isNot(original.id));
      expect(page.devices.single.id, isNot('dev_coil'));
      expect(page.wires.single.to.ownerId, page.devices.single.id);
      expect(page.wires.single.from.ownerId, page.continuations.first.id);
      expect(page.continuations.first.linkId, isNot('link_signal'));
      expect(page.graphics.single.id, isNot('caption'));
      expect(page.drawingLayer(page.graphics.single.layerId)!.locked, isTrue);
      expect(after.analyses(page), isFalse);
      expect(page.profileId, isNot(profile.id));
      expect(resolveSheetFrame(after, page)!.template.name, frame.name);
      expect(after.frameTemplates.first.name, isNot(frame.name));
      expect(target.componentFor(page.devices.single).designation, '-K2');
      expect(after.articles, hasLength(demo.articles.length));
      expect(target.status, contains('-K1 → -K2'));
      expect(target.undoHistory.single.label, l10n.sheetCopiedToProject);
      target.undo();
      expect(target.project.sameContent(before), isTrue);
      target.redo();
      expect(target.project.sameContent(after), isTrue);
      expect(jsonEncode(source), snapshot);
    },
  );

  test(
    'a contact sheet carries its subtitle source without demand and refuses cabinet layouts',
    () {
      final source = DemoProject.create();
      final target = open(
        EcadProject(
          id: 'p',
          name: 'Project',
          pages: [Sheet(id: 'first', name: 'First', number: '01')],
        ),
      );
      expect(target.copySheetFrom(source, 'sheet_mounting'), isFalse);
      expect(target.copySheetFrom(source, 'absent'), isFalse);
      expect(target.canUndo, isFalse);
      expect(
        target.copySheetFrom(source, 'sheet_contact'),
        isTrue,
        reason: target.status,
      );
      expect(target.project.components.single.auxiliaryOnly, isTrue);
      expect(target.sheet.devices.map((d) => d.componentId).toSet(), {
        target.project.components.single.id,
      });
      expect(target.project.components.single.articleId, isNull);
      expect(
        target.project.components.single.valueArticleId,
        target.project.articles.single.id,
      );
      expect(
        target.project.articles.single.specification,
        source.articles.first.specification,
      );
      expect(target.bom.articles, isEmpty);
    },
  );

  test(
    'a detached contact with no article fields carries no catalogue or purchasing demand',
    () async {
      final source = DemoProject.create();
      final app =
          open(
              source.copyWith(
                articles: [
                  source.articles.first.copyWith(specification: ''),
                  ...source.articles.skip(1),
                ],
              ),
            )
            ..setSheet('sheet_contact')
            ..select({'dev_contact'});
      final initial = app.bom.articles.length;
      await app.copySelectionToClipboard();
      final fragment = SchematicFragment.decode(text);
      expect(fragment.data.articles, isEmpty);
      expect(fragment.data.components.single.articleId, isNull);
      app.duplicateSelection(multiple: (count: 2, step: const Vec2(0, 120)));
      expect(app.selectedIds, hasLength(2), reason: app.status);
      final saved = EcadProject.fromJson(jsonDecode(jsonEncode(app.project)));
      final bom = buildBom(saved);
      expect(bom.articles, hasLength(initial));
      expect(
        bom.articles
            .singleWhere((a) => a.articleId == 'article_relay')
            .requiredTotal
            .knownBaseUnits,
        1,
      );
      final detached = saved.components.last;
      expect(detached.auxiliaryOnly, isTrue);
      expect(detached.articleId, isNull);
      final reports = saved.copyWith(
        pages: [
          ...saved.pages.where((p) => p.report == null),
          for (final kind in BomReportKind.values)
            Sheet(
              id: kind.name,
              name: kind.name,
              number: kind.name,
              type: SheetType.billOfMaterials,
              report: BomTableSpec(kind: kind),
            ),
        ],
      );
      for (final sheet in reports.pages.where((s) => s.report != null)) {
        for (final csv in [false, true]) {
          final rows = buildReport(reports, sheet, forCsv: csv).rows;
          expect(
            rows.expand((r) => r.componentIds),
            isNot(contains(detached.id)),
          );
        }
      }
      final ordinary = saved.copyWith(
        components: [
          ...saved.components.take(saved.components.length - 1),
          detached.copyWith(auxiliaryOnly: false),
        ],
      );
      expect(saved.sameContent(ordinary), isFalse);
      expect(buildBom(ordinary).articles.length, initial + 1);
      expect(
        app.saveComponent(detached.copyWith(articleId: 'article_relay')),
        isTrue,
      );
      expect(
        app.bom.articles
            .singleWhere((a) => a.articleId == 'article_relay')
            .requiredTotal
            .knownBaseUnits,
        2,
      );
    },
  );
}

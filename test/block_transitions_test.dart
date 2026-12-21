// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/services/assistant_service.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
import 'package:xml/xml.dart';

import 'linked_block_fixture.dart';

final _editorOnly = throwsA(
  isA<EcadException>().having((e) => e.code, 'code', 'block_editor_required'),
);

typedef _Field = (String, String);
typedef _State = ({String? local, String? parameter, String? printed});

Map<_Field, _State> _states(EcadProject project) {
  final fields = <_Field, _State>{};
  void add(BlockDefinition d, BlockInstance? b, [Sheet? sheet]) {
    final actual = <String, String>{
      if (sheet != null) ...{
        for (final g in sheet.graphics)
          if (g.kind == DrawingKind.text) g.id: g.text,
        for (final device in sheet.devices)
          device.componentId: project
              .componentById(device.componentId)!
              .description
              .trim()
              .replaceAll(RegExp(r'\s+'), ' '),
      },
    };
    final onPaper = {
      if (sheet != null) ...{
        for (final g in sheet.visibleGraphics(printing: true)) g.id,
        for (final device in sheet.devices)
          if ((actual[device.componentId] ?? '').trim().isNotEmpty)
            device.componentId,
      },
    };
    for (final k in d.textByKey.keys) {
      if (b != null) expect(b.textStates.containsKey(k), isTrue);
      final id = b?.ids[k];
      final exists = b == null || actual.containsKey(id);
      fields[(b?.id ?? d.variantId, k)] = (
        printed: onPaper.contains(id) ? actual[id] : null,
        local: b == null ? d.initialOverrides[k] : b.textStates[k],
        parameter: switch (exists ? d.templates[k] : null) {
          null => null,
          final t => jsonEncode([
            d.familyId,
            d.variantId,
            t.toJson(),
            for (final p in t.parameters) d.parameterTypes[p]!.name,
          ]),
        },
      );
    }
  }

  for (final d in project.latestBlocks.values) {
    add(d, null);
  }
  for (final s in project.pages) {
    for (final b in s.blocks) {
      add(project.blockRevision(b.revisionId), b, s);
    }
  }
  return fields;
}

List<BlockTextEffect> _transaction(
  ProjectEngine engine,
  void Function(BlockTextConfirmation?) action,
) {
  final before = engine.project;
  final undo = engine.undoHistory.length, redo = engine.redoHistory.length;
  final effects = <BlockTextEffect>[];
  try {
    action(null);
  } on EcadException catch (error) {
    expect(error.code, 'block_editor_required');
    expect(engine.project, same(before));
    expect(engine.undoHistory, hasLength(undo));
    expect(engine.redoHistory, hasLength(redo));
    action((effect) {
      expect(effect.project, same(before));
      expect(effect.revision, before.revision);
      effects.add(effect);
      return effect.confirm();
    });
    expect(effects, isNotEmpty);
  }
  final a = _states(before), b = _states(engine.project);
  final variant = {
    for (final p in [before, engine.project])
      for (final d in p.blockDefinitions) d.revisionId: d.variantId,
  };
  for (final id in {...a.keys, ...b.keys}) {
    final old = a[id], next = b[id];
    final matching = effects.where(
      (e) => (e.instanceId ?? variant[e.revisionId], e.key) == id,
    );
    final kinds = matching.map((e) => e.kind);
    if (old?.printed != next?.printed) {
      expect(
        matching.any(
          (e) =>
              e.previousRendered == old?.printed && e.rendered == next?.printed,
        ),
        isTrue,
        reason: '$id changed print',
      );
    }
    if (old?.local != next?.local) {
      expect(
        kinds,
        contains(
          next?.local == null
              ? BlockTextEffectKind.restore
              : BlockTextEffectKind.local,
        ),
        reason: '$id',
      );
    }
    if (old?.parameter != next?.parameter) {
      expect(kinds, contains(BlockTextEffectKind.binding), reason: '$id');
    }
  }
  final files = ProjectPersistence();
  final reopened = files.decode(files.encode(engine.project));
  for (final definition in engine.project.blockDefinitions) {
    final package = BlockDefinition.decode(definition.encode());
    expect(package.same(definition.portable), isTrue);
  }
  expect(reopened.sameContent(engine.project), isTrue);
  requireValidProject(reopened);
  return effects;
}

List<BlockTextEffect> _apply(ProjectEngine e, List<EcadCommand> commands) {
  final revision = e.project.revision;
  return _transaction(
    e,
    (confirm) => e.execute(
      commands,
      expectedRevision: revision,
      confirmBlockText: confirm,
    ),
  );
}

List<EcadCommand> _batch(List<EcadCommand> commands) => [
  for (final c in commands) EcadCommand.fromJson(jsonDecode(jsonEncode(c))),
];

BlockDefinition _capture(EcadProject source) {
  final page = source.pages.single;
  final captured = BlockDefinition.capture(
    source,
    page,
    {page.devices.single.id, page.graphics.single.id},
    name: 'Captured',
    variant: 'B',
  );
  return BlockDefinition.decode(captured.encode());
}

Future<void> _print(EcadProject source) async {
  final captured = _capture(source);
  final target = ProjectEngine(
    emptyBlockProject().copyWith(
      blockDefinitions: [captured],
      description: source.description,
      documentLanguage: source.documentLanguage,
    ),
  );
  _apply(target, [
    InsertBlock(
      's',
      captured.revisionId,
      SymbolTransform(origin: captured.source.anchor),
    ),
  ]);
  final exporter = ProjectExportService();
  String svg(EcadProject project) => exporter
      .svg(project)
      .replaceAll(
        'data-device="${project.pages.single.devices.single.id}"',
        'data-device="member"',
      )
      .replaceAll(RegExp('data-graphic="[^"]+"'), 'data-graphic="label"');
  expect(svg(target.project) == svg(source), isTrue, reason: 'Full SVG');
  Future<List<String>> streams(EcadProject project) async {
    final raw = latin1.decode(await exporter.pdf(project));
    // Destination IDs can shift cross-reference offsets without changing print.
    final xref = RegExp(r'/Type\s*/XRef\b').firstMatch(raw);
    final content = raw.substring(0, xref?.start);
    final result =
        RegExp(
          r'stream\r?\n([\s\S]*?)\r?\nendstream',
        ).allMatches(content).map((m) => m[1]!).toList();
    expect(result, isNotEmpty);
    return result;
  }

  // The web test runner serves no application font bundle.
  if (!kIsWeb) {
    final before = await streams(source), after = await streams(target.project);
    expect(after.length, before.length);
    for (final (i, data) in before.indexed) {
      expect(after[i] == data, isTrue, reason: 'PDF stream $i');
    }
  }
  final original = source.pages.single.blocks.single;
  final copy = target.project.pages.single.blocks.single;
  for (final key in original.textStates.keys) {
    expect(copy.textStates[original.ids[key]], original.textStates[key]);
  }
  if (captured.parameters.isNotEmpty) {
    _apply(target, [
      UpdateBlock([copy.id], values: {'V': '2.5'}),
    ]);
    final fields = BlockDefinition.textFields(target.project);
    for (final e in original.textStates.entries) {
      final key = original.ids[e.key]!;
      final expected =
          e.value ??
          captured.templates[key]?.render(
            {'V': '2.5'},
            source.documentLanguage,
            {'V'},
          ) ??
          captured.textByKey[key];
      expect(fields[copy.ids[key]], expected);
    }
  }
}

void _roundTrip(EcadProject home) {
  SchematicFragment fragment(EcadProject project) {
    final s = project.pages.single;
    return SchematicFragment.decode(
      SchematicFragment.capture(
        project: project,
        sheet: s,
        selectedIds: {s.devices.single.id, s.graphics.single.id},
        sessionId: 'session',
        instanceId: 'app',
        generation: 0,
      ).encode(),
    );
  }

  void paste(ProjectEngine receiver, SchematicFragment clip, double x) {
    final target = receiver.project;
    final copy = clip.prepare(
      project: target,
      target: target.pages.single,
      sessionId: 'other',
      instanceId: 'app',
      generation: 0,
    );
    _apply(receiver, copy.commandsAt(Vec2(x, 300)));
  }

  final away = ProjectEngine(emptyBlockProject().copyWith(id: 'away'));
  paste(away, fragment(home), 200);
  final back = fragment(away.project);
  final receiver = ProjectEngine(home);
  for (final x in [500.0, 800.0]) {
    paste(receiver, back, x);
    expect(receiver.project.blockDefinitions, home.blockDefinitions);
    final original = home.pages.single.blocks.single;
    final clone = receiver.project.pages.single.blocks.last;
    expect(clone.revisionId, original.revisionId);
    expect(clone.textStates, original.textStates);
    expect(clone.renderLanguages, original.renderLanguages);
    expect(
      clone.ids.values.toSet().intersection(original.ids.values.toSet()),
      isEmpty,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) setUpAll(ExportFonts.load);

  test('absent and returning labels keep their intent but change print', () {
    for (final bound in [true, false]) {
      for (final local in [null, 'Private label', '']) {
        final engine = placedTextBlock(bound: bound);
        if (local != null) {
          _apply(engine, [
            UpdateGraphic(
              's',
              engine.project.pages.single.graphics.single.copyWith(text: local),
            ),
          ]);
        }
        final original = engine.project;
        final page = original.pages.single, label = page.graphics.single;
        final instance = page.blocks.single;
        final removed = _apply(
          engine,
          _batch([
            DeleteGraphics('s', {label.id}),
          ]),
        );
        expect(removed.single.instanceId, instance.id);
        expect(removed.single.memberId, label.id);
        expect(removed.single.previousRendered, label.text);
        expect(removed.single.rendered, isNull);
        expect(
          engine.project.pages.single.blocks.single.textStates,
          instance.textStates,
        );
        final refresh = ProjectEngine(engine.project);
        final effects = _apply(refresh, [
          UpdateBlock([instance.id]),
        ]);
        expect(effects, isEmpty);
        expect(refresh.project.pages.single.graphics, isEmpty);
        final replacement = ProjectEngine(engine.project);
        final readded = _apply(
          replacement,
          _batch([
            AddGraphics('s', [label.copyWith(text: 'Replacement text')]),
          ]),
        );
        final edit = readded.singleWhere(
          (e) => e.kind == BlockTextEffectKind.local,
        );
        expect(edit.previousRendered, isNull);
        expect(edit.rendered, 'Replacement text');
        expect(
          replacement.project.pages.single.blocks.single.textStates['label'],
          'Replacement text',
        );
        _transaction(
          replacement,
          (confirm) => replacement.undo(confirmBlockText: confirm),
        );
        expect(replacement.project.sameContent(engine.project), isTrue);
        _transaction(
          replacement,
          (confirm) => replacement.redo(confirmBlockText: confirm),
        );
        expect(
          replacement.project.pages.single.graphics.single.text,
          'Replacement text',
        );
        final returned = _apply(
          engine,
          _batch([
            AddGraphics('s', [label]),
          ]),
        );
        expect(returned.single.previousRendered, isNull);
        expect(returned.single.rendered, label.text);
        expect(engine.project.sameContent(original), isTrue);
      }
    }
  });

  test(
    'a print layer can hide and reveal a field without dropping its binding',
    () {
      final engine = placedTextBlock();
      final page = engine.project.pages.single;
      final label = page.graphics.single.copyWith(layerId: 'notes');
      final exporter = ProjectExportService();
      for (final (visible, printable) in [
        (true, false),
        (true, true),
        (false, true),
      ]) {
        final effects = _apply(
          engine,
          _batch([
            UpdateSheet(
              page.copyWith(
                graphics: [label],
                drawingLayers: [
                  DrawingLayer(
                    id: 'notes',
                    name: 'Notes',
                    visible: visible,
                    printable: printable,
                  ),
                ],
              ),
            ),
          ]),
        );
        final shown = visible && printable;
        expect(effects.single.kind, BlockTextEffectKind.output);
        expect(effects.single.rendered, shown ? label.text : null);
        final svg = XmlDocument.parse(exporter.svg(engine.project));
        final labels = svg
            .findAllElements('g')
            .where((g) => g.getAttribute('data-graphic') == label.id);
        expect(
          labels.map((g) => g.findAllElements('text').single.innerText),
          shown ? [label.text] : isEmpty,
        );
      }
    },
  );

  test('captured text stays readable at the parameter and print limits', () {
    for (final (count, local) in [(8, null), (9, 'Local label'), (9, '')]) {
      final base = longLabelLibrary(count, local: local);
      final engine = ProjectEngine(base);
      _apply(engine, [
        InsertBlock(
          's',
          base.blockDefinitions.single.revisionId,
          const SymbolTransform(origin: Vec2(200, 200)),
        ),
      ]);
      final label = engine.project.pages.single.graphics.single;
      expect(
        label.text == (local ?? 'ě' * ProjectLimits.maxDrawingText),
        isTrue,
      );
      _apply(engine, [const SetDocumentLanguage('en')]);
      final capture = _capture(engine.project);
      final rendering = capture.initialRenderings[label.id]!;
      expect(rendering.language, 'cs');
      expect(
        rendering.text?.length,
        local == null ? ProjectLimits.maxDrawingText : null,
      );
      expect(capture.initialOverrides[label.id], local);
      expect(rendering.toJson().containsKey('text'), local == null);
      _apply(engine, [DefineBlock(capture)]);
      _apply(engine, [
        InsertBlock(
          's',
          capture.revisionId,
          const SymbolTransform(origin: Vec2(620, 200)),
        ),
      ]);
      final page = engine.project.pages.single;
      expect(page.graphics.last.text == label.text, isTrue);
      if (local != null) {
        final before = engine.project;
        expect(
          () => engine.execute([
            UpdateBlock([page.blocks.last.id], restoreText: {label.id}),
          ], confirmBlockText: (e) => e.confirm()),
          throwsA(isA<EcadException>()),
        );
        expect(engine.project, same(before));
        _apply(engine, [
          UpdateBlock(
            [page.blocks.last.id],
            values: {'V': 'x'},
            restoreText: {label.id},
          ),
        ]);
        expect(engine.project.pages.single.graphics.last.text, 'x' * count);
      }
    }
  });

  test('model and decoder reject the same invalid field data', () {
    final engine = placedTextBlock();
    final block = engine.project.pages.single.blocks.single;
    final d = engine.project.blockDefinitions.single;
    final invalid = throwsA(isA<EcadException>());
    for (final text in ['x' * (ProjectLimits.maxDrawingText + 1), 'ab\x00c']) {
      expect(() => BlockRendering('cs', text), invalid);
      expect(
        () => BlockRendering.fromJson({'language': 'cs', 'text': text}),
        invalid,
      );
      expect(() => d.revise(initialOverrides: {'label': text}), invalid);
      expect(
        () => BlockDefinition.fromJson({
          ...d.toJson(),
          'initialOverrides': {'label': text},
        }),
        invalid,
      );
      final states = {...block.textStates, 'label': text};
      expect(() => block.copyWith(textStates: states), invalid);
      expect(
        () => BlockInstance.fromJson({...block.toJson(), 'textStates': states}),
        invalid,
      );
    }
    expect(() => BlockRendering('other', 'Text'), invalid);
    expect(() => block.copyWith(values: {'V': '1' * 8193}), invalid);
    expect(() => d.revise(initialOverrides: {'coil': 'a' * 8193}), invalid);
  });

  test(
    'an equal rendering never changes local state or grants a restoration',
    () async {
      final engine = placedTextBlock();
      final source = engine.project;
      final page = source.pages.single, member = source.components.single;
      final b = page.blocks.single;
      _apply(engine, [
        UpdateComponent(member.copyWith(description: 'Pump 48 V')),
        UpdateGraphic('s', page.graphics.single.copyWith(text: 'Voltage [48]')),
      ]);
      for (final v in ['48', '63', '48']) {
        final result = _apply(engine, [
          UpdateBlock([b.id], values: {'V': v}),
        ]);
        expect(result, isEmpty);
        expect(engine.project.components.single.description, 'Pump 48 V');
        expect(
          engine.project.pages.single.graphics.single.text,
          'Voltage [48]',
        );
      }
      final local = engine.project;
      final revision = local.revision;
      final restore = UpdateBlock([b.id], restoreText: {'coil', 'label'});
      final review = await prepareBlockUpdate(
        local,
        restore,
        (a, b) => b.revision,
      );
      expect(review.changes, revision + 1);
      expect(
        review.effects.map((e) => e.key),
        unorderedEquals(['coil', 'label']),
      );
      for (final effect in review.effects) {
        expect(effect.kind, BlockTextEffectKind.restore);
        expect(effect.instanceId, b.id);
        expect(effect.project, same(local));
      }
      expect(() => engine.execute(review.commands), _editorOnly);
      expect(
        () => engine.execute(
          review.commands,
          confirmBlockText: (_) => review.effects.first.confirm(),
        ),
        throwsA(same(staleBlock)),
      );
      expect(engine.project, same(local));
      _apply(engine, review.commands);
      expect(local.sameContent(engine.project), isFalse);
      expect(engine.project.pages.single.blocks.single.textStates, {
        'coil': null,
        'label': null,
      });
      _transaction(engine, (confirm) => engine.undo(confirmBlockText: confirm));
      expect(engine.project.sameContent(local), isTrue);
      _transaction(engine, (confirm) => engine.redo(confirmBlockText: confirm));
      _apply(engine, [
        UpdateBlock([b.id], values: {'V': '63'}),
      ]);
      expect(engine.project.components.single.description, 'Pump 63 V');
      expect(engine.project.pages.single.graphics.single.text, 'Voltage [63]');
      final captured = _capture(local);
      final next = captured.revise(initialOverrides: {});
      final library = ProjectEngine(
        emptyBlockProject().copyWith(blockDefinitions: [captured]),
      );
      final effects = _apply(
        library,
        _batch([DefineBlock(next, basedOn: captured.revisionId)]),
      );
      expect(
        effects.where((e) => e.kind == BlockTextEffectKind.restore),
        hasLength(2),
      );
    },
  );

  test(
    'a change of document language preserves the original print and override intent',
    () async {
      for (final language in ['cs', 'en']) {
        final engine = placedTextBlock(value: '1.25', language: language);
        final next = language == 'cs' ? 'en' : 'cs';
        final label = engine.project.pages.single.graphics.single;
        _apply(engine, [SetDocumentLanguage(next)]);
        _apply(engine, [
          UpdateGraphic(
            's',
            label.copyWith(
              text: 'Voltage [${Languages.decimal('1.25', next)}]',
            ),
          ),
        ]);
        final d = _capture(engine.project);
        final component = engine.project.components.single;
        expect(d.initialOverrides.keys, [label.id]);
        expect(d.initialRenderings[component.id]!.language, language);
        expect(d.initialRenderings[component.id]!.text, component.description);
        await _print(engine.project);
      }
    },
  );

  test(
    'revision switches are reviewed per instance even for unchanged print',
    () async {
      for (final bound in [false, true]) {
        final base = textBlockProject();
        final template = base.blockDefinitions.single;
        const values = {'V': '12'};
        final literal = template.render(values, 'en');
        final old =
            bound ? template : template.revise(source: literal, templates: {});
        final e = ProjectEngine(base.copyWith(blockDefinitions: [old]));
        _apply(e, [
          InsertBlock(
            's',
            old.revisionId,
            SymbolTransform(origin: literal.anchor),
            values: values,
          ),
        ]);
        final next = old.revise(
          source: bound ? literal : template.source,
          templates: bound ? {} : textBindings(),
        );
        _apply(e, [DefineBlock(next, basedOn: old.revisionId)]);
        final source = e.project;
        final b = source.pages.single.blocks.single;
        final action = {'op': 'update_block', 'instanceId': b.id};
        expect(
          () => ProjectReadTools(source).call('preview_actions', {
            'sheetId': 's',
            'baseRevision': source.revision,
            'actions': [action],
          }),
          _editorOnly,
        );
        final proposal = AssistantService().fromActions(
          [action],
          project: source,
          sheetId: 's',
        );
        expect(proposal.commands, isEmpty);
        expect(proposal.code, 'block_editor_required');
        final change = UpdateBlock([b.id]);
        expect(() => e.execute(_batch([change])), _editorOnly);
        final review = await prepareBlockUpdate(
          source,
          change,
          (a, b) => b.revision,
        );
        expect(
          review.effects.map((v) => v.key),
          unorderedEquals(['coil', 'label']),
        );
        expect(() => review.effects.clear(), throwsUnsupportedError);
        expect(() => e.execute(review.commands), _editorOnly);
        final effects = _apply(e, review.commands);
        for (final v in effects) {
          expect(v.kind, BlockTextEffectKind.binding);
          expect(v.instanceId, b.id);
          expect(v.previousRevisionId, old.revisionId);
          expect(v.revisionId, next.revisionId);
          expect(v.memberId, b.ids[v.key]);
        }
        final updated = e.project;
        expect(
          BlockDefinition.textFields(updated),
          BlockDefinition.textFields(source),
        );
        _transaction(
          e,
          (confirm) => e.undoSteps(
            2,
            confirmBlockText: confirm,
            expectedRevision: updated.revision,
          ),
        );
        expect(e.project.blockDefinitions.single.revisionId, old.revisionId);
        _transaction(
          e,
          (confirm) => e.redoSteps(
            2,
            confirmBlockText: confirm,
            expectedRevision: e.project.revision,
          ),
        );
        expect(e.project.sameContent(updated), isTrue);
      }
    },
  );

  test(
    'an unrelated literal with the same wording does not publish an override',
    () {
      final engine = placedTextBlock();
      final p = engine.project;
      const common = 'Normally closed';
      _apply(engine, [
        UpdateComponent(p.components.single.copyWith(description: common)),
      ]);
      final d = p.blockDefinitions.single;
      final independent = d.revise(
        familyId: 'other',
        variantId: 'new',
        name: 'Separate',
        templates: {},
        parameters: [],
        source: BlockDefinition.withText(d.source, {
          'coil': BlockTextTemplate([common], []),
        }),
      );
      final effects = _apply(engine, _batch([DefineBlock(independent)]));
      expect(effects, isEmpty);
      expect(engine.project.blockDefinitions, hasLength(2));
    },
  );

  test('only a captured or saved local field can publish its own text', () {
    final engine = placedTextBlock(bound: false);
    final d = engine.project.blockDefinitions.single;
    _apply(engine, [
      InsertBlock(
        's',
        d.revisionId,
        const SymbolTransform(origin: Vec2(600, 200)),
      ),
    ]);
    final instances = engine.project.pages.single.blocks;
    _apply(engine, [
      for (final (i, b) in instances.indexed)
        UpdateComponent(
          engine.project
              .componentById(b.ids['coil']!)!
              .copyWith(description: 'Private $i'),
        ),
    ]);
    final source = engine.project, page = source.pages.single;
    for (final value in ['New library default', 'Private 0', 'Private 1']) {
      final next = d.revise(
        source: BlockDefinition.withText(d.source, {
          'coil': BlockTextTemplate([value], []),
        }),
      );
      final fresh = ProjectEngine(source);
      final effects = _apply(
        fresh,
        _batch([DefineBlock(next, basedOn: d.revisionId)]),
      );
      expect(effects, isEmpty);
      expect(fresh.project.latestBlocks[d.variantId]!.textByKey['coil'], value);
      for (final (i, b) in fresh.project.pages.single.blocks.indexed) {
        expect(b.revisionId, d.revisionId);
        expect(b.textStates['coil'], 'Private $i');
        expect(
          fresh.project.componentById(b.ids['coil']!)!.description,
          'Private $i',
        );
      }
    }

    for (final (i, b) in page.blocks.indexed) {
      final capture = BlockDefinition.capture(
        source,
        page,
        {b.ids['pin']!},
        name: 'Selection',
        variant: 'Copy',
      );
      final package = BlockDefinition.decode(capture.encode());
      final copy = package.revise(
        revisionId: package.revisionId,
        textOrigins: {},
      );
      final stored = source.copyWith(blockDefinitions: [d, package]);
      expect(
        stored.sameContent(stored.copyWith(blockDefinitions: [d, copy])),
        isFalse,
      );
      final save = SaveBlock('s', b.id);
      for (final commands in [
        [DefineBlock(package)],
        [save],
        [expandBlock(source, save).first],
      ]) {
        final effects = _apply(ProjectEngine(source), _batch(commands));
        final published =
            effects.where((e) => e.kind == BlockTextEffectKind.publish).single;
        expect(published.key, 'coil');
        expect(published.instanceId, b.id);
        expect(published.sheetId, page.id);
        expect(published.memberId, b.ids['coil']);
        expect(published.previousRevisionId, b.revisionId);
        expect(published.before, 'Private $i');
        expect(published.after, 'Private $i');
      }
      final changed = ProjectEngine(source);
      _apply(changed, [
        UpdateComponent(
          source
              .componentById(b.ids['coil']!)!
              .copyWith(description: 'Changed'),
        ),
      ]);
      for (final other in [source.copyWith(id: 'another'), changed.project]) {
        final effects = _apply(ProjectEngine(other), [DefineBlock(package)]);
        expect(effects.map((e) => e.kind), contains(BlockTextEffectKind.local));
        expect(
          effects.map((e) => e.kind),
          isNot(contains(BlockTextEffectKind.publish)),
        );
      }
    }
  });

  test('keeping a binding never publishes the local drawing text', () {
    final engine = placedTextBlock();
    final label = engine.project.pages.single.graphics.single;
    _apply(engine, [
      UpdateGraphic('s', label.copyWith(text: 'Local drawing text')),
    ]);
    final project = engine.project;
    final page = project.pages.single;
    final b = page.blocks.single;
    final save = SaveBlock('s', b.id);
    try {
      expandBlock(project, save);
      fail('A local label needs a decision');
    } on BlockTextConflict catch (conflict) {
      final kept = _apply(ProjectEngine(project), [
        save.confirm(conflict.keep()),
      ]);
      expect(
        kept.map((e) => e.kind),
        isNot(contains(BlockTextEffectKind.publish)),
      );
      final fixed = expandBlock(project, save.confirm(conflict.fixed()));
      final captured = BlockDefinition.capture(
        project,
        page,
        {label.id},
        name: 'Label',
        variant: 'Copy',
        templates: {},
      );
      expect(captured.initialOverrides, isEmpty);
      final raw = captured.toJson();
      final origin = captured.textOrigins[label.id]!.toJson();
      for (final invalid in [
        {'memberId': 'other'},
        {'key': ''},
      ]) {
        expect(
          () => BlockDefinition.fromJson({
            ...raw,
            'textOrigins': {
              label.id: {...origin, ...invalid},
            },
          }),
          throwsA(isA<EcadException>()),
        );
      }
      for (final command in [fixed.first, DefineBlock(captured)]) {
        final effects = _apply(ProjectEngine(project), _batch([command]));
        final published =
            effects.where((e) => e.kind == BlockTextEffectKind.publish).single;
        expect(published.key, 'label');
        expect(published.instanceId, b.id);
        expect(published.memberId, label.id);
        expect(published.after, 'Local drawing text');
      }
    }
  });

  test('assistant history cannot confirm an editor field change', () async {
    final app = EditorController(
      initialProject: placedTextBlock().project,
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    final initial = app.project;
    expect(
      app.saveComponent(
        initial.components.single.copyWith(description: 'Local'),
      ),
      isTrue,
    );
    final changed = app.project;
    await app.sendPrompt('undo');
    expect(app.project, same(changed));
    expect(app.canUndo, isTrue);
    app.undo();
    expect(app.project.sameContent(initial), isTrue);
    final undone = app.project;
    await app.sendPrompt('redo');
    expect(app.project, same(undone));
    expect(app.canRedo, isTrue);
    app.redo();
    expect(app.project.sameContent(changed), isTrue);
  });

  test(
    'random editor, command, history and transfer sequences account for every field change',
    () async {
      const values = ['48', '1.25', '63', '2.5', '12'];
      const strings = [
        '',
        r'${V}',
        'Pump 48 V',
        'Voltage [1.25]',
        'Voltage [1,25]',
        'Čerpadlo Ω\n24 V',
      ];
      for (var seed = 0; seed < 8; seed++) {
        final random = Random(seed);
        final engine = placedTextBlock(
          language: seed.isEven ? 'cs' : 'en',
          value: '1.25',
        );
        final order = [
          for (var round = 0; round < 2; round++)
            ...(List.generate(13, (i) => i)..shuffle(random)),
        ];
        for (final op in order) {
          final p = engine.project;
          final page = p.pages.single, b = page.blocks.single;
          final label = page.graphics.single, component = p.components.single;
          final key = random.nextBool() ? 'coil' : 'label';
          final text = strings[random.nextInt(strings.length)];
          final value = values[random.nextInt(values.length)];
          switch (op) {
            case 0:
            case 1:
              final edit =
                  key == 'coil'
                      ? UpdateComponent(component.copyWith(description: text))
                      : UpdateGraphic(page.id, label.copyWith(text: text));
              final app = EditorController(
                initialProject: p,
                autosaveEnabled: false,
              );
              try {
                expect(
                  key == 'coil'
                      ? app.saveComponent((edit as UpdateComponent).component)
                      : app.updateGraphic((edit as UpdateGraphic).graphic),
                  isTrue,
                );
                _apply(engine, [edit]);
                expect(engine.project.sameContent(app.project), isTrue);
              } finally {
                app.dispose();
              }
            case 2:
              _apply(
                engine,
                _batch([
                  SetProjectDescription('batch-$seed-$text'),
                  UpdateComponent(component.copyWith(description: text)),
                  UpdateGraphics(page.id, [label.copyWith(text: text)]),
                ]),
              );
            case 3:
              _apply(engine, [
                SetDocumentLanguage(p.documentLanguage == 'en' ? 'cs' : 'en'),
              ]);
            case 4:
              final d = p.latestBlocks.values.single;
              final next = d.revise(
                templates: {...d.templates}..[key] = textBindings()[key]!,
              );
              final revision =
                  d.templates.containsKey(key)
                      ? d.revise(templates: {...d.templates}..remove(key))
                      : next;
              _apply(
                engine,
                _batch([DefineBlock(revision, basedOn: d.revisionId)]),
              );
            case 5:
            case 6:
              final command = UpdateBlock([b.id], values: {'V': value});
              final action = {
                'op': 'update_block',
                'instanceId': b.id,
                'values': {'V': value},
              };
              final effects = _apply(engine, _batch([command]));
              Object? proposal() =>
                  ProjectReadTools(p).call('preview_actions', {
                    'baseRevision': p.revision,
                    'sheetId': page.id,
                    'actions': [action],
                  });
              if (effects.isEmpty) {
                expect((proposal() as Map)['valid'], isTrue);
              } else {
                expect(proposal, _editorOnly);
              }
              for (final e in b.textStates.entries) {
                expect(
                  engine.project.pages.single.blocks.single.textStates[e.key],
                  e.value,
                );
              }
            case 7:
              if (b.textStates[key] != null) {
                _apply(
                  engine,
                  _batch([
                    UpdateBlock([b.id], restoreText: {key}),
                  ]),
                );
              }
            case 8:
              if (engine.canUndo) {
                _transaction(
                  engine,
                  (confirm) => engine.undo(confirmBlockText: confirm),
                );
                if (random.nextBool()) {
                  _transaction(
                    engine,
                    (confirm) => engine.redo(confirmBlockText: confirm),
                  );
                  expect(engine.project.sameContent(p), isTrue);
                }
              }
            case 9:
              await _print(p);
            case 10:
              _roundTrip(p);
            case 11:
            case 12:
              final delete =
                  op == 11
                      ? DeleteGraphics(page.id, {label.id})
                      : DeleteDevices(page.id, {page.devices.single.id});
              _apply(
                engine,
                _batch([SetProjectDescription('delete-$seed'), delete]),
              );
              final deleted = engine.project;
              _transaction(
                engine,
                (confirm) => engine.undo(confirmBlockText: confirm),
              );
              expect(engine.project.sameContent(p), isTrue);
              _transaction(
                engine,
                (confirm) => engine.redo(confirmBlockText: confirm),
              );
              expect(engine.project.sameContent(deleted), isTrue);
              _transaction(
                engine,
                (confirm) => engine.undo(confirmBlockText: confirm),
              );
              expect(engine.project.sameContent(p), isTrue);
          }
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

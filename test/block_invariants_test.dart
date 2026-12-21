// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/assistant_service.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';

import 'linked_block_fixture.dart';

const _valid = {
  '12.0': '12',
  '12,000': '12',
  '0e-325': '0',
  '-0.0': '0',
  '+1.250e-3': '0.00125',
  '1,25e-3': '0.00125',
  '.000001': '0.000001',
  '-0,000000120': '-1.2e-7',
  '0000050e-325': '5e-324',
  '1.234567890123456789123456789e-200': '1.234567890123456789123456789e-200',
  '9007199254740990.000': '9007199254740990',
  '-9007199254740989,99999999999999999999':
      '-9007199254740989.99999999999999999999',
};
const _invalid = [
  '1,25e-325',
  '-1.25e-325',
  '4.999999999999999e-324',
  '1e-100000000000',
  '9007199254740990.00000000001',
  '-9007199254740991',
  '1e309',
  'NaN',
  'Infinity',
  '1,0.5',
  '1e',
  '.',
];

Map<String, Object?> _content(EcadProject project) =>
    project.toJson()..remove('revision');

BlockTextApproval _approve(BlockTextEffect effect) => effect.confirm();

void _step(ProjectEngine engine, List<EcadCommand> commands) {
  final before = _content(engine.project);
  final revision = engine.project.revision;
  engine.execute(
    commands,
    expectedRevision: revision,
    confirmBlockText: (effect) => effect.confirm(),
  );
  final after = _content(engine.project);
  if (engine.project.revision == revision) {
    expect(after, before);
    return;
  }
  engine.undo(confirmBlockText: _approve);
  expect(_content(engine.project), before);
  engine.redo(confirmBlockText: _approve);
  expect(_content(engine.project), after);
  expect(engine.project.revision, revision + 3);
}

final _editorOnly = throwsA(
  isA<EcadException>().having((e) => e.code, 'code', 'block_editor_required'),
);

void _denied(EcadProject project, List<EcadCommand> commands) {
  for (final batch in [
    commands,
    [for (final c in commands) EcadCommand.fromJson(jsonDecode(jsonEncode(c)))],
  ]) {
    final e = ProjectEngine(project);
    expect(
      () => e.execute(batch, expectedRevision: project.revision),
      _editorOnly,
      reason: batch.map((c) => c.runtimeType).join(', '),
    );
    expect(e.project, same(project));
    expect(e.canUndo, isFalse);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'generated command batches cannot grant field approvals to themselves',
    () {
      final assistant = AssistantService();
      for (final value in [r'Local ${V}', '', 'Pump 12e-3 V']) {
        final library = blockLibrary();
        final original = library.blockDefinitions.single;
        final data = original.source;
        final text = DrawingElement(
          id: 'label',
          kind: DrawingKind.text,
          text: r'Code ${V}',
          width: 120,
          height: 20,
          position: const Vec2(300, 240),
        );
        final d = original.revise(
          source: SchematicSelection(
            data.data.copyWith(
              pages: [
                data.sheet.copyWith(graphics: [text]),
              ],
            ),
            data.anchor,
          ),
          templates: {
            ...original.templates,
            'label': BlockTextTemplate(['Code ', ''], ['V']),
          },
        );
        final base = library.copyWith(blockDefinitions: [d]);
        final insert = InsertBlock(
          's',
          d.revisionId,
          const SymbolTransform(origin: Vec2(200, 200)),
        );
        final engine = ProjectEngine(base)
          ..execute([insert], confirmBlockText: _approve);
        final source = engine.project, page = source.pages.single;
        final b = page.blocks.single, component = source.components.single;
        final label = page.graphics.single.copyWith(text: value);
        final edited = component.copyWith(description: value);
        final graphic = UpdateGraphic('s', label);
        final description = UpdateComponent(edited);
        final changed = page.copyWith(graphics: [label]);
        final edit = [description, graphic];
        final instance = b.copyWith(values: {...b.values, 'V': '48'});
        for (final commands in <List<EcadCommand>>[
          [description],
          [graphic],
          [
            UpdateGraphics('s', [label]),
          ],
          [UpdateSheet(changed)],
          [DetachBlock('s', b.id), LinkBlock('s', instance)],
          [
            UpdateSheet(page.copyWith(blocks: [instance])),
          ],
          [DetachBlock('s', b.id), ...edit, LinkBlock('s', b)],
          [
            DeleteGraphics('s', {label.id}),
            AddGraphics('s', [label]),
          ],
          [SetProjectDescription(value), ...edit],
        ]) {
          _denied(source, commands);
        }
        final approvals = <BlockTextApproval>[];
        engine.execute(
          edit,
          confirmBlockText: (effect) {
            expect(effect.project, same(source));
            expect(effect.revision, source.revision);
            expect(effect.instanceId, b.id);
            expect(effect.sheetId, page.id);
            expect(effect.memberId, b.ids[effect.key]);
            expect(effect.kind, BlockTextEffectKind.local);
            expect(effect.after, value);
            approvals.add(effect.confirm());
            return approvals.last;
          },
        );
        expect(approvals, hasLength(2));
        for (final project in [
          source,
          source.copyWith(id: 'another'),
          source.copyWith(revision: 90),
        ]) {
          final replay = ProjectEngine(project);
          expect(
            () =>
                replay.execute(edit, confirmBlockText: (_) => approvals.first),
            throwsA(same(staleBlock)),
          );
          expect(replay.project, same(project));
        }
        final local = engine.project;
        final template = SheetTemplates.capture(
          local,
          local.pages.single,
          'Local',
        );
        _denied(emptyBlockProject(), [AddSheetTemplate(template)]);
        _denied(local, [AddSheetTemplate(template)]);
        final foreign = emptyBlockProject().copyWith(
          blockDefinitions: [d],
          customSymbols: source.customSymbols,
          articles: source.articles,
        );
        _denied(foreign, [
          AddSheet(
            changed.copyWith(id: 'second', number: '2'),
            components: [edited],
          ),
        ]);
        final captured = BlockDefinition.capture(
          local,
          local.pages.single,
          {page.devices.single.id, label.id},
          name: 'Other',
          variant: 'Copy',
        );
        final package = BlockDefinition.decode(captured.encode());
        _denied(local, [DefineBlock(package)]);
        final target = library.copyWith(blockDefinitions: [package]);
        final place = InsertBlock(
          's',
          package.revisionId,
          const SymbolTransform(origin: Vec2(200, 200)),
        );
        _denied(target, [place]);
        _denied(target, expandBlock(target, place));
        final action = {
          'op': 'insert_block',
          'revisionId': package.revisionId,
          'x': 200,
          'y': 200,
        };
        expect(
          () => ProjectReadTools(target).call('preview_actions', {
            'baseRevision': target.revision,
            'sheetId': 's',
            'actions': [action],
          }),
          _editorOnly,
        );
        final proposal = assistant.fromActions(
          [action],
          project: target,
          sheetId: 's',
        );
        expect(proposal.commands, isEmpty);
        expect(proposal.code, 'block_editor_required');
        final literal = d.revise(templates: const {});
        final unbound = library.copyWith(blockDefinitions: [literal]);
        _denied(unbound, [DefineBlock(d, basedOn: literal.revisionId)]);
        _denied(unbound, [DeleteBlock(literal.variantId), DefineBlock(d)]);
        _denied(unbound, [
          DefineBlock(d, basedOn: literal.revisionId, historical: true),
        ]);
        final published = d.revise(
          source: BlockDefinition.withText(d.source, {
            'label': BlockTextTemplate([value], []),
          }),
          templates: {'coil': d.templates['coil']!},
        );
        _denied(local, [DefineBlock(published, basedOn: d.revisionId)]);
        _denied(local, [
          DetachBlock('s', b.id),
          DefineBlock(published, basedOn: d.revisionId),
        ]);
      }
    },
  );

  test(
    'unbound local text stays literal through capture and needs approval to publish',
    () {
      final library = blockLibrary();
      final d = library.blockDefinitions.single.revise(templates: const {});
      final placed = ProjectEngine(library.copyWith(blockDefinitions: [d]))
        ..execute([
          InsertBlock(
            's',
            d.revisionId,
            const SymbolTransform(origin: Vec2(200, 200)),
          ),
        ], confirmBlockText: _approve);
      final source = placed.project;
      final id = source.pages.single.blocks.single.id;
      final component = source.components.single;
      const text = r'Local ${V}';
      final edit = UpdateComponent(component.copyWith(description: text));
      _denied(source, [edit]);
      _step(placed, [edit]);
      final project = placed.project;
      final page = project.pages.single;
      final capture = BlockDefinition.capture(
        project,
        page,
        {page.devices.single.id},
        name: 'Local',
        variant: 'Copy',
      );
      expect(capture.templates, isEmpty);
      expect(capture.initialOverrides, {component.id: text});
      expect(capture.render({}, 'en').data.components.single.description, text);
      expect(
        capture
            .render({}, 'en', initial: false)
            .data
            .components
            .single
            .description,
        component.description,
      );
      _denied(project, [SaveBlock('s', id)]);
      _denied(project, expandBlock(project, SaveBlock('s', id)));
      _denied(project, [DefineBlock(BlockDefinition.decode(capture.encode()))]);
      final replay = ProjectEngine(source);
      expect(
        () => replay.execute(
          [edit],
          confirmBlockText: (effect) {
            replay.execute([const RenameProject('Changed')]);
            return effect.confirm();
          },
        ),
        throwsA(same(staleBlock)),
      );
      expect(replay.project.name, 'Changed');
      expect(
        replay.project.components.single.description,
        component.description,
      );
    },
  );

  final badNumber = throwsA(
    isA<EcadException>().having((e) => e.code, 'code', 'block_decimal'),
  );
  for (final language in ['cs', 'en']) {
    test(
      'decimal strings stay exact through storage, preview and revision changes ($language)',
      () {
        final original = Languages.current;
        addTearDown(() => Languages.current = original);
        Languages.current = language;
        final library = blockLibrary().copyWith(documentLanguage: language);
        final d = library.blockDefinitions.single;
        for (final entry in _valid.entries) {
          final input = entry.key, normalized = entry.value;
          expect(blockDecimal(input), normalized);
          expect(blockDecimal(normalized), normalized);
          final data = jsonDecode(d.encode());
          data['definition']['parameters'][0]['initial'] = input;
          final imported = BlockDefinition.decode(jsonEncode(data));
          expect(imported.parameters.first.initial, normalized);
          final engine = ProjectEngine(
            library.copyWith(blockDefinitions: [imported]),
          );
          final command = InsertBlock(
            's',
            d.revisionId,
            const SymbolTransform(origin: Vec2(200, 200)),
            values: {'V': input},
          );
          engine.execute([
            EcadCommand.fromJson(jsonDecode(jsonEncode(command))),
          ], confirmBlockText: _approve);
          final b = engine.project.pages.single.blocks.single;
          expect(b.values['V'], normalized);
          final display = Languages.decimal(normalized, language);
          expect(
            engine.project.components.single.description,
            'Pump $display V',
          );
          final raw = jsonDecode(jsonEncode(engine.project));
          raw['pages'][0]['blocks'][0]['values']['V'] = input;
          final reopened = EcadProject.fromJson(raw);
          expect(reopened.sameContent(engine.project), isTrue);
          final preview = ProjectReadTools(reopened).call('preview_actions', {
            'baseRevision': reopened.revision,
            'sheetId': 's',
            'actions': [
              {
                'op': 'update_block',
                'instanceId': b.id,
                'values': {'V': input},
              },
            ],
          });
          expect(preview['valid'], isTrue);
          final update = ProjectEngine(reopened);
          update.execute([SaveBlock('s', b.id)]);
          final saved = update.project.blockDefinitions.last;
          final template = {
            'coil': BlockTextTemplate(['Cooling ', ' V'], ['V']),
          };
          final next = saved.revise(
            templates: template,
            source: BlockDefinition.withText(
              saved.source,
              template,
              keys: saved.keys,
            ),
          );
          update.execute([
            DefineBlock(next, basedOn: saved.revisionId),
          ], confirmBlockText: _approve);
          update.execute([
            UpdateBlock([b.id]),
          ], confirmBlockText: _approve);
          expect(
            update.project.components.single.description,
            'Cooling $display V',
          );
        }
        final placed = ProjectEngine(library)..execute([
          InsertBlock(
            's',
            d.revisionId,
            const SymbolTransform(origin: Vec2(200, 200)),
          ),
        ], confirmBlockText: _approve);
        final project = placed.project;
        final b = project.pages.single.blocks.single;
        for (final input in [..._invalid, 0, 12.0]) {
          expect(() => blockDecimal(input), badNumber);
          final data = jsonDecode(d.encode());
          data['definition']['parameters'][0]['initial'] = input;
          expect(() => BlockDefinition.decode(jsonEncode(data)), badNumber);
          final raw = jsonDecode(jsonEncode(project));
          raw['pages'][0]['blocks'][0]['values']['V'] = input;
          expect(() => EcadProject.fromJson(raw), badNumber);
          expect(
            () => placed.execute([
              UpdateBlock([b.id], values: {'V': input}),
            ]),
            badNumber,
          );
          expect(
            () => ProjectReadTools(project).call('preview_actions', {
              'baseRevision': project.revision,
              'sheetId': 's',
              'actions': [
                {
                  'op': 'update_block',
                  'instanceId': b.id,
                  'values': {'V': input},
                },
              ],
            }),
            badNumber,
          );
          expect(placed.project, same(project));
        }
      },
    );
  }

  test(
    'generated block edits preserve literal text, source identity and all undo IDs',
    () {
      const literals = [
        r'${V}',
        r'$${V}',
        r'${RAW}${V}',
        r'${A} / ${A}',
        r'${BAD!}',
        r'${',
        '',
        'Ω\nž',
      ];
      final assistant = AssistantService();
      for (var seed = 0; seed < 24; seed++) {
        final random = Random(seed);
        final base = blockLibrary().blockDefinitions.single;
        final raw = literals[seed % literals.length];
        final t = {
          'coil': BlockTextTemplate([raw, '', ' · ', ''], ['RAW', 'RAW', 'V']),
        };
        final definition = base.revise(
          templates: t,
          source: BlockDefinition.withText(base.source, t),
          parameters: [
            BlockParameter('RAW', BlockValue.text, initial: raw),
            base.parameters.first,
          ],
        );
        final alternate = definition.revise(variantId: 'alt', variant: 'B');
        final engine = ProjectEngine(
          emptyBlockProject().copyWith(
            blockDefinitions: [definition, alternate],
            documentLanguage: seed.isEven ? 'cs' : 'en',
          ),
        );
        final variant = seed % 3 == 0 ? alternate : definition;
        final destination = emptyBlockProject().copyWith(
          articles: [
            Article(
              id: variant.revisionId,
              name: 'Local',
              unit: QuantityUnit.piece,
            ),
          ],
        );
        final initial = _content(engine.project);
        _step(engine, [
          InsertBlock(
            's',
            variant.revisionId,
            const SymbolTransform(origin: Vec2(200, 200)),
          ),
        ]);
        final remembered = <(String, String, String), String>{};
        var target = destination;
        for (var i = 0; i < 24; i++) {
          final project = engine.project;
          final sheet = project.pages.single;
          final instance = sheet.blocks.single;
          final member = project.components.single;
          final value = literals[random.nextInt(literals.length)];
          final key = instance.id;
          switch ((i + seed) % 6) {
            case 0:
              final input = _valid.keys.elementAt(
                random.nextInt(_valid.length),
              );
              final command = UpdateBlock(
                [key],
                values: {'V': input, 'RAW': value},
              );
              _step(engine, [
                EcadCommand.fromJson(jsonDecode(jsonEncode(command))),
              ]);
              expect(
                engine.project.components.single.description,
                '$raw$value$value · ${Languages.decimal(_valid[input]!, project.documentLanguage)}',
              );
            case 1:
              final edit = UpdateComponent(
                member.copyWith(description: '$value / $i'),
              );
              _denied(project, [edit]);
              _step(engine, [edit]);
              final edited = engine.project;
              final save = SaveBlock('s', key);
              try {
                engine.execute([save]);
                fail('Local edit accepted without review');
              } on BlockTextConflict catch (error) {
                expect(error.id, member.id);
                final publish = expandBlock(
                  edited,
                  save.confirm(error.fixed()),
                );
                _denied(edited, [publish.first]);
                _denied(edited, publish);
                final action = {'op': 'save_block', 'instanceId': key};
                final proposal = assistant.fromActions(
                  [action],
                  project: edited,
                  sheetId: 's',
                );
                expect(proposal.commands, isEmpty);
                expect(proposal.code, 'block_text_conflict');
                for (final choice in [
                  'literalText',
                  'templates',
                  'preserveText',
                ]) {
                  final fields = {
                    choice: [member.id],
                  };
                  expect(
                    () => EcadCommand.fromJson({...save.toJson(), ...fields}),
                    throwsA(isA<EcadException>()),
                  );
                  expect(
                    () => ProjectReadTools(edited).call('preview_actions', {
                      'baseRevision': edited.revision,
                      'sheetId': 's',
                      'actions': [
                        {...action, ...fields},
                      ],
                    }),
                    throwsA(isA<EcadException>()),
                  );
                  expect(
                    assistant
                        .fromActions(
                          [
                            {...action, ...fields},
                          ],
                          project: edited,
                          sheetId: 's',
                        )
                        .commands,
                    isEmpty,
                  );
                }
                expect(engine.project, same(edited));
                _step(engine, [save.confirm(error.keep())]);
                final saved = engine.project.latestBlocks[variant.variantId]!;
                expect(saved.templates['coil']!.toJson(), t['coil']!.toJson());
                _step(engine, [
                  UpdateBlock([key], restoreText: {'coil'}),
                ]);
              }
            case 2:
              final captured = BlockDefinition.capture(
                project,
                sheet,
                {sheet.devices.single.id},
                name: 'New',
                variant: 'A',
              );
              expect(captured.templates.values.single.parameters, [
                'RAW',
                'RAW',
                'V',
              ]);
              final plain = project.copyWith(
                pages: [sheet.copyWith(blocks: [])],
                components: [member.copyWith(description: value)],
              );
              final literal = BlockDefinition.capture(
                plain,
                plain.pages.single,
                {sheet.devices.single.id},
                name: 'Plain',
                variant: 'A',
                parameters: definition.parameters,
              );
              expect(literal.templates, isEmpty);
              expect(
                BlockDefinition.decode(
                  literal.encode(),
                ).render({'V': '48'}, 'en').data.components.single.description,
                value,
              );
            case 3:
              final fragment = SchematicFragment.decode(
                SchematicFragment.capture(
                  project: project,
                  sheet: sheet,
                  selectedIds: {sheet.devices.single.id},
                  sessionId: 'session',
                  instanceId: 'app',
                  generation: 0,
                ).encode(),
              );
              for (var pass = 0; pass < 2; pass++) {
                final receiver = ProjectEngine(target);
                final prepared = fragment.prepare(
                  project: target,
                  target: target.pages.single,
                  sessionId: 'other',
                  instanceId: 'app',
                  generation: 0,
                );
                final paste = prepared.commandsAt(
                  Vec2(100 + 150.0 * target.components.length, 400),
                );
                if (target.blockDefinitions.isEmpty) _denied(target, paste);
                _step(receiver, paste);
                target = EcadProject.fromJson(
                  jsonDecode(jsonEncode(receiver.project)),
                );
                final clone = target.pages.single.blocks.last;
                final revision = target.blockRevision(clone.revisionId);
                expect(clone.values, instance.values);
                expect(
                  clone.ids.values.toSet().intersection(
                    instance.ids.values.toSet(),
                  ),
                  isEmpty,
                );
                expect(
                  remembered.putIfAbsent(
                    revision.revisionKey,
                    () => revision.revisionId,
                  ),
                  revision.revisionId,
                );
                expect(target.blockDefinitions, hasLength(remembered.length));
                expect(
                  target.componentById(clone.ids['coil']!)!.description,
                  member.description,
                );
              }
            case 4:
              final reopened = EcadProject.fromJson(
                jsonDecode(jsonEncode(project)),
              );
              expect(_content(reopened), _content(project));
              final d = reopened.blockRevision(instance.revisionId);
              final index = BlockTransferIndex(reopened);
              expect(
                index.contains(
                  index.resolve(BlockDefinition.decode(d.encode())),
                ),
                isTrue,
              );
            case 5:
              _step(engine, [
                UpdateBlock([key], values: {'RAW': ''}),
              ]);
              expect(
                engine.project.pages.single.blocks.single.values['RAW'],
                '',
              );
              _step(engine, [
                UpdateBlock([key], defaults: {'RAW'}),
              ]);
              expect(
                engine.project.pages.single.blocks.single.values['RAW'],
                raw,
              );
          }
        }
        final end = _content(engine.project);
        while (engine.canUndo) {
          engine.undo(confirmBlockText: _approve);
        }
        expect(_content(engine.project), initial);
        while (engine.canRedo) {
          engine.redo(confirmBlockText: _approve);
        }
        expect(_content(engine.project), end);
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

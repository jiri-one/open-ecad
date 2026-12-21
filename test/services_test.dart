import 'model_fixtures.dart';
import 'dart:convert';
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_ecad/services/ecad_services.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  late EcadProject project;
  late AssistantService assistant;
  setUp(() {
    project = testDemoProject();
    assistant = AssistantService();
    SharedPreferences.setMockInitialValues({});
  });

  group('assistant proposals', () {
    test('Czech motor branch is a nonmutating, valid, atomic proposal', () {
      final original = jsonEncode(project.toJson());
      final proposal = assistant.propose(
        'Přidej motorový vývod 3 kW',
        project: project,
        sheetId: 'sheet_power',
      );
      expect(proposal.supported, isTrue, reason: proposal.message);
      expect(proposal.source, AssistantSource.localParser);
      expect(proposal.commands, hasLength(24));
      expect(proposal.baseRevision, project.revision);
      final preview = proposal.preview(project);
      expect(
        preview.pages.first.devices.length,
        project.pages.first.devices.length + 3,
      );
      expect(
        preview.pages.first.wires.length,
        project.pages.first.wires.length + 10,
      );
      expect(
        preview
            .componentById(
              preview.pages.first.devices
                  .lastWhere((device) => device.kind == DeviceKind.motor)
                  .componentId,
            )!
            .description,
        '3 kW',
      );
      expect(
        validateProject(preview).where(
          (diagnostic) => diagnostic.severity == DiagnosticSeverity.error,
        ),
        isEmpty,
      );
      final added =
          preview.pages.first.devices
              .skip(project.pages.first.devices.length)
              .toList();
      expect(added.map((d) => d.kind), [
        DeviceKind.threePoleBreaker,
        DeviceKind.main3,
        DeviceKind.motor,
      ]);
      final resolver = ProjectResolver(preview);
      final markers = {
        for (final m in preview.pages.first.continuations)
          preview.continuationLinkById(m.linkId)!.label: m,
      };
      expect(markers.keys, unorderedEquals(['L1', 'L2', 'L3', 'PE']));
      for (final label in ['L1', 'L2', 'L3']) {
        expect(markers[label]!.glyph, ContinuationGlyph.potential);
        expect(markers[label]!.direction, PortSide.bottom);
      }
      expect(markers['PE']!.glyph, ContinuationGlyph.earth);
      expect(markers['PE']!.direction, PortSide.top);
      final branch = preview.pages.first.wires.skip(
        project.pages.first.wires.length,
      );
      for (final wire in branch.take(9)) {
        final path = resolver.wirePath(preview.pages.first, wire);
        expect(path, hasLength(2));
        expect(path.first.x, path.last.x);
        expect(path.first.y, lessThan(path.last.y));
      }
      expect((branch.last.from as TerminalRef).portId, 'pe');
      expect(branch.last.to, ContinuationRef(markerId: markers['PE']!.id));
      expect(jsonEncode(project.toJson()), original);
      final engine = ProjectEngine(project);
      engine.execute(
        proposal.commands,
        expectedRevision: proposal.baseRevision,
      );
      expect(engine.undo(), isTrue);
      expect(engine.project.continuationLinks, isEmpty);
      expect(
        engine.project.pages.first.devices.length,
        project.pages.first.devices.length,
      );
    });

    test(
      'motor branches share supply nets within a proposal and across sheets',
      () {
        final initial = EcadProject(
          id: 'distribution',
          name: 'Rozvod',
          continuationLinks: const [
            ContinuationLink(id: 'supply', label: 'l1'),
            ContinuationLink(id: 'protective', label: 'PE'),
          ],
          pages: [
            Sheet(id: 'first', name: 'První', number: '01'),
            Sheet(id: 'second', name: 'Druhý', number: '02'),
          ],
        );
        final pair = assistant.fromActions(
          [
            {'op': 'motor_branch'},
            {'op': 'motor_branch'},
          ],
          project: initial,
          sheetId: 'first',
        );
        expect(pair.canApply, isTrue, reason: pair.message);
        final first = pair.preview(initial);
        final next = assistant.propose(
          'Přidej motorový vývod',
          project: first,
          sheetId: 'second',
        );
        expect(next.canApply, isTrue, reason: next.message);
        final result = next.preview(first);
        expect(result.continuationLinks, hasLength(4));
        final links = {
          for (final link in result.continuationLinks)
            link.label.toUpperCase(): link.id,
        };
        expect(links['L1'], 'supply');
        expect(links['PE'], 'protective');
        final index = ConnectivityIndex.build(result);
        for (final (label, kind, port) in const [
          ('L1', DeviceKind.threePoleBreaker, '1'),
          ('L2', DeviceKind.threePoleBreaker, '3'),
          ('L3', DeviceKind.threePoleBreaker, '5'),
          ('PE', DeviceKind.motor, 'pe'),
        ]) {
          final link = ElectricalNode.link(links[label]!);
          final terminals = [
            for (final page in result.pages)
              for (final device in page.devices.where((d) => d.kind == kind))
                index.resolver.port(device, port)!.node,
          ];
          expect(terminals, hasLength(3));
          expect(index.net(link), unorderedEquals([link, ...terminals]));
        }
        final sheet = result.pages.last;
        final phase = sheet.continuations.singleWhere(
          (m) => m.linkId == links['L1'],
        );
        final relinked = phase.copyWith(linkId: links['L2']);
        final engine = ProjectEngine(result);
        expect(
          () => engine.execute([
            UpdateSheet(
              sheet.copyWith(
                continuations: [
                  for (final m in sheet.continuations)
                    if (m.id == phase.id) relinked else m,
                ],
              ),
            ),
          ]),
          throwsA(
            isA<EcadException>().having((e) => e.code, 'code', 'net_split'),
          ),
        );
        expect(engine.project, same(result));
        engine.execute([UpdateContinuationMarker(sheet.id, relinked)]);
        expect(engine.undo(), isTrue);
        expect(engine.project.pages.last, same(sheet));
      },
    );

    test('English insertion and Czech rename use the selected device', () {
      final insert = assistant.propose(
        'Add circuit breaker QF7',
        project: project,
        sheetId: 'sheet_power',
      );
      expect(
        insert
            .preview(project)
            .componentById(
              insert.preview(project).pages.first.devices.last.componentId,
            )!
            .designation,
        '-QF7',
      );
      final rename = assistant.propose(
        'Přejmenuj výběr na KM2',
        project: project,
        sheetId: 'sheet_power',
        selectedDeviceIds: {'dev_contactor'},
      );
      expect(
        rename
            .preview(project)
            .componentById(
              project.pages.first.deviceById('dev_contactor')!.componentId,
            )!
            .designation,
        'KM2',
      );
    });

    test('empty-context designations reserve opaque bare-label aliases', () {
      final terminal = assistant.propose(
        'Přidej svorku',
        project: project,
        sheetId: 'sheet_power',
      );
      final terminalProject = terminal.preview(project);
      expect(
        ProjectResolver(terminalProject).fullDesignation(
          terminalProject.componentById(
            terminalProject.pages.first.devices.last.componentId,
          )!,
        ),
        '-X3:1',
      );
      final seed = createBuiltinComponent(
        componentId: 'bare_component',
        deviceId: 'bare_terminal',
        kind: DeviceKind.terminal,
        designation: 'x3',
        position: const Vec2(850, 150),
      );
      final aliased = project.copyWith(
        components: [...project.components, seed.component],
        pages: [
          project.pages.first,
          project.pages.last.copyWith(
            devices: [...project.pages.last.devices, seed.device],
          ),
        ],
      );
      final copy = assistant.propose(
        'Duplikuj výběr',
        project: aliased,
        sheetId: 'sheet_power',
        selectedDeviceIds: {'dev_pe_terminal'},
      );
      expect(
        copy
            .preview(aliased)
            .componentById(
              copy.preview(aliased).pages.first.devices.last.componentId,
            )!
            .designation,
        '-X4',
      );
      final explicit = assistant.propose(
        'Přidej jistič QF2',
        project: project,
        sheetId: 'sheet_power',
      );
      expect(
        explicit
            .preview(project)
            .componentById(
              explicit.preview(project).pages.first.devices.last.componentId,
            )!
            .designation,
        '-QF2',
      );
    });

    test(
      'repeated automatic insertion stays inside paper without overlapping devices',
      () {
        var current = project;
        var inserted = 0;
        for (var attempt = 0; attempt < 200; attempt++) {
          final proposal = assistant.propose(
            'Přidej svorku',
            project: current,
            sheetId: 'sheet_power',
          );
          if (!proposal.supported) {
            expect(proposal.message, contains('Přidejte nový list'));
            break;
          }
          final next = proposal.preview(current);
          final device = next.pages.first.devices.last;
          final area = frameContentUnits(
            next.pages.first,
            layoutFrameGeometry(
              next.pages.first.paperSizeMm,
              resolveSheetFrame(next, next.pages.first),
            ),
          );
          expect(
            device.position.x,
            inInclusiveRange(area.x, area.x + area.width),
          );
          expect(
            device.position.y,
            inInclusiveRange(area.y, area.y + area.height),
          );
          final definition = geometryFor(device);
          for (final existing in current.pages.first.devices) {
            final other = geometryFor(existing);
            final separateX =
                (device.position.x - existing.position.x).abs() >=
                (definition.width + other.width) / 2;
            final separateY =
                (device.position.y - existing.position.y).abs() >=
                (definition.height + other.height) / 2;
            expect(
              separateX || separateY,
              isTrue,
              reason: '${device.id} overlaps ${existing.id}',
            );
            if (existing.kind == DeviceKind.terminal) {
              final labelsSeparate =
                  device.position.x + 64 <= existing.position.x - 14 ||
                  existing.position.x + 64 <= device.position.x - 14 ||
                  (device.position.y - existing.position.y).abs() >= 38;
              expect(
                labelsSeparate,
                isTrue,
                reason:
                    '${device.position} near ${existing.id} at ${existing.position}',
              );
            }
          }
          current = next;
          inserted++;
        }
        expect(inserted, greaterThanOrEqualTo(20));
        expect(inserted, lessThan(200));
      },
    );

    test(
      'motor branch fits demo left side and a full-sheet proposal is atomic',
      () {
        final project = DemoProject.create();
        final sheet = project.pages.first;
        final first = assistant.propose(
          'Vytvoř motorový vývod',
          project: project,
          sheetId: sheet.id,
        );
        expect(first.supported, isTrue, reason: first.message);
        final filled = first.preview(project);
        final earth = sheet.continuations.singleWhere(
          (m) => m.glyph == ContinuationGlyph.earth,
        );
        expect(filled.pages.first.continuations.last.linkId, earth.linkId);
        final added =
            filled.pages.first.devices.skip(sheet.devices.length).toList();
        expect(added.first.position.x, lessThan(300));
        final area = frameContentUnits(
          filled.pages.first,
          layoutFrameGeometry(
            filled.pages.first.paperSizeMm,
            resolveSheetFrame(filled, filled.pages.first),
          ),
        );
        for (final device in added) {
          final definition = geometryFor(device);
          expect(device.position.x - definition.width / 2, greaterThan(area.x));
          expect(
            device.position.x + definition.width / 2,
            lessThan(area.x + area.width),
          );
          expect(
            device.position.y - definition.height / 2,
            greaterThan(area.y),
          );
          expect(
            device.position.y + definition.height / 2,
            lessThan(area.y + area.height),
          );
        }
        final original = jsonEncode(project.toJson());
        final atomic = assistant.fromActions(
          [
            for (var i = 0; i < 10; i++) {'op': 'motor_branch'},
          ],
          project: project,
          sheetId: sheet.id,
        );
        expect(atomic.supported, isFalse);
        expect(atomic.commands, isEmpty);
        expect(jsonEncode(project.toJson()), original);
      },
    );

    test('empty sheet packs whole branches then requests a new sheet', () {
      var current = EcadProject(
        id: 'empty_project',
        name: 'Prázdný projekt',
        pages: [Sheet(id: 'empty_sheet', name: 'První list', number: '01')],
      );
      var branches = 0;
      for (var attempt = 0; attempt < 10; attempt++) {
        final proposal = assistant.propose(
          'Vytvoř motorový vývod',
          project: current,
          sheetId: 'empty_sheet',
        );
        if (!proposal.supported) {
          expect(proposal.message, contains('Přidejte nový list'));
          break;
        }
        current = proposal.preview(current);
        branches++;
      }
      expect(branches, 5);
      final sheet = current.pages.single;
      expect(sheet.devices, hasLength(branches * 3));
      expect(sheet.continuations, hasLength(branches * 4));
      expect(sheet.wires, hasLength(branches * 10));
      expect(current.continuationLinks, hasLength(4));
      final paper = schematicContent(current, sheet);
      final layout = SchematicLayout(ProjectResolver(current), sheet);
      final owners = {
        for (final (i, device) in sheet.devices.indexed) device.id: i ~/ 3,
        for (final (i, marker) in sheet.continuations.indexed)
          marker.id: i ~/ 4,
      };
      final areas = [
        for (final entry in owners.entries)
          for (final rect in [
            ...layout.bodies[entry.key]!,
            ...layout.texts(entry.key),
          ])
            (branch: entry.value, rect: rect),
        for (final route in layout.routes.entries)
          for (final rect in strokeAreas(route.value))
            (branch: owners[route.key.from.ownerId]!, rect: rect),
      ];
      for (final area in areas) {
        expect(paper.expandToInclude(area.rect), paper);
        for (final other in areas.where((a) => a.branch < area.branch)) {
          expect(
            area.rect.overlaps(other.rect),
            isFalse,
            reason: '$area $other',
          );
        }
      }
      final explicit = assistant.fromActions(
        [
          {'op': 'insert_device', 'kind': 'terminal', 'x': 2000, 'y': 900},
        ],
        project: current,
        sheetId: 'empty_sheet',
      );
      expect(explicit.supported, isTrue, reason: explicit.message);
      expect(
        explicit.preview(current).pages.single.devices.last.position,
        const Vec2(2000, 900),
      );
    });

    test(
      'duplication clones internal wires and leaves external wires alone',
      () {
        final proposal = assistant.propose(
          'Duplikuj výběr 3×',
          project: project,
          sheetId: 'sheet_power',
          selectedDeviceIds: {'dev_breaker', 'dev_contactor'},
        );
        expect(proposal.supported, isTrue, reason: proposal.message);
        final result = proposal.preview(project).pages.first;
        expect(result.devices.length, project.pages.first.devices.length + 6);
        expect(result.wires.length, project.pages.first.wires.length + 3);
        expect(
          result.devices
              .map(
                (device) =>
                    proposal
                        .preview(project)
                        .componentById(device.componentId)!
                        .designation,
              )
              .toSet()
              .length,
          result.devices.length,
        );
        final allDevices = [
          ...result.devices,
          ...project.pages.skip(1).expand((page) => page.devices),
        ];
        expect(
          allDevices
              .map(
                (device) =>
                    proposal
                        .preview(project)
                        .componentById(device.componentId)!
                        .designation,
              )
              .toSet()
              .length,
          allDevices.length,
        );
        final newWires = result.wires.skip(project.pages.first.wires.length);
        for (final wire in newWires) {
          expect(wire.from.ownerId, isNot('dev_breaker'));
          expect(wire.to.ownerId, isNot('dev_contactor'));
        }
      },
    );

    test('destructive selection commands require a real selection', () {
      final unsupported = assistant.propose(
        'Smaž výběr',
        project: project,
        sheetId: 'sheet_power',
      );
      expect(unsupported.supported, isFalse);
      final wrongScope = assistant.propose(
        'Smaž projekt',
        project: project,
        sheetId: 'sheet_power',
        selectedDeviceIds: {'dev_breaker'},
      );
      expect(wrongScope.supported, isFalse);
      final bypass = assistant.propose(
        'Smaž výběr',
        project: project,
        sheetId: 'sheet_power',
        selectedDeviceIds: {'dev_breaker'},
      );
      expect(bypass.canApply, isFalse);
      expect(bypass.message, contains('propojila oddělené sítě'));
      expect(bypass.preview(project), same(project));
      final delete = assistant.propose(
        'Smaž výběr',
        project: project,
        sheetId: 'sheet_power',
        selectedDeviceIds: {'dev_supply'},
      );
      expect(delete.canApply, isTrue);
      final preview = delete.preview(project).pages.first;
      expect(
        preview.devices.any((device) => device.id == 'dev_supply'),
        isFalse,
      );
      expect(
        preview.wires.any(
          (wire) =>
              wire.from.ownerId == 'dev_supply' ||
              wire.to.ownerId == 'dev_supply',
        ),
        isFalse,
      );
    });

    test('undo, redo and validation are explicit controller actions', () {
      for (final entry
          in {
            'Vrať poslední změnu': AssistantAction.undo,
            'Redo': AssistantAction.redo,
            'Zkontroluj projekt': AssistantAction.validate,
          }.entries) {
        final proposal = assistant.propose(
          entry.key,
          project: project,
          sheetId: 'sheet_power',
        );
        expect(proposal.action, entry.value);
        expect(proposal.commands, isEmpty);
      }
    });

    test('stale proposals cannot overwrite a later edit', () {
      final proposal = assistant.propose(
        'Přidej jistič QF2',
        project: project,
        sheetId: 'sheet_power',
      );
      final engine = ProjectEngine(project)
        ..execute([RenameProject('Nový název')]);
      expect(
        () => proposal.preview(engine.project),
        throwsA(isA<EcadException>()),
      );
    });

    test('unknown, overlarge and malformed model operations are rejected', () {
      final invalid = <Object?>[
        [
          {'op': 'run_code', 'source': 'print(1)'},
        ],
        [
          {'op': 'insert_device', 'kind': 'motor', 'shell': 'anything'},
        ],
        [
          {'op': 'insert_device', 'kind': 'motor', 'x': double.nan, 'y': 0},
        ],
        [
          {'op': 'insert_device', 'kind': 'arbitrary'},
        ],
        [
          {'op': 'duplicate_selected', 'count': 100000},
        ],
        [
          {'op': 'undo'},
          {'op': 'delete_selected'},
        ],
        List.generate(21, (_) => {'op': 'insert_device', 'kind': 'motor'}),
      ];
      for (final actions in invalid) {
        final proposal = assistant.fromActions(
          actions,
          project: project,
          sheetId: 'sheet_power',
          selectedDeviceIds: {'dev_motor'},
        );
        expect(proposal.supported, isFalse, reason: '$actions');
        expect(proposal.commands, isEmpty);
      }
      expect(
        assistant
            .propose(
              'Duplikuj výběr ${'9' * 200}x',
              project: project,
              sheetId: 'sheet_power',
            )
            .supported,
        isFalse,
      );
      expect(
        assistant
            .propose(
              'Jaké je dnes počasí?',
              project: project,
              sheetId: 'sheet_power',
            )
            .supported,
        isFalse,
      );
    });
  });

  group('optional Ollama', () {
    test('instructions and symbol names use the requested language', () async {
      final previous = Languages.current;
      addTearDown(() => Languages.current = previous);
      for (final language in ['cs', 'en']) {
        Languages.current = language;
        late List messages;
        final client = MockClient((request) async {
          messages = jsonDecode(request.body)['messages'] as List;
          return http.Response('', 503);
        });
        addTearDown(client.close);
        final result = await AssistantService(
          httpClient: client,
        ).proposeWithOllama(
          'Q1',
          project: project,
          sheetId: 'sheet_power',
          settings: const AiProviderSettings(),
        );
        expect(messages.first['content'], contains('language code $language'));
        expect(jsonDecode(messages.last['content'])['symbols'], {
          for (final d in SymbolCatalog.definitions)
            d.kind.name: d.labelFor(language),
        });
        expect(result.supported, isFalse);
        expect(result.message, contains('HTTP 503'));
        Languages.current = 'en';
        expect(result.message, contains('server address'));
        Languages.current = 'cs';
        expect(result.message, contains('adresu serveru'));
      }
    });

    test('transport and decoding errors use translated messages', () async {
      final previous = Languages.current;
      addTearDown(() => Languages.current = previous);
      for (final (response, en, cs) in [
        (
          http.Response('invalid JSON', 200),
          'invalid response',
          'neplatnou odpověď',
        ),
        (
          http.Response.bytes([255], 200),
          'invalid response',
          'neplatnou odpověď',
        ),
        (
          http.Response('{"message":{}}', 200),
          'does not contain',
          'chybí návrh',
        ),
        (
          http.Response('{"message":{"content":"{}"}}', 200),
          'required schema',
          'požadovanému schématu',
        ),
        (null, 'could not connect', 'nepodařilo připojit'),
      ]) {
        final client = MockClient(
          (_) async => response ?? (throw http.ClientException('detail')),
        );
        addTearDown(client.close);
        final proposal = await AssistantService(
          httpClient: client,
        ).proposeWithOllama(
          'Q1',
          project: project,
          sheetId: 'sheet_power',
          settings: const AiProviderSettings(),
        );
        expect(proposal.supported, isFalse);
        Languages.current = 'en';
        expect(proposal.message.toLowerCase(), contains(en));
        Languages.current = 'cs';
        expect(proposal.message.toLowerCase(), contains(cs));
      }
    });

    test(
      'requests JSON schema only on explicit model call and validates output',
      () async {
        project = project.copyWith(
          components: [
            for (final c in project.components)
              c.copyWith(note: 'PRIVATE_COMPONENT_NOTE'),
          ],
        );
        var requests = 0;
        final client = MockClient((request) async {
          requests++;
          expect(request.url.toString(), 'http://localhost:11434/api/chat');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['stream'], isFalse);
          expect((body['format'] as Map)['type'], 'object');
          final context =
              jsonDecode((body['messages'] as List).last['content'] as String)
                  as Map;
          expect(context['components'], isNotEmpty);
          expect(
            jsonEncode(context),
            isNot(contains('PRIVATE_COMPONENT_NOTE')),
          );
          return http.Response(
            jsonEncode({
              'message': {
                'content': jsonEncode({
                  'label': 'Nový motor',
                  'message': 'Připraven motor M9.',
                  'actions': [
                    {
                      'op': 'insert_device',
                      'kind': 'motor',
                      'designation': 'M9',
                      'rating': '',
                    },
                  ],
                }),
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        final service = AssistantService(httpClient: client);
        service.propose(
          'Přidej motor',
          project: project,
          sheetId: 'sheet_power',
        );
        expect(requests, 0);
        final proposal = await service.proposeWithOllama(
          'Přidej další motor.',
          project: project,
          sheetId: 'sheet_power',
          settings: const AiProviderSettings(),
        );
        expect(requests, 1);
        expect(proposal.supported, isTrue, reason: proposal.message);
        expect(proposal.source, AssistantSource.ollama);
        expect(
          proposal
              .preview(project)
              .componentById(
                proposal.preview(project).pages.first.devices.last.componentId,
              )!
              .designation,
          '-M9',
        );
        client.close();
      },
    );

    test('unsupported strip accessories leave the drawing unchanged', () async {
      const message = 'Koncové dorazy nelze vložit jako elektrické svorky.';
      final client = MockClient((request) async {
        final messages = jsonDecode(request.body)['messages'] as List;
        final instructions = messages.first['content'] as String;
        expect(instructions, contains('X9:7'));
        expect(instructions, contains('End clamps'));
        return http.Response(
          jsonEncode({
            'message': {
              'content': jsonEncode({
                'label': 'Dorazy',
                'message': message,
                'actions': [],
              }),
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      final proposal = await AssistantService(
        httpClient: client,
      ).proposeWithOllama(
        'Přidej koncové dorazy svorkovnice.',
        project: project,
        sheetId: 'sheet_power',
        settings: const AiProviderSettings(),
      );
      expect(proposal.canApply, isFalse);
      expect(proposal.commands, isEmpty);
      expect(proposal.message, contains(message));
    });

    test('model output never escapes the command allowlist', () async {
      final service = AssistantService(
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'message': {
                'content': jsonEncode({
                  'actions': [
                    {'op': 'execute', 'code': 'rm'},
                  ],
                }),
              },
            }),
            200,
          ),
        ),
      );
      final proposal = await service.proposeWithOllama(
        'Přidej motor',
        project: project,
        sheetId: 'sheet_power',
        settings: const AiProviderSettings(),
      );
      expect(proposal.supported, isFalse);
      expect(proposal.commands, isEmpty);
    });

    test('settings reject credentials in endpoint URL', () {
      expect(
        () =>
            const AiProviderSettings(
              baseUrl: 'http://user:secret@localhost:11434',
            ).validate(),
        throwsFormatException,
      );
      expect(
        () => const AiProviderSettings(baseUrl: 'file:///tmp/model').validate(),
        throwsFormatException,
      );
    });

    test(
      'oversized HTTP responses are rejected before JSON processing',
      () async {
        final client = MockClient(
          (_) async => http.Response('x' * (65 * 1024), 200),
        );
        final service = AssistantService(httpClient: client);
        final proposal = await service.proposeWithOllama(
          'Přidej motor',
          project: project,
          sheetId: 'sheet_power',
          settings: const AiProviderSettings(),
        );
        expect(proposal.supported, isFalse);
        expect(proposal.commands, isEmpty);
        expect(proposal.message, contains('64 KiB'));
        client.close();
      },
    );
  });

  group('project persistence', () {
    test('round-trips complete, versioned project documents', () {
      final persistence = ProjectPersistence();
      final encoded = persistence.encode(project);
      expect(jsonDecode(encoded)['formatVersion'], EcadProject.formatVersion);
      expect(persistence.decode(encoded).toJson(), project.toJson());
      final invalid = project.toJson()..['formatVersion'] = 900;
      expect(
        () => persistence.decode(jsonEncode(invalid)),
        throwsA(isA<EcadException>()),
      );
      final brokenGraph = project.copyWith(
        pages: [
          project.pages.first.copyWith(
            wires: [
              Wire(
                id: 'broken_wire',
                from: const TerminalRef(deviceId: 'missing', portId: 'out'),
                to: const TerminalRef(deviceId: 'dev_motor', portId: 'u1'),
              ),
            ],
          ),
        ],
      );
      expect(
        () => persistence.decode(jsonEncode(brokenGraph.toJson())),
        throwsA(isA<EcadException>()),
      );
    });

    test('queued autosave preserves the most recent revision', () async {
      final persistence = ProjectPersistence();
      final latest = project.copyWith(name: 'Poslední změna', revision: 4);
      final first = persistence.saveWorkingCopy(
        WorkingCopy(project, sessionId: 'test'),
      );
      await first.then(
        (token) => persistence.saveWorkingCopy(
          WorkingCopy(latest, sessionId: 'test', storageToken: token),
        ),
      );
      expect(
        (await persistence.loadAutosave())?.project.toJson(),
        latest.toJson(),
      );
      await persistence.removeWorkingCopy(
        'test',
        expectedToken: (await persistence.loadAutosave())!.storageToken,
      );
      expect(await persistence.loadAutosave(), isNull);
    });

    test('working copy keeps the file state of its own revision', () async {
      final persistence = ProjectPersistence();
      final edited = project.copyWith(revision: 3);
      await persistence.saveWorkingCopy(
        WorkingCopy(
          edited,
          sessionId: 'test',
          savedRevision: 2,
          fileName: 'Dílna.oecad',
        ),
      );
      final restored = (await persistence.loadAutosave())!;
      expect(restored.project.toJson(), edited.toJson());
      expect(restored.savedRevision, 2);
      expect(restored.fileName, 'Dílna.oecad');
      await persistence.saveWorkingCopy(
        WorkingCopy(
          edited.copyWith(revision: 1),
          sessionId: 'test',
          storageToken: restored.storageToken,
        ),
      );
      final unsaved = (await persistence.loadAutosave())!;
      expect(unsaved.savedRevision, isNull);
      expect(unsaved.fileName, isNull);
      SharedPreferences.setMockInitialValues({
        ProjectPersistence.autosaveKey: jsonEncode({
          'project': edited.toJson(),
          'savedRevision': 4,
        }),
      });
      await expectLater(
        persistence.loadAutosave(),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('vector exports', () {
    test(
      'SVG includes all pages, escaped text and the actual vector paths',
      () {
        final named = project.copyWith(name: 'Řízení <motor> & "1"');
        final exporter = ProjectExportService();
        final svg = exporter.svg(named);
        expect(svg, contains('height="594mm"'));
        expect(svg, contains('Řízení &lt;motor&gt; &amp; &quot;1&quot;'));
        expect(svg, contains('1 / 2'));
        expect(svg, contains('2 / 2'));
        expect(svg, contains('<polyline'));
        expect(svg, contains('<circle'));
        expect(svg, isNot(contains('<image')));
        final single = exporter.svg(project, sheetId: 'sheet_control');
        expect(single, contains('height="297mm"'));
        expect(single, isNot(contains('1 / 2')));
        expect(
          () => exporter.svg(project, sheetId: 'missing'),
          throwsFormatException,
        );
      },
    );

    test('PDF uses local fonts and exports every sheet', () async {
      final named = project.copyWith(
        name: 'Dílna · Řízení motoru',
        description: 'Napájení a ovládání · ověření českých znaků',
      );
      final exporter = ProjectExportService();
      final pdf = await exporter.pdf(named);
      expect(utf8.decode(pdf.take(5).toList()), '%PDF-');
      expect(pdf.length, greaterThan(10000));
      if (const bool.fromEnvironment('EXPORT_QA')) {
        final directory = Directory('tmp/pdfs')..createSync(recursive: true);
        File('${directory.path}/services-qa.pdf').writeAsBytesSync(pdf);
        File(
          '${directory.path}/services-qa.svg',
        ).writeAsStringSync(exporter.svg(named));
      }
    });
  });
}

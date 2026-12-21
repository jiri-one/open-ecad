// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'contact_image_fixture.dart';
import 'wire_insertion_test.dart' show failsWith;

EcadProject _blocks({bool shared = false}) => EcadProject(
  id: 'blocks',
  name: 'Blocks',
  components: [
    Component(
      id: 'card',
      designation: '-A1',
      electrical: ElectricalModel(
        terminals: const [
          ComponentTerminal(id: 'one', designation: '1'),
          ComponentTerminal(id: 'two', designation: '2'),
        ],
        functions: [
          ComponentFunction(
            id: 'pins',
            name: 'Block',
            terminalIds: ['one', 'two'],
          ),
          if (shared)
            ComponentFunction(
              id: 'other',
              name: 'Shared',
              terminalIds: ['one', 'two'],
            ),
        ],
      ),
    ),
  ],
  continuationLinks: const [ContinuationLink(id: 'bus', label: 'SIGNAL')],
  pages: [
    for (final n in [1, 2])
      Sheet(
        id: 's$n',
        number: '$n',
        name: 'Sheet $n',
        devices: [
          Device(
            id: 'd$n',
            componentId: 'card',
            functionId: 'pins',
            position: const Vec2(200, 200),
            symbol: PortBlockSpec(
              width: 80,
              height: 60,
              ports: [
                BlockPort(
                  id: 'port',
                  terminalId: n == 1 ? 'one' : 'two',
                  side: PortSide.left,
                  fraction: .5,
                ),
              ],
            ),
          ),
        ],
        continuations: [
          ContinuationMarker(
            id: 'm$n',
            linkId: 'bus',
            position: const Vec2(40, 200),
          ),
        ],
        wires: [
          Wire(
            id: 'w$n',
            from: ContinuationRef(markerId: 'm$n'),
            to: TerminalRef(deviceId: 'd$n', portId: 'port'),
          ),
        ],
      ),
  ],
);

void main() {
  test(
    'two functions cannot join separate nets through the same cutout terminal',
    () {
      final seed = _blocks(shared: true);
      final second = seed.pages.last;
      final d = second.devices.single;
      final block = d.symbol as PortBlockSpec;
      final other = second.copyWith(
        devices: [
          d.copyWith(
            functionId: 'other',
            symbol: block.copyWith(
              ports: [block.ports.single.copyWith(terminalId: 'one')],
            ),
          ),
        ],
        continuations: [
          second.continuations.single.copyWith(linkId: 'isolated'),
        ],
      );
      final both = seed.copyWith(
        continuationLinks: [
          ...seed.continuationLinks,
          const ContinuationLink(id: 'isolated', label: 'OTHER'),
        ],
        pages: [seed.pages.first, other],
      );
      final initial = both.copyWith(
        pages: [seed.pages.first, other.copyWith(wires: [])],
      );
      final engine = ProjectEngine(initial);
      expect(
        validateProject(
          initial,
        ).where((d) => d.code == 'shared_function_terminal'),
        hasLength(2),
      );
      expect(
        () => engine.execute([
          AddWire(other.id, other.wires.single),
        ], expectedRevision: 0),
        failsWith('cutout_terminal_connected'),
      );
      expect(engine.project, same(initial));
      expect(engine.canUndo, isFalse);
      for (final pages in [both.pages, both.pages.reversed.toList()]) {
        final restored = EcadProject.fromJson(
          both.copyWith(pages: pages).toJson(),
        );
        expect(
          () => requireValidProject(restored),
          failsWith('cutout_terminal_connected'),
        );
      }
    },
  );

  test(
    'a custom function name and its type survive replacement, save and undo',
    () {
      final seed = contactProject(image: null);
      final relay = seed.components.single, model = relay.electrical!;
      final coil = model.functions.first.copyWith(name: 'Door interlock');
      final project = seed.copyWith(
        components: [
          relay.copyWith(
            electrical: model.copyWith(
              functions: [coil, ...model.functions.skip(1)],
            ),
          ),
        ],
      );
      final preview = SymbolReplacementPreview(
        project,
        'control',
        ['dev_coil'],
        DeviceKind.lamp,
        changeFunction: true,
      );
      final next = preview.functionChanges[coil.id]!;
      expect(next.name, coil.name);
      expect(next.symbolKind, DeviceKind.lamp);
      expect(coil.symbolKind, DeviceKind.coil);
      final engine = ProjectEngine(project)
        ..execute(preview.commands, expectedRevision: 0);
      final saved = EcadProject.fromJson(engine.project.toJson());
      final actual = saved.components.single.electrical!.functions.first;
      expect(actual.toJson(), next.toJson());
      expect(actual.nameFor('cs'), 'Door interlock');
      expect(actual.nameFor('en'), 'Door interlock');
      engine.undo();
      expect(engine.project.sameContent(project), isTrue);
    },
  );
  test(
    'two wired cutouts own different terminals across sheets and local edits',
    () {
      final p = _blocks();
      final engine = ProjectEngine(p);
      final second = p.pages.last.devices.single;
      final block = second.symbol as PortBlockSpec;
      final denied = second.copyWith(
        symbol: block.copyWith(
          ports: [block.ports.single.copyWith(terminalId: 'one')],
        ),
      );
      expect(
        () => engine.execute([UpdateDevice('s2', denied)]),
        failsWith('cutout_terminal_connected'),
      );
      expect(engine.project, same(p));
      final changed = p.copyWith(
        pages: [
          p.pages.first,
          p.pages.last.copyWith(devices: [denied]),
        ],
      );
      expect(
        () => requireValidProject(changed),
        failsWith('cutout_terminal_connected'),
      );
      expect(
        ProjectResolver(p).functionsOf('card').single.wiringOccurrences,
        2,
      );
    },
  );
  test(
    'shared terminals keep both function IDs, stable distinct keys and wiring',
    () {
      final p = _blocks(shared: true);
      requireValidProject(p);
      final diagnostics = validateProject(
        p,
      ).where((d) => d.code == 'shared_function_terminal');
      expect(diagnostics, hasLength(2));
      for (final d in diagnostics) {
        expect(d.severity, DiagnosticSeverity.warning);
        for (final lang in ['en', 'cs']) {
          expect(d.text.render(lang), contains('pins'));
          expect(d.text.render(lang), contains('other'));
        }
      }
      final findings = ProjectFindings(
        p,
      ).items.where((item) => item.key.code == 'shared_function_terminal');
      expect(findings.map((item) => item.key.terminalId).toSet(), {
        'one',
        'two',
      });
      expect(p.pages.last.wires.single.id, 'w2');
    },
  );
  test(
    'inventory separates draft and reference drawings and hides optional stock',
    () {
      final p = contactProject();
      final model = p.components.single.electrical!;
      final project = p.copyWith(
        sheetProfiles: const [
          SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
        articles: [
          Article(
            id: 'kind',
            name: 'Coil',
            unit: QuantityUnit.piece,
            composition: ArticleComposition(
              functions: [
                ArticleFunctionTemplate(DeviceKind.coil, ['1', '2']),
              ],
            ),
          ),
        ],
        components: [
          ...p.components,
          Component(
            id: 'stock',
            designation: '-K2',
            usage: ComponentUsage.spare,
            articleId: 'kind',
          ),
          const Component(id: 'aux', designation: '-K3', articleId: 'kind'),
        ],
        pages: [
          p.pages.first.copyWith(profileId: 'draft'),
          p.pages.last.copyWith(
            devices: [
              for (final d in p.pages.last.devices)
                if (d.functionId == 'open')
                  d.copyWith(mode: OccurrenceMode.reference)
                else
                  d,
            ],
          ),
        ],
      );
      requireValidProject(project);
      final resolver = ProjectResolver(project);
      final entries = resolver.unplacedFunctions();
      expect(
        {for (final row in entries) row.function!.id: row.placement},
        {
          'coil': FunctionPlacement.draftOnly,
          'open': FunctionPlacement.referenceOnly,
          'reserve': FunctionPlacement.missing,
        },
      );
      final all = resolver.unplacedFunctions(includeReserves: true);
      expect(all.singleWhere((e) => e.reserve).component.id, 'stock');
      expect(
        all.singleWhere((e) => !e.reserve && e.template != null).template!.kind,
        DeviceKind.coil,
      );
      expect(entries.first.function, same(model.functionById('coil')));
    },
  );
  test('matching port counts do not imply a mapping for another symbol', () {
    final f =
        contactProject().components.single.electrical!.functionById('coil')!;
    final ports = definitionFor(DeviceKind.lamp).ports;
    expect(
      () => occurrenceSymbol(f, DeviceKind.lamp, null),
      failsWith('invalid_port_binding'),
    );
    expect(
      () => occurrenceSymbol(f, DeviceKind.lamp, {
        for (final port in ports) port.id: f.terminalIds.first,
      }),
      failsWith('invalid_port_binding'),
    );
    final explicit = {
      ports.first.id: f.terminalIds.last,
      ports.last.id: f.terminalIds.first,
    };
    expect(occurrenceSymbol(f, DeviceKind.lamp, explicit).bindings, explicit);
    expect(
      occurrenceSymbol(f, DeviceKind.coil, null).bindings.values,
      f.terminalIds,
    );
  });
  test(
    'changing a function previews every symbol and preserves terminal and function IDs',
    () {
      final p = contactProject(image: null);
      final d = p.pages.first.devices.single;
      final project = p.copyWith(
        pages: [
          p.pages.first,
          p.pages.last.copyWith(
            devices: [
              ...p.pages.last.devices,
              d.copyWith(
                id: 'ref',
                mode: OccurrenceMode.reference,
                isMainFunction: false,
              ),
            ],
          ),
        ],
      );
      final plan = SymbolReplacementPreview(
        project,
        'control',
        [d.id],
        DeviceKind.lamp,
        changeFunction: true,
      );
      expect(plan.mappings.map((row) => row.device.id), ['dev_coil', 'ref']);
      final engine = ProjectEngine(project)..execute(plan.commands);
      final resolver = ProjectResolver(engine.project);
      final f = resolver.components['relay']!.electrical!.functionById('coil')!;
      expect(f.symbolKind, DeviceKind.lamp);
      expect(f.terminalIds, (d.symbol as BuiltinSymbolSpec).bindings.values);
      for (final item in resolver
          .occurrencesOf('relay')
          .where((o) => o.device.functionId == f.id)) {
        expect(item.device.kind, DeviceKind.lamp);
        expect(
          (item.device.symbol as BuiltinSymbolSpec).bindings.values,
          f.terminalIds,
        );
      }
      engine.undo();
      expect(engine.project.sameContent(project), isTrue);
    },
  );
}

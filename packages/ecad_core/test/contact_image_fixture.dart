// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';

EcadProject contactProject({
  ContactImageSettings? image = const ContactImageSettings(),
  DeviceKind source = DeviceKind.coil,
  double rotation = 0,
  bool mirrored = false,
  bool sameSheet = false,
  bool wide = false,
}) {
  final terminals = <ComponentTerminal>[];
  final functions = <ComponentFunction>[];
  Device add(String id, DeviceKind kind, Vec2 point, List<String> numbers) {
    final pins = definitionFor(kind).ports;
    final ids = [for (final p in pins) '${id}_${p.id}'];
    for (final (i, number) in numbers.indexed) {
      terminals.add(ComponentTerminal(id: ids[i], designation: number));
    }
    functions.add(
      ComponentFunction.fromSymbol(id: id, kind: kind, terminalIds: ids),
    );
    return Device(
      id: 'dev_$id',
      componentId: 'relay',
      functionId: id,
      position: point,
      symbol: BuiltinSymbolSpec(
        kind: kind,
        bindings: {for (final (i, p) in pins.indexed) p.id: ids[i]},
      ),
    );
  }

  final coil = add('coil', source, const Vec2(460, 220), [
    for (final p in definitionFor(source).ports) 'A${p.label}',
  ]).copyWith(
    labels: DeviceLabels(contactImage: image),
    rotation: rotation,
    mirrored: mirrored,
    isMainFunction: true,
  );
  final pole = add('power', DeviceKind.main3, const Vec2(150, 100), [
    for (final n in ['1', '3', '5', '2', '4', '6']) wide ? 'POWER-$n' : n,
  ]);
  final open = add('open', DeviceKind.contactNo, const Vec2(300, 100), [
    '13',
    '14',
  ]);
  final closed = add('closed', DeviceKind.ncOn, const Vec2(800, 100), [
    '25',
    '26',
  ]);
  final change = add(
    'change',
    DeviceKind.contactChangeover,
    const Vec2(950, 100),
    ['31', '32', '34'],
  );
  final extra = add('other', DeviceKind.coil, const Vec2(170, 390), [
    'B1',
    'B2',
  ]);
  add('reserve', DeviceKind.contactNc, Vec2.zero, ['41', '42']);
  final contacts = [extra, change, closed, open, pole];
  return EcadProject(
    id: 'contacts',
    name: 'Contacts',
    documentLanguage: 'en',
    components: [
      Component(
        id: 'relay',
        designation: '-K1',
        electrical: ElectricalModel(terminals: terminals, functions: functions),
      ),
    ],
    pages: [
      Sheet(
        id: 'control',
        number: '1',
        name: 'Coil',
        devices: [coil, if (sameSheet) ...contacts],
      ),
      if (!sameSheet)
        Sheet(id: 'signals', number: '2', name: 'Contacts', devices: contacts),
    ],
  );
}

EcadProject relaySheets(int pairs, int devicesPerPair) {
  final template = contactProject(image: null);
  final relay = template.components.single;
  final model = relay.electrical!;
  final components = <Component>[];
  final pages = <Sheet>[];
  for (var n = 0; n < pairs; n++) {
    final coils = <Device>[], contacts = <Device>[];
    for (var i = 0; i < devicesPerPair; i++) {
      final number = n * devicesPerPair + i + 1;
      final id = 'relay$number';
      String key(String value) => '${id}_$value';
      components.add(
        relay.copyWith(
          id: id,
          designation: '-K$number',
          electrical: ElectricalModel(
            terminals: [
              for (final t in model.terminals) t.copyWith(id: key(t.id)),
            ],
            functions: [
              for (final f in model.functions)
                f.copyWith(
                  id: key(f.id),
                  terminalIds: f.terminalIds.map(key).toList(),
                ),
            ],
          ),
        ),
      );
      for (final page in template.pages) {
        for (final d in page.devices) {
          final symbol = d.symbol as BuiltinSymbolSpec;
          final view = d.copyWith(
            id: key(d.id),
            componentId: id,
            functionId: key(d.functionId),
            symbol: symbol.copyWith(
              bindings: symbol.bindings.map((p, t) => MapEntry(p, key(t))),
            ),
            position: d.position + Vec2(0, i * 440.0),
          );
          (d.isMainFunction ? coils : contacts).add(view);
        }
      }
    }
    for (final devices in [coils, contacts]) {
      final number = pages.length + 1;
      pages.add(
        Sheet(
          id: 'page$number',
          number: '$number',
          name: 'Page $number',
          devices: devices,
          height: devicesPerPair * 450.0 + 200,
        ),
      );
    }
  }
  return EcadProject(
    id: 'large',
    name: 'Relays',
    components: components,
    pages: pages,
  );
}

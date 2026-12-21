// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';

EcadProject relayViews({
  double rotation = 0,
  bool mirrored = false,
  bool wrap = false,
}) {
  final demo = DemoProject.create(language: 'en');
  final relay = demo.components.first;
  final model = relay.electrical!;
  final coil = demo.pages.first.devices.single.copyWith(
    position: const Vec2(460, 320),
    rotation: rotation,
    mirrored: mirrored,
    labels: DeviceLabels(caption: const Vec2(140, -60)),
  );
  final contact = demo.pages[1].devices.first;
  final other = contact.copyWith(
    id: 'other',
    functionId: 'auxiliary',
    position: const Vec2(480, 250),
    symbol: BuiltinSymbolSpec(
      kind: DeviceKind.contactNo,
      bindings: {'in': 't23', 'out': 't24'},
    ),
  );
  return EcadProject(
    id: 'relay',
    name: 'Relay',
    documentLanguage: 'en',
    components: [
      relay.copyWith(
        articleId: null,
        electrical: model.copyWith(
          terminals: [
            ...model.terminals,
            const ComponentTerminal(id: 't23', designation: '23'),
            const ComponentTerminal(id: 't24', designation: '24'),
          ],
          functions: [
            ...model.functions,
            model.functions.last.copyWith(
              id: 'auxiliary',
              terminalIds: ['t23', 't24'],
            ),
          ],
        ),
      ),
    ],
    frameTemplates: [
      FrameTemplates.builtin.copyWith(
        zones: const FrameZones(columns: 2, rows: 2),
      ),
    ],
    pages: [
      Sheet(id: 'control', number: '1', name: 'Control', devices: [coil]),
      Sheet(
        id: 'contacts',
        number: '2',
        name: 'Contacts',
        devices: [other, contact],
      ),
      Sheet(
        id: 'overview',
        number: '2',
        name: 'Overview',
        type: SheetType.singleLine,
        documentCode: 'S',
        structure: StructureContext(locationPath: [wrap ? 'A' * 52 : 'A']),
        devices: [
          contact.copyWith(
            id: 'copy1',
            mode: OccurrenceMode.reference,
            position: const Vec2(710, 300),
          ),
          other.copyWith(
            id: 'copy2',
            mode: OccurrenceMode.reference,
            position: const Vec2(250, 300),
          ),
        ],
      ),
    ],
  );
}

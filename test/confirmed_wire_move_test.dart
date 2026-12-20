// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/schematic_placement.dart';

import 'model_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  test('only the confirmed move may occupy the original wire', () {
    final sheet = Sheet(
      id: 's',
      name: 'Wiring',
      number: '1',
      devices: [
        for (final (id, position) in const [
          ('a', Vec2(300, 150)),
          ('b', Vec2(300, 500)),
          ('f', Vec2(550, 300)),
        ])
          testBuiltin(
            id: id,
            kind: DeviceKind.fuse,
            designation: '-F${id.toUpperCase()}',
            position: position,
          ),
      ],
      wires: [
        Wire(
          id: 'wire',
          from: const TerminalRef(deviceId: 'a', portId: 'out'),
          to: const TerminalRef(deviceId: 'b', portId: 'in'),
        ),
      ],
    );
    final project = testProject(id: 'p', name: 'Wiring', pages: [sheet]);
    final engine = ProjectEngine(project);
    const point = Vec2(300, 300);
    final target = WireInsertion.moveTarget(project, 's', 'f', point)!;
    final ordinary =
        SchematicPreview.nudge(
          project,
          's',
          {'f'},
          const Vec2(-250, 0),
          checkPlacement: checkSchematicPlacement,
        )!;
    expect(ordinary.state, PreviewState.rejected);
    expect(
      () => ordinary.commit(engine),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'symbol_overlap'),
      ),
    );
    expect(engine.project, same(project));
    expect(engine.canUndo, isFalse);
    final confirmed = SchematicPreview(project, 's', [
      MoveIntoWire(target),
    ], checkPlacement: checkSchematicPlacement);
    expect(confirmed.state, PreviewState.proposed);
    expect(confirmed.removed.single.id, 'wire');
    expect(confirmed.added, hasLength(2));
    confirmed.commit(engine);
    expect(engine.project.pages.single.deviceById('f')!.position, point);
    expect(engine.project.pages.single.wires, hasLength(2));
    expect(engine.undoHistory, hasLength(1));
  });

  test('wire split prompts and stale target errors follow the language', () {
    expect(translations('cs').confirmWireSplit, contains('Rozdělit vodič'));
    expect(translations('en').confirmWireSplit, contains('Split the wire'));
    expect(Msg.wireCutChanged.render('cs'), contains('Vyberte úsek'));
    expect(Msg.wireCutChanged.render('en'), contains('Select the segment'));
    expect(translations('cs').connectionChangeRejected, contains('zamítnuta'));
    expect(translations('en').connectionChangeRejected, contains('rejected'));
    expect(translations('cs').routeCheckPending, contains('ověření'));
    expect(translations('en').routeCheckPending, contains('verification'));
  });
}

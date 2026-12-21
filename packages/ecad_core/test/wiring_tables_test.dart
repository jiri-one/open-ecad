// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'cable_fixture.dart';
import 'potential_scene.dart';
import 'support.dart';
import 'wire_property_scene.dart';

Sheet _sheet(BomReportKind kind) => Sheet(
  id: 'list',
  number: '2',
  name: 'Report',
  type: SheetType.billOfMaterials,
  report: BomTableSpec(kind: kind),
);

ReportData _csv(EcadProject project, BomReportKind kind) {
  final sheet = _sheet(kind).copyWith(number: 'R');
  final p = project.copyWith(pages: [...project.pages, sheet]);
  return buildReport(p, sheet, forCsv: true);
}

void main() {
  test('wiring rows agree after a direct read and round trip', () {
    final p = terminalProject(const {'a': Vec2(200, 150), 'b': Vec2(200, 350)});
    final before = jsonEncode(p);
    for (final kind in BomReportKind.wiringReports) {
      final table = buildWiringTable(p, kind);
      expect(buildWiringTable(p, kind), same(table));
      expect(
        table.rows.map((r) => r.sourceKey).toSet(),
        hasLength(table.rows.length),
      );
      for (final row in table.rows) {
        expect(row.cells, hasLength(table.columns.length));
      }
      final sheet = _sheet(kind);
      final withPage = p.copyWith(pages: [...p.pages, sheet]);
      final decoded = EcadProject.fromJson(jsonDecode(jsonEncode(withPage)));
      expect(decoded.sameContent(withPage), isTrue);
      final report = buildReport(decoded, decoded.pages.last);
      expect(report.spec.kind, kind);
      expect(report.columns, table.columns);
      expect(
        report.rows.map((r) => r.toJson()),
        table.rows.map((r) => r.toJson()),
      );
      expect(report.rows.clear, throwsUnsupportedError);
    }
    expect(jsonEncode(p), before);
  });

  test('one edit changes the report source and undo restores it', () {
    final p = contactProject();
    final list = _sheet(BomReportKind.articles);
    final project = p.copyWith(pages: [...p.pages, list]);
    final engine = ProjectEngine(project);
    final edit = UpdateSheet(_sheet(BomReportKind.terminals));
    engine.execute([edit]);
    final current = engine.project;
    expect(current.sameContent(project), isFalse);
    expect(buildReport(current, current.pages.last).rows, hasLength(4));
    engine.undo();
    expect(engine.project.sameContent(project), isTrue);
    engine.redo();
    expect(engine.project.sameContent(current), isTrue);
    final locked = ProjectEngine(
      p.copyWith(pages: [...p.pages, list.copyWith(locked: true)]),
    );
    expect(() => locked.execute([edit]), throwsA(isA<EcadException>()));
  });

  test(
    'one path keeps both colours and the original numeric cross-section',
    () {
      final p = propertyRun(otherColor: 'BU').copyWith(documentLanguage: 'cs');
      const kind = BomReportKind.wiring;
      final row = buildWiringTable(p, kind).rows.single;
      expect(row.cells.take(2), unorderedEquals(['-west:port', '-east:port']));
      expect(row.cells[4], '2,5');
      expect(
        row.cells[5],
        allOf(contains('Rozpor'), contains('BN'), contains('BU')),
      );
      expect(row.cells.skip(6), ['Lighting', 'Ručně', '198,0 (odhad)']);
      final csv = _csv(p, kind).rows.single;
      expect(csv.cells, row.cells);
      final mixed = propertyRun(
        automatic: true,
      ).copyWith(documentLanguage: 'en');
      final cells = buildWiringTable(mixed, kind).rows.single.cells;
      expect(cells[7], 'Mixed');
      expect(cells.last, contains('estimate'));
    },
  );

  test('terminal levels, mates, bridges and free points stay distinct', () {
    final p = contactProject(linked: true).copyWith(documentLanguage: 'en');
    final engine = ProjectEngine(p);
    final index = TerminalStripIndex(p);
    engine.execute(index.addLevel(p.components.first.id, 2).commandsFor(p));
    final rows = buildWiringTable(engine.project, BomReportKind.terminals).rows;
    expect(rows, hasLength(5));
    expect(rows.first.cells[4], allOf(contains('Plug-in'), contains('-X1:2')));
    expect(rows[1].cells.take(3), ['-X1:1@2', '1', '2']);
    expect(rows[1].cells[4], isEmpty);
    expect(rows[1].cells[6], 'Unplaced');
    expect(
      rows.skip(3).map((r) => r.cells.first),
      unorderedEquals(rows.skip(3).map((r) => r.cells[4])),
    );
    final points = buildWiringTable(
      engine.project,
      BomReportKind.connectionPoints,
    );
    expect(points.rows, hasLength(7));
    expect(points.rows.map((r) => r.cells[2]), everyElement('Free'));
    final labels = buildWiringTable(engine.project, BomReportKind.labels);
    final tier = labels.rows.singleWhere((r) => r.cells[1] == '1@2');
    expect(tier.cells[2], '-X1:1@2');
    expect(tier.cells[3], isEmpty);
  });

  test('one row per physical net keeps conflicting names and their scopes', () {
    final p = potentialChain([
      DeviceKind.breaker,
      DeviceKind.fuse,
    ], other: 'Other').copyWith(documentLanguage: 'en');
    final rows = buildWiringTable(p, BomReportKind.potentials).rows;
    expect(rows, hasLength(3));
    final conflict = rows.firstWhere(
      (r) => r.cells.first.startsWith('Conflict'),
    );
    expect(conflict.cells.first, allOf(contains('Supply'), contains('Other')));
    expect(conflict.cells[1].split(' / '), unorderedEquals(['A', 'B']));
    expect(conflict.cells[2], isNotEmpty);
    expect(conflict.cells[3], isNotEmpty);
  });

  test('only explicit material quantities and cable targets are reported', () {
    final p = cableProject().copyWith(documentLanguage: 'cs');
    const kind = BomReportKind.mountingMaterials;
    final materials = buildWiringTable(p, kind);
    expect(materials.rows, hasLength(2));
    final cable = materials.rows.singleWhere(
      (r) => r.sourceKey == 'material:run',
    );
    expect(cable.cells.skip(3), [
      '2,375',
      'm',
      'Flexible',
      '4',
      '-W1',
      'Bench',
    ]);
    final demo = DemoProject.create(language: 'en');
    final csv = _csv(demo, kind);
    final unknown = csv.rows.singleWhere(
      (r) => r.sourceKey == 'material:material_unknown',
    );
    expect(unknown.cells[3], 'unspecified');
    final labels = buildWiringTable(p, BomReportKind.labels);
    expect(labels.columns, isNot(contains('Množství')));
    final ends = labels.rows.where((r) => r.cells.first == 'Konec vodiče');
    expect(
      ends.map((r) => r.cells[1]),
      unorderedEquals(['-W1:port', '-B2:port']),
    );
    expect(
      ends.map((r) => r.cells[2]),
      unorderedEquals(ends.map((r) => r.cells[1])),
    );
  });

  test('cable CSV translates the shield and every unused core', () {
    final source = cableProject();
    final index = CableAssignments(source);
    final rows = testCable.cable!.editableRows();
    final edit = index.preview(testCable.id, [
      rows.first.assign(index.connection('link')),
      ...rows.skip(1),
    ], shield: ShieldTermination.both);
    final e = ProjectEngine(source)..execute(edit.commandsFor(source));
    for (final (language, shield, free) in [
      ('cs', 'Na obou koncích', 'Volné'),
      ('en', 'At both ends', 'Free'),
    ]) {
      final p = e.project.copyWith(documentLanguage: language);
      final cables = _csv(p, BomReportKind.cables).rows;
      expect(cables.single.cells.last, shield);
      expect(cables.single.cells[3], '1');
      final cores = _csv(p, BomReportKind.cableCores).rows;
      expect(cores, hasLength(4));
      expect(cores.first.cells[2], isNot(free));
      expect(cores.skip(1).map((r) => r.cells[2]), everyElement(free));
    }
  });

  test('CSV uses the document language for all wiring kinds', () {
    for (final source in [
      contactProject(linked: true),
      propertyRun(otherColor: 'BU'),
      cableProject(),
      DemoProject.create(),
    ]) {
      for (final kind in BomReportKind.wiringReports) {
        for (final language in ['cs', 'en']) {
          final p = source.copyWith(documentLanguage: language);
          final table = buildWiringTable(p, kind);
          final csv = _csv(p, kind);
          expect(csv.columns, table.columns);
          expect(csv.rows.map((r) => r.cells), table.rows.map((r) => r.cells));
        }
      }
    }
  });
}

// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-model/src/frame/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'dart:convert';
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

FrameGeometry _layout(EcadProject project, Sheet sheet) =>
    layoutFrameGeometry(sheet.paperSizeMm, resolveSheetFrame(project, sheet));

void main() {
  test(
    'a printed division survives the sheet conversion without moving nearby devices',
    () {
      final sheet = Sheet(
        id: 'edge',
        number: '13',
        name: 'Edge',
        width: 1200,
        height: 900,
        paperSizeMm: const SizeMm(width: 210, height: 297),
        frame: const FrameChoice.inherit(titleBlock: false),
      );
      final template = FrameTemplates.builtin.copyWith(
        marginsMm: const FrameMargins(left: 10, top: 10, right: 22, bottom: 10),
        zones: const FrameZones(columns: 5, rows: 4),
      );
      final project = EcadProject(
        id: 'p',
        name: 'Boundary',
        pages: [sheet],
        frameTemplates: [template],
      );
      final layout = _layout(project, sheet);
      expect(
        layout.zoneLabelSlots.firstWhere((s) => s.id == 'zone.top.2').rectMm.x,
        81.2,
      );
      String label(double x) =>
          frameAddress(project, sheet, Vec2(x, 200))!.label;
      expect(label(464), 'B3');
      expect(label(464 - 1e-6), 'B2');
      expect(label(464 + 1e-6), 'B3');
    },
  );

  test('reject a printed column too narrow even for the minimum font', () {
    final frame = FrameTemplates.builtin.copyWith(
      zones: const FrameZones(columns: 100, rows: 4),
    );
    expect(
      () => layoutFrameGeometry(
        SizeMm.a3Landscape,
        ResolvedFrame(frame, columnOffset: 999),
      ),
      throwsA(
        isA<EcadException>().having(
          (e) => e.code,
          'code',
          'invalid_frame_layout',
        ),
      ),
    );
  });

  test('printed strips and addresses share the same divisions and corners', () {
    final s = Sheet(id: 's', name: 'Supply', number: '21');
    final p = EcadProject(id: 'drawing', name: 'Frame', pages: [s]);
    final layout = _layout(p, s);
    final grid = layout.grid!;
    expect((grid.columns, grid.rows), (10, 7));
    String address(double x, double y) => grid.atMm(Vec2(x, y)).label;
    expect(address(0, 0), 'A1');
    expect(address(49.9999, 48.4999), 'A1');
    expect(address(50, 48.5), 'B2');
    expect(address(50.0001, 48.5001), 'B2');
    expect(address(430, 300), 'G10');
    final transform = SheetTransform(s);
    String? unclamped(double x, double y) =>
        frameAddress(
          p,
          s,
          transform.fromPaperMm(Vec2(x, y)),
          clamp: false,
        )?.label;
    expect(unclamped(10, 10), 'A1');
    expect(unclamped(410, 287), 'G10');
    expect(unclamped(10 - 1e-6, 10), isNull);
    expect(unclamped(10, 10 - 1e-6), isNull);
    expect(unclamped(410 + 1e-6, 287), isNull);
    expect(unclamped(410, 287 + 1e-6), isNull);
    for (final slot in layout.zoneLabelSlots) {
      final r = slot.rectMm;
      final point = SheetTransform(
        s,
      ).fromPaperMm(Vec2(r.x + r.width / 2, r.y + r.height / 2));
      final ref = frameAddress(p, s, point)!;
      expect(
        slot.text,
        slot.id.contains('top') || slot.id.contains('bottom')
            ? '${ref.column}'
            : ref.row,
      );
    }
    expect(layout.zoneLabelSlots, hasLength(34));
    expect(
      layout.strokesMm.any((l) => l.fromMm.x == 50 && l.toMm.y == 10),
      isTrue,
    );
  });

  test('portrait, custom margins, omitted row letters and disabled strips', () {
    final t = FrameTemplates.builtin.copyWith(
      marginsMm: const FrameMargins(left: 30, top: 15, right: 10, bottom: 22),
      zones: const FrameZones(columns: 4, rows: 25),
    );
    final s = Sheet(
      id: 'p',
      name: 'Portrait',
      number: '1',
      paperSizeMm: const SizeMm(width: 210, height: 297),
      frame: const FrameChoice.inherit(titleBlock: false),
    );
    final p = EcadProject(
      id: 'p',
      name: 'Drawing',
      frameTemplates: [t],
      pages: [s],
    );
    final grid = _layout(p, s).grid!;
    expect(
      [
        for (final i in [7, 8, 12, 13, 23, 24]) grid.row(i),
      ],
      ['H', 'J', 'N', 'P', 'Z', 'AA'],
    );
    expect(grid.atMm(const Vec2(72.499, 15)).column, 1);
    expect(grid.atMm(const Vec2(72.5, 15)).column, 2);
    for (final frame in [
      const FrameChoice.none(),
      const FrameChoice.inherit(zones: false, titleBlock: false),
    ]) {
      final off = s.copyWith(frame: frame);
      expect(frameAddress(p, off, Vec2.zero), isNull);
      expect(_layout(p, off).zoneLabelSlots, isEmpty);
    }
  });

  test(
    'numbering skips sheets without strips and counts mixed templates once',
    () {
      final common = FrameTemplates.builtin;
      final small = common.copyWith(
        id: 'small',
        zones: const FrameZones(columns: 3, rows: 5),
      );
      final pages = [
        for (final (i, code) in ['X', 'X', 'X', 'X', 'Y'].indexed)
          Sheet(
            id: 's$i',
            name: 'Page',
            number: '$i',
            structure: StructureContext(
              functionPath: [code],
              locationPath: [i == 3 ? 'L2' : 'L1'],
            ),
            frame: switch (i) {
              0 => const FrameChoice.template('small'),
              1 => const FrameChoice.none(),
              _ => const FrameChoice.inherit(),
            },
          ),
      ];
      for (final (mode, values) in [
        (FrameNumbering.sheet, [1, null, 1, 1, 1]),
        (FrameNumbering.project, [1, null, 4, 14, 24]),
        (FrameNumbering.function, [1, null, 4, 14, 1]),
        (FrameNumbering.location, [1, null, 4, 1, 1]),
        (FrameNumbering.product, [1, null, 4, 1, 1]),
      ]) {
        final p = EcadProject(
          id: 'p',
          name: 'Numbering',
          pages: pages,
          frameTemplates: [
            common.copyWith(zones: common.zones.copyWith(numbering: mode)),
            small,
          ],
        );
        final loaded = EcadProject.fromJson(jsonDecode(jsonEncode(p)));
        for (final (i, s) in loaded.pages.indexed) {
          expect(frameAddress(loaded, s, Vec2.zero)?.column, values[i]);
          expect(_layout(loaded, s).grid?.column(0), values[i]?.toString());
        }
        final reversed = p.copyWith(pages: pages.reversed.toList());
        expect(frameAddress(reversed, pages.last, Vec2.zero)?.column, 1);
      }
    },
  );
}

// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-canvas/src/{coords,key_cursor}/tests.rs and
// openecraft-core/src/arrange/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

void main() {
  final sheet = Sheet(
    id: 'panel',
    name: 'Panel',
    number: '9',
    width: 600,
    height: 410,
    paperSizeMm: const SizeMm(width: 300, height: 205),
  );
  const origin = Vec2(26, 42), last = Vec2(120, 250);
  const right = Vec2(1, 0), down = Vec2(0, 1);
  final coords = SheetCoordinates(sheet, grid: 12, base: origin);
  test('typed points use physical lengths and the indicated origin', () {
    expect(coords.parse('3,5'), const Vec2(32, 52));
    expect(coords.parse('  3.25 , -2.5  '), const Vec2(32.5, 37));
    expect(coords.parse('3.25 -2.5', last: last), const Vec2(32.5, 37));
    expect(coords.parse(' @ 3.25;-2.5', last: last), const Vec2(126.5, 245));
    expect(coords.parse(' ! 3.25,2.5', last: last), const Vec2(6.5, 5));
    expect(coords.parse('8<90'), const Vec2(26, 26));
    expect(coords.parse('@ 7 < 180', last: last), const Vec2(106, 250));
    expect(coords.parse('!2<-90'), const Vec2(0, 4));
    expect(coords.parse('!2<45')!.length, closeTo(4, 1e-10));
    expect(SheetCoordinates(sheet, grid: 12).parse('1e1 4'), const Vec2(20, 8));
  });

  test('decimal commas work with distinct axis and angle separators', () {
    expect(coords.parse('12,5 7,5'), const Vec2(51, 57));
    expect(coords.parse('!3,25; -2,5'), const Vec2(6.5, -5));
    expect(coords.parse('@3,25 5', last: last), const Vec2(126.5, 260));
    expect(coords.parse('!1,25<90,0'), const Vec2(0, -2.5));
    expect(coords.parse('1<2,3'), coords.parse('1<2.3'));
    expect(coords.parse('3, 5'), const Vec2(32, 52));
    expect(coords.parse('3,5'), const Vec2(32, 52));
    final previous = Languages.current;
    addTearDown(() => Languages.current = previous);
    Languages.current = 'cs';
    expect(SheetCoordinates.shown(-.002), '0,00');
    expect(SheetCoordinates.shown(-.009), '-0,01');
    Languages.current = 'en';
    expect(SheetCoordinates.shown(-.009), '-0.01');
  });

  test(
    'incomplete, ambiguous and non-finite coordinates cannot reach the sheet',
    () {
      for (final input in [
        '@5 2',
        '@7<90',
        '!',
        '',
        '3',
        '2 3 4',
        '12,5,7,5',
        '3,,7',
        '1,,',
        '0<',
        '1<2,3,4',
        '3,NaN',
        '-Infinity 8',
        '1e888 6',
        '5<Infinity',
        '1e6 0',
        '1e38<0',
      ]) {
        expect(coords.parse(input), isNull, reason: input);
      }
      expect(coords.contains(coords.parse('!-1,2')!), isFalse);
    },
  );

  test(
    'grid display and custom increments leave typed millimetres unchanged',
    () {
      expect(coords.relative(const Vec2(50, 36)), const Vec2(12, -3));
      expect(
        coords.relative(const Vec2(50, 36), gridUnits: true),
        const Vec2(2, -.5),
      );
      final noGrid = SheetCoordinates(sheet, grid: 0, base: origin);
      expect(
        noGrid.relative(const Vec2(50, 36), gridUnits: true),
        const Vec2(12, -3),
      );
      expect(
        noGrid.start(pointer: const Vec2(13.5, 999)),
        const Vec2(13.5, 410),
      );
      expect(noGrid.step(last, right), last);
      expect(SheetCoordinates.shown(-.002), '0.00');
      expect(SheetCoordinates.shown(-.009), '-0.01');
      expect(SheetCoordinates.shown(-0.0, decimals: 0), '0');
      for (final step in [null, 0.0, -2.0, double.nan, double.infinity]) {
        expect(
          SheetCoordinates(sheet, grid: 12, incrementMm: step).increment,
          12,
        );
      }
      expect(SheetCoordinates(sheet, grid: 12, incrementMm: .25).increment, .5);
    },
  );

  test('start takes pointer, then last, then centre on the base lattice', () {
    expect(
      coords.start(pointer: const Vec2(43, 54), last: last),
      const Vec2(38, 54),
    );
    expect(coords.start(last: last), const Vec2(122, 246));
    expect(coords.start(), const Vec2(302, 210));
    expect(coords.start(pointer: const Vec2(-1, 470)), const Vec2(2, 402));
  });

  test('a step blocked by the edge leaves the lattice unchanged', () {
    const at = Vec2(590, 402);
    expect(coords.step(at, right), at);
    expect(coords.step(at, down), at);
    expect(coords.step(at, -down), const Vec2(590, 390));
    expect(coords.step(at, -right), const Vec2(578, 402));
    expect(coords.step(const Vec2(588, 0), right), const Vec2(600, 0));
    expect(coords.step(const Vec2(0, 0), -down), Vec2.zero);
  });

  test(
    'directional jumps favour the cone, then the least forward and lateral travel',
    () {
      const p = Vec2(60, 70), horizontal = Vec2(86, 70), side = Vec2(70, 50);
      final targets = [
        p,
        side,
        horizontal,
        const Vec2(70, 79),
        const Vec2(60, 55),
        const Vec2(42, 70),
        const Vec2(60, 103),
      ];
      expect(coords.jump(p, right, targets), horizontal);
      expect(coords.jump(p, -right, targets), const Vec2(42, 70));
      expect(coords.jump(p, -down, targets), const Vec2(60, 55));
      expect(coords.jump(p, down, targets), const Vec2(60, 103));
      expect(coords.jump(p, right, [side]), side);
      expect(
        coords.jump(p, right, [
          p,
          const Vec2(60, 90),
          Vec2.zero,
          const Vec2(611, 70),
        ]),
        p,
      );
      const tie = [Vec2(99, 73), Vec2(99, 67)];
      expect(coords.jump(p, right, tie), tie.last);
      expect(coords.jump(p, right, tie.reversed), tie.last);
    },
  );
}

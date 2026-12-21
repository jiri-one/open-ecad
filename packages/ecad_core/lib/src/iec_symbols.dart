// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
part of 'catalog.dart';

Iterable<List<SymbolDefinition>?> _iecSymbols() sync* {
  final b = _Builder();
  for (final group in [
    _coils,
    _contacts,
    _switches,
    _sensors,
    _protection,
    _loads,
    _meters,
    _power,
    _terminals,
    _electronics,
  ]) {
    group(b);
    yield null;
  }
  yield List.unmodifiable(b.definitions);
}

void _coils(_Builder b) {
  void coil({bool side = false}) {
    b
      ..line(0, -4, 0, -2)
      ..rect(-3, -2, 3, 2)
      ..line(0, 2, 0, 4)
      ..pin(0, -4, 'A1')
      ..pin(0, 4, 'A2');
    if (side) b.rect(-6, -2, -3, 2);
  }

  void relay(DeviceKind kind, void Function() mark) {
    coil(side: true);
    mark();
    b.add(kind, SymbolCategory.coils, 'K');
  }

  coil();
  b.add(DeviceKind.coil, SymbolCategory.coils, 'K');
  coil();
  b
    ..rect(-6, -2, -3, 2, fill: true)
    ..add(DeviceKind.coilOff, SymbolCategory.coils, 'K');
  coil();
  b
    ..line(-3, 2, 3, -2)
    ..add(DeviceKind.valve, SymbolCategory.coils, 'QM');
  void delay() =>
      b
        ..line(-6, -2, -3, 2)
        ..line(-6, 2, -3, -2);
  relay(DeviceKind.coilOn, delay);
  relay(DeviceKind.coilOnOff, () {
    delay();
    b.rect(-6, -2, -4.5, 2, fill: true);
  });
  relay(DeviceKind.coilAc, () => b.text(-4.5, 0, '~', 2.2));
  relay(DeviceKind.coilFast, () => b.line(-6, 0, -3, 0));
  relay(
    DeviceKind.coilLatched,
    () => b.poly([(-3.5, -1.2), (-5.5, 0), (-3.5, 1.2)], closed: true),
  );
  relay(
    DeviceKind.coilLatching,
    () => b.poly([(-5.5, 1), (-4.5, 1), (-4.5, -1), (-3.5, -1)]),
  );
  relay(
    DeviceKind.coilLed,
    () =>
        b
          ..circle(-4.5, 0, 1)
          ..line(-5.2, -.7, -3.8, .7)
          ..line(-5.2, .7, -3.8, -.7),
  );
  relay(
    DeviceKind.coilResonance,
    () =>
        b
          ..line(-5.2, -1.4, -5.2, .4)
          ..line(-3.8, -1.4, -3.8, .4)
          ..arc(-4.5, .4, .7, 0, 180)
          ..line(-4.5, 1.1, -4.5, 2),
  );
  relay(
    DeviceKind.coilThermal,
    () => b.poly([(-5, -2), (-5, -.8), (-4, -.8), (-4, .8), (-5, .8), (-5, 2)]),
  );
  relay(
    DeviceKind.coilIndicator,
    () =>
        b
          ..circle(-4.5, 0, 1)
          ..line(-4.5, -1, -4.5, 1),
  );
  relay(
    DeviceKind.coilFlashing,
    () => b.poly([
      (-5.7, .8),
      (-5.1, .8),
      (-5.1, -.8),
      (-3.9, -.8),
      (-3.9, .8),
      (-3.3, .8),
    ]),
  );
  relay(
    DeviceKind.coilSuppressor,
    () =>
        b
          ..diode(const Vec2(-4.5, 0), const Vec2(0, -1))
          ..line(-4.5, -2, -4.5, 2),
  );
  relay(DeviceKind.coilRemanence, () => b.line(-6, 2, -3, -2));
  relay(DeviceKind.coilPolarized, () => b.rect(-6, -2, -4.5, 2, fill: true));
  relay(
    DeviceKind.coilAcResistant,
    () =>
        b
          ..rect(-6, -2, -3, -1.2, fill: true)
          ..rect(-6, 1.2, -3, 2, fill: true),
  );
  relay(DeviceKind.coilClock, () => b.clock(-4.5, 1.1));

  for (final (kind, t) in [
    (DeviceKind.relayOvervoltage, 'U>'),
    (DeviceKind.relayUndervoltage, 'U<'),
  ]) {
    coil();
    b
      ..rect(-7, -2, -3, 2)
      ..text(-5, 0, t, 1.5)
      ..add(kind, SymbolCategory.coils, 'K');
  }
  coil();
  b
    ..circle(0, 0, 1.6)
    ..text(0, 0, 'M', 1.6)
    ..add(DeviceKind.coilMotorOperator, SymbolCategory.coils, 'Q');
  b
    ..rect(-3, 0, 27, 12)
    ..text(12, 3.8, 'U< U>', 2)
    ..text(12, 8.4, 'f< f>', 2)
    ..row(-4, ['L1', 'L2', 'L3', 'N'], from: 0)
    ..add(DeviceKind.relayGridProtection, SymbolCategory.measuring, 'K');

  for (final kind in [
    DeviceKind.counterPulse,
    DeviceKind.counterPreset,
    DeviceKind.counterReset,
  ]) {
    coil();
    b
      ..rect(3, -2, 6, 2)
      ..circle(4.5, 0, .8);
    if (kind == DeviceKind.counterPreset)
      b
        ..line(6, 0, 7.5, 0)
        ..line(7.5, -1.2, 7.5, 1.2)
        ..text(4.5, -3.2, '0', 1.6);
    if (kind == DeviceKind.counterReset)
      b
        ..line(8, -4, 8, -2)
        ..rect(6, -2, 10, 2)
        ..line(8, 2, 8, 4)
        ..text(8, 0, 'R', 1.6)
        ..pin(8, -4, 'R1')
        ..pin(8, 4, 'R2');
    b.add(kind, SymbolCategory.coils, 'K');
  }
  for (final (kind, stages) in [
    (DeviceKind.counter1stage, 1),
    (DeviceKind.counter2stage, 2),
  ]) {
    b
      ..rect(-4, -4, 12 + stages * 24.0, 4)
      ..text(8, 0, 'n', 2.5)
      ..row(-8, ['A1', 'B1', 'R'], from: -4)
      ..row(8, ['A2'], from: 4)
      ..row(
        8,
        [
          '15',
          '16',
          '18',
          if (stages == 2) ...['25', '26', '28'],
        ],
        x: 16,
        from: 4,
      )
      ..add(kind, SymbolCategory.coils, 'K');
  }
}

void _terminals(_Builder b) {
  for (final kind in [
    DeviceKind.terminal,
    DeviceKind.termPe,
    DeviceKind.termN,
    DeviceKind.termDisc,
    DeviceKind.termFuse,
  ]) {
    if (kind == DeviceKind.termDisc) {
      b
        ..line(0, -4, 0, -2.6)
        ..circle(0, -2, .6)
        ..line(.3, -1.5, 1.4, 1.6)
        ..circle(0, 2, .6)
        ..line(0, 2.6, 0, 4);
    } else if (kind == DeviceKind.termFuse) {
      b
        ..line(0, -4, 0, 4)
        ..rect(-1, -2.6, 1, 2.6);
    } else {
      final terminal = TerminalSymbolGeometry(
        sides: const {PortSide.top, PortSide.bottom},
      );
      for (final arm in terminal.arms) {
        b.line(
          arm.start.x / _scale,
          arm.start.y / _scale,
          arm.end.x / _scale,
          arm.end.y / _scale,
        );
      }
      b.circle(0, 0, terminal.radius / _scale);
      if (kind == DeviceKind.termPe)
        b
          ..line(-1.6, -1.6, -.7, -.7)
          ..line(-1.6, 1.6, -.7, .7);
      if (kind == DeviceKind.termN) b.line(-.7, 0, .7, 0);
    }
    b
      ..pin(0, -4, '1', 'top')
      ..pin(0, 4, '2', 'bottom');
    b.add(kind, SymbolCategory.terminals, 'X');
  }
  b
    ..line(-4, -4, -4, -2)
    ..line(4, -4, 4, -2)
    ..line(-4, -2, 4, -2)
    ..line(0, -2, 0, -1)
    ..circle(0, 0, 1)
    ..line(0, 1, 0, 2)
    ..line(-4, 2, 4, 2)
    ..line(-4, 2, -4, 4)
    ..line(4, 2, 4, 4)
    ..pin(-4, -4, '1', 'top')
    ..pin(4, -4, '2', 'bottom')
    ..pin(-4, 4, '3', 'left')
    ..pin(4, 4, '4', 'right')
    ..add(DeviceKind.termFour, SymbolCategory.terminals, 'X');

  b
    ..line(0, -4, 0, -1.6)
    ..arc(0, 0, 1.6, 180, 360)
    ..rect(-.5, -.8, .5, 1.6, fill: true)
    ..line(0, 1.6, 0, 4)
    ..pair('1', '1')
    ..add(DeviceKind.plugPair, SymbolCategory.plugs, 'X');
  b
    ..rect(-.5, -1.6, .5, .8, fill: true)
    ..line(0, .8, 0, 4)
    ..pin(0, 4, '1')
    ..add(DeviceKind.plugM, SymbolCategory.plugs, 'X');
  b
    ..line(0, -4, 0, -1.6)
    ..arc(0, 0, 1.6, 180, 360)
    ..pin(0, -4, '1')
    ..add(DeviceKind.plugF, SymbolCategory.plugs, 'X');

  for (final (kind, address, input, analog) in [
    (DeviceKind.plcIn, 'I0.0', true, false),
    (DeviceKind.plcOut, 'Q0.0', false, false),
    (DeviceKind.plcAi, 'IW64', true, true),
    (DeviceKind.plcAo, 'QW64', false, true),
  ]) {
    final y = input ? 4.8 : -4.8;
    b
      ..line(0, input ? -4 : 4, 0, 0)
      ..rect(-5, input ? 0 : -6, 5, input ? 6 : 0);
    if (analog) {
      b.poly([(-4.4, y), (-3.9, y - .6), (-3.4, y), (-2.9, y + .6), (-2.4, y)]);
    } else if (input) {
      b.poly([(-5, 0), (-3.5, 1.5), (-5, 3)]);
    } else {
      b.poly([(-3.5, -6), (-5, -4.5), (-3.5, -3)]);
    }
    b
      ..text(0, input ? 3.2 : -2.8, address, 2)
      ..pin(0, input ? -4 : 4, address, 'io')
      ..add(kind, SymbolCategory.plc, 'A');
  }

  const channels = ['0', '1', '2', '3', '4', '5', '6', '7'];
  for (final input in [true, false]) {
    b
      ..rect(-4, -6, 60, 6)
      ..text(28, 0, input ? 'DI 8 x 24 V DC' : 'DO 8 x 24 V DC 0.5 A', 2.5)
      ..row(-12, input ? channels : ['L+', 'M'], from: -6)
      ..row(12, input ? ['L+', 'M'] : channels, from: 6)
      ..add(
        input ? DeviceKind.plcDi8 : DeviceKind.plcDo8,
        SymbolCategory.plc,
        'A',
      );
  }

  for (final (kind, value) in [
    (DeviceKind.potL1, 'L1'),
    (DeviceKind.potL2, 'L2'),
    (DeviceKind.potL3, 'L3'),
    (DeviceKind.potN, 'N'),
    (DeviceKind.potPe, 'PE'),
    (DeviceKind.pot24, '+24V'),
    (DeviceKind.pot0v, '0V'),
    (DeviceKind.pot, 'P1'),
  ]) {
    b
      ..line(0, 0, 0, 4)
      ..poly([(-1.2, 0), (1.2, 0), (0, 2)], fill: true)
      ..pin(0, 4, value, 'out')
      ..add(kind, SymbolCategory.potentials, '', defaultLabel: value);
  }
  b
    ..line(0, -4, 0, 0)
    ..line(-2.5, 0, 2.5, 0)
    ..line(-1.6, 1, 1.6, 1)
    ..line(-.7, 2, .7, 2)
    ..pin(0, -4, 'PE', 'in')
    ..add(DeviceKind.earth, SymbolCategory.potentials, '', defaultLabel: 'PE');
  b
    ..line(0, 0, 0, 2.6)
    ..poly([(-1.5, 1.2), (0, 2.7), (1.5, 1.2)])
    ..pin(0, 0, '1', 'in')
    ..add(DeviceKind.intr, SymbolCategory.potentials, '', defaultLabel: '1');
}

void _sensors(_Builder b) {
  void add(DeviceKind kind) => b.add(kind, SymbolCategory.sensors, 'B');
  void inductive() => b.winding(-1, 2, 2);
  void capacitive() =>
      b
        ..line(-1, 1.4, 3, 1.4)
        ..line(-1, 2.6, 3, 2.6);
  void touch() =>
      b
        ..circle(1, 2.2, 1)
        ..circle(1, 2.2, .3, fill: true);
  void retro() =>
      b
        ..line(-1, 1.4, 3, 1.4)
        ..arrow(3.4, 1.4, 1, 0, .8)
        ..line(3, 3, -.6, 3)
        ..arrow(-1, 3, -1, 0, .8)
        ..line(4.4, .8, 4.4, 3.6);
  void diffuse() =>
      b
        ..line(-1, 1.4, 3, 1)
        ..arrow(3.4, 1, 1, -.1, .8)
        ..line(3, 2.6, -.6, 3.2)
        ..arrow(-1, 3.3, -1, .15, .8);
  void receiver() =>
      b
        ..line(4, 2.2, -.6, 2.2)
        ..arrow(-1, 2.2, -1, 0, .8);
  void transmitter() =>
      b
        ..line(-1, 2.2, 3.6, 2.2)
        ..arrow(4, 2.2, 1, 0, .8);
  void magnet() => b.rect(.2, 1, 1.8, 3.4, fill: true);
  for (final (kind, outputs, mark) in [
    (DeviceKind.proxInd2, 0, inductive),
    (DeviceKind.proxInd3, 1, inductive),
    (DeviceKind.proxCap2, 0, capacitive),
    (DeviceKind.proxCap3, 1, capacitive),
    (DeviceKind.proxMag, 1, magnet),
    (DeviceKind.touch2, 0, touch),
    (DeviceKind.touch3, 1, touch),
    (DeviceKind.photoRetro3, 1, retro),
    (DeviceKind.photoRetro4, 2, retro),
    (DeviceKind.photoDiffuse3, 1, diffuse),
    (DeviceKind.photoDiffuse4, 2, diffuse),
    (DeviceKind.photoTx, 0, transmitter),
    (DeviceKind.photoRx3, 1, receiver),
    (DeviceKind.photoRx4, 2, receiver),
  ]) {
    b
      ..rect(-3, -5, 8, 5)
      ..poly([(1, -3.8), (2.6, -2.2), (1, -.6), (-.6, -2.2)], closed: true);
    mark();
    b
      ..line(0, -8, 0, -5)
      ..line(0, 5, 0, 8)
      ..pin(0, -8, 'BN');
    if (outputs > 0) {
      b
        ..line(8, 0, 12, 0)
        ..line(5, 0, 6, 0)
        ..line(6, 0, 7.4, -1.2)
        ..line(7.4, 0, 8, 0)
        ..pin(12, 0, 'BK');
      if (outputs == 2)
        b
          ..line(8, 4, 12, 4)
          ..pin(12, 4, 'WH');
    } else if (kind != DeviceKind.photoTx) {
      b
        ..line(5, -2, 6, -2)
        ..line(6, -2, 7.4, -3.2);
    }
    b.pin(0, 8, 'BU');
    add(kind);
  }
  for (final kind in [DeviceKind.photoThru3, DeviceKind.photoThru4]) {
    b
      ..rect(-3, -5, 4, 5)
      ..poly([(.5, -3.8), (2.1, -2.2), (.5, -.6), (-1.1, -2.2)], closed: true)
      ..line(-1.5, 2.2, 2.6, 2.2)
      ..arrow(3, 2.2, 1, 0, .8)
      ..line(0, -8, 0, -5)
      ..line(0, 5, 0, 8)
      ..pin(0, -8, 'BN1')
      ..pin(0, 8, 'BU1')
      ..rect(5, -5, 16, 5)
      ..poly([(9, -3.8), (10.6, -2.2), (9, -.6), (7.4, -2.2)], closed: true)
      ..line(12, 2.2, 7.4, 2.2)
      ..arrow(7, 2.2, -1, 0, .8)
      ..line(8, -8, 8, -5)
      ..line(8, 5, 8, 8)
      ..pin(8, -8, 'BN2')
      ..pin(8, 8, 'BU2')
      ..line(16, 0, 20, 0)
      ..line(13, 0, 14, 0)
      ..line(14, 0, 15.4, -1.2)
      ..pin(20, 0, 'BK');
    if (kind == DeviceKind.photoThru4)
      b
        ..line(16, 4, 20, 4)
        ..pin(20, 4, 'WH');
    add(kind);
  }
  b
    ..rect(-4, -4, 20, 4)
    ..text(8, 0, 'θ', 2.5);
  for (final (x, name) in [
    (0.0, 'L'),
    (4.0, 'N'),
    (12.0, 'T1'),
    (16.0, 'T2'),
  ]) {
    b
      ..line(x, -8, x, -4)
      ..pin(x, -8, name);
  }
  b
    ..row(8, ['11', '12', '14'], from: 4)
    ..add(DeviceKind.tempController, SymbolCategory.sensors, 'K');
}

void _electronics(_Builder b) {
  b
    ..line(0, -4, 0, -3)
    ..rect(-1.2, -3, 1.2, 3)
    ..line(0, 3, 0, 4);
  b
    ..pin(0, -4, '1')
    ..pin(0, 4, '2');
  b.add(DeviceKind.res, SymbolCategory.passive, 'R');

  b
    ..line(0, -4, 0, -0.8)
    ..line(-2.5, -0.8, 2.5, -0.8)
    ..line(-2.5, 0.8, 2.5, 0.8)
    ..line(0, 0.8, 0, 4);
  b
    ..pin(0, -4, '1')
    ..pin(0, 4, '2');
  b.add(DeviceKind.cap, SymbolCategory.passive, 'C');

  b
    ..line(0, -4, 0, -1.5)
    ..poly([(-1.8, -1.5), (1.8, -1.5), (0, 1.5)], closed: true);
  b
    ..line(-1.8, 1.5, 1.8, 1.5)
    ..line(0, 1.5, 0, 4);
  b
    ..pin(0, -4, 'A')
    ..pin(0, 4, 'K');
  b.add(DeviceKind.diode, SymbolCategory.semiconductors, 'R');

  b
    ..line(0, -4, 0, -1.5)
    ..poly([(-1.8, -1.5), (1.8, -1.5), (0, 1.5)], closed: true);
  b
    ..line(-1.8, 1.5, 1.8, 1.5)
    ..line(0, 1.5, 0, 4);
  for (final y in <double>[-1.2, 0.4]) {
    b.line(2.2, y, 3.8, y - 1.2);
    b.poly([(3.8, y - 1.2), (3, y - 1), (3.6, y - 0.4)], fill: true);
  }
  b
    ..pin(0, -4, 'A')
    ..pin(0, 4, 'K');
  b.add(DeviceKind.led, SymbolCategory.semiconductors, 'P');

  b
    ..line(0, -4, 0, -3)
    ..line(0, 3, 0, 4);
  for (final y in <double>[-2.25, -0.75, 0.75, 2.25]) {
    b.arc(0, y, 0.75, 270, 450);
  }
  b
    ..pin(0, -4, '1')
    ..pin(0, 4, '2');
  b.add(DeviceKind.inductor, SymbolCategory.passive, 'R');

  b
    ..line(0, -4, 0, -3)
    ..rect(-1.2, -3, 1.2, 3)
    ..line(0, 3, 0, 4);
  b
    ..line(-3.2, 2.6, -2.2, 2.6)
    ..line(-2.2, 2.6, 2.2, -2.6)
    ..text(2.6, 2.4, 'U', 1.6, centered: false);
  b
    ..pin(0, -4, '1')
    ..pin(0, 4, '2');
  b.add(DeviceKind.varistor, SymbolCategory.passive, 'R');

  b
    ..line(0, -4, 0, -3)
    ..rect(-1.2, -3, 1.2, 3)
    ..line(0, 3, 0, 4);
  b
    ..line(4, 0, 1.8, 0)
    ..poly([(1.2, 0), (2.2, -0.6), (2.2, 0.6)], fill: true);
  b
    ..pin(0, -4, '1')
    ..pin(4, 0, '2')
    ..pin(0, 4, '3');
  b.add(DeviceKind.potentiometer, SymbolCategory.passive, 'R');

  void diodeBody() {
    b
      ..line(0, -4, 0, -1.5)
      ..poly([(-1.8, -1.5), (1.8, -1.5), (0, 1.5)], closed: true);
  }

  b
    ..line(0, -4, 0, -0.8)
    ..line(-2.5, -0.8, 2.5, -0.8)
    ..rect(-2.5, 0.6, 2.5, 1.2, fill: true)
    ..line(0, 1.2, 0, 4);
  b.text(2.2, -2.2, '+', 1.8, centered: false);
  b
    ..pin(0, -4, '+')
    ..pin(0, 4, '-');
  b.add(DeviceKind.capPol, SymbolCategory.passive, 'C');

  diodeBody();
  b
    ..line(-1.8, 2.2, -1.8, 1.5)
    ..line(-1.8, 1.5, 1.8, 1.5)
    ..line(1.8, 1.5, 1.8, 0.8)
    ..line(0, 1.5, 0, 4);
  b
    ..pin(0, -4, 'A')
    ..pin(0, 4, 'K');
  b.add(DeviceKind.zener, SymbolCategory.semiconductors, 'R');

  diodeBody();
  b
    ..line(-1.8, 1.5, 1.8, 1.5)
    ..line(0, 1.5, 0, 4);
  for (final y in <double>[-1.6, 0]) {
    b.line(4, y - 1.4, 2.4, y);
    b.arrow(2.2, y + 0.2, -0.75, 0.66, 1.2, width: 5 / 12);
  }
  b
    ..pin(0, -4, 'A')
    ..pin(0, 4, 'K');
  b.add(DeviceKind.photodiode, SymbolCategory.semiconductors, 'B');

  for (final (key, pnp) in [(DeviceKind.npn, false), (DeviceKind.pnp, true)]) {
    b
      ..circle(0, 0, 3.2)
      ..line(-4, 0, -1.2, 0)
      ..line(-1.2, -2, -1.2, 2);
    b
      ..line(-1.2, -0.9, 0, -2.2)
      ..line(0, -2.2, 0, -4)
      ..line(-1.2, 0.9, 0, 2.2)
      ..line(0, 2.2, 0, 4);
    if (pnp) {
      b.arrow(-1.1, 1, -0.68, -0.73, 1.2, width: 5 / 12);
    } else {
      b.arrow(0, 2.2, 0.68, 0.73, 1.2, width: 5 / 12);
    }
    b
      ..pin(-4, 0, 'B')
      ..pin(0, -4, 'C')
      ..pin(0, 4, 'E');
    b.add(key, SymbolCategory.semiconductors, 'K');
  }
  b
    ..circle(0, 0, 3.2)
    ..line(-4, 0, -1.8, 0)
    ..line(-1.8, -1.8, -1.8, 1.8);
  for (final (y0, y1) in <(double, double)>[(-2, -1), (-0.5, 0.5), (1, 2)]) {
    b.line(-1, y0, -1, y1);
  }
  b
    ..line(-1, -1.5, 0, -1.5)
    ..line(0, -1.5, 0, -4)
    ..line(-1, 1.5, 0, 1.5)
    ..line(0, 1.5, 0, 4)
    ..line(-0.6, 0, 0, 0)
    ..line(0, 0, 0, 1.5);
  b.arrow(-1, 0, -1, 0, 1.2, width: 5 / 12);
  b
    ..pin(-4, 0, 'G')
    ..pin(0, -4, 'D')
    ..pin(0, 4, 'S');
  b.add(DeviceKind.nmos, SymbolCategory.semiconductors, 'K');

  diodeBody();
  b
    ..line(-1.8, 1.5, 1.8, 1.5)
    ..line(0, 1.5, 0, 4)
    ..line(0.9, 1.5, 4, 4);
  b
    ..pin(0, -4, 'A')
    ..pin(0, 4, 'K')
    ..pin(4, 4, 'G');
  b.add(DeviceKind.thyristor, SymbolCategory.semiconductors, 'Q');

  b
    ..line(0, -4, 0, -1.5)
    ..line(-2.6, -1.5, 2.6, -1.5)
    ..line(-2.6, 1.5, 2.6, 1.5)
    ..line(0, 1.5, 0, 4);
  b
    ..poly([(-2.6, -1.5), (0, -1.5), (-1.3, 1.5)], closed: true)
    ..poly([(0, 1.5), (2.6, 1.5), (1.3, -1.5)], closed: true);
  b.line(1.3, 1.5, 4, 4);
  b
    ..pin(0, -4, 'A1')
    ..pin(0, 4, 'A2')
    ..pin(4, 4, 'G');
  b.add(DeviceKind.triac, SymbolCategory.semiconductors, 'Q');

  b
    ..line(0, -4, 0, -3)
    ..rect(-1.2, -3, 1.2, 3)
    ..line(0, 3, 0, 4);
  b
    ..line(-3.2, 2.6, -2.2, 2.6)
    ..line(-2.2, 2.6, 2.2, -2.6)
    ..text(2, 2.4, '-t°', 1.4, centered: false);
  b
    ..pin(0, -4, '1')
    ..pin(0, 4, '2');
  b.add(DeviceKind.ntc, SymbolCategory.passive, 'R');

  b
    ..line(0, -4, 0, -3)
    ..rect(-1.2, -3, 1.2, 3)
    ..line(0, 3, 0, 4);
  for (final y in <double>[-2.2, -0.4]) {
    b.line(4, y - 1.4, 2, y);
    b.arrow(1.8, y + 0.2, -0.75, 0.66, 1.2, width: 5 / 12);
  }
  b
    ..pin(0, -4, '1')
    ..pin(0, 4, '2');
  b.add(DeviceKind.ldr, SymbolCategory.passive, 'R');

  b
    ..dash(-7, -5.5, 7, -5.5)
    ..dash(7, -5.5, 7, 5.5)
    ..dash(7, 5.5, -7, 5.5)
    ..dash(-7, 5.5, -7, -5.5);
  b
    ..line(-4, -8, -4, -1.5)
    ..poly([(-5.8, -1.5), (-2.2, -1.5), (-4, 1.5)], closed: true)
    ..line(-5.8, 1.5, -2.2, 1.5)
    ..line(-4, 1.5, -4, 8);
  for (final y in <double>[-1.2, 0.6]) {
    b.line(-1.6, y, 0.6, y);
    b.arrow(0.8, y, 1, 0, 1.2, width: 5 / 12);
  }
  b
    ..line(2, -2, 2, 2)
    ..line(2, -0.9, 4, -2.4)
    ..line(4, -2.4, 4, -8)
    ..line(2, 0.9, 4, 2.4)
    ..line(4, 2.4, 4, 8);
  b.arrow(4, 2.4, 0.8, 0.6, 1.2, width: 5 / 12);
  b
    ..pin(-4, -8, 'A')
    ..pin(-4, 8, 'K')
    ..pin(4, -8, 'C')
    ..pin(4, 8, 'E');
  b.add(DeviceKind.optocoupler, SymbolCategory.semiconductors, 'K');

  b.rect(-4, -4, 4, 4);
  b
    ..poly([(-1.4, -0.6), (1.4, -0.6), (0, -2.4)], closed: true)
    ..line(-1.4, -2.4, 1.4, -2.4);
  b
    ..text(-2.6, 2.4, '~', 1.8)
    ..text(2.6, 2.4, '~', 1.8);
  b
    ..line(0, -8, 0, -4)
    ..line(0, 4, 0, 8)
    ..line(-8, 0, -4, 0)
    ..line(4, 0, 8, 0);
  b
    ..pin(-8, 0, '~1')
    ..pin(8, 0, '~2')
    ..pin(0, -8, '+')
    ..pin(0, 8, '-');
  b.add(DeviceKind.bridgeRect, SymbolCategory.semiconductors, 'T');
}

// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
part of 'catalog.dart';

extension _MotorDrawing on _Builder {
  void motor3(String type, bool bottom) {
    const center = Vec2(8, 8);
    for (final x in [0.0, 16.0]) {
      lead(center, 6, Vec2(x, 0), Vec2(x, -4));
      if (bottom) lead(center, 6, Vec2(x, 16), Vec2(x, 20));
    }
    line(8, -4, 8, 2);
    if (bottom) line(8, 20, 8, 14);
    circle(8, 8, 6);
    text(8, 6.8, 'M', 3.5);
    text(8, 10.4, type, 2.2);
  }

  void motor1(String type) {
    for (final x in [0.0, 8.0]) {
      lead(const Vec2(4, 8), 5, Vec2(x, 3), Vec2(x, -4));
    }
    circle(4, 8, 5);
    text(4, 7, 'M', 3);
    text(4, 10, type, 2);
  }

  void earth() {
    line(24, -4, 24, 8);
    line(24, 8, 14, 8);
    pin(24, -4, 'PE');
  }

  void verticalWinding(double x, double y, int n) {
    for (var i = 0; i < n; i++) {
      arc(x, y + 1 + i * 2, 1, 270, 450);
    }
  }

  void fan(double cx, double y) {
    rect(cx - 2, y, cx + 2, y + 4);
    line(cx, y + 2, cx - 1.4, y + .8);
    line(cx, y + 2, cx + 1.4, y + 3.2);
    circle(cx, y + 2, .4, fill: true);
  }
}

void _loads(_Builder b) {
  void load(DeviceKind kind, String label, String prefix) =>
      b.add(kind, label, SymbolCategory.loads, prefix);
  b
    ..motor3('3~', false)
    ..row(-4, ['U1', 'V1', 'W1'])
    ..earth();
  load(DeviceKind.motor, 'Třífázový motor', 'M');
  b
    ..motor1('1~')
    ..line(16, -4, 16, 8)
    ..line(16, 8, 9, 8)
    ..row(-4, ['L', 'N', 'PE']);
  load(DeviceKind.motor1, 'Jednofázový motor', 'M');
  b
    ..motor1('=')
    ..row(-4, ['A1', 'A2']);
  load(DeviceKind.motorDc, 'Stejnosměrný motor', 'M');

  void lamp(double x, {double y = 0, double radius = 2.5}) {
    final d = radius / math.sqrt2;
    b
      ..circle(x, y, radius)
      ..line(x - d, y - d, x + d, y + d)
      ..line(x - d, y + d, x + d, y - d);
  }

  lamp(0);
  b
    ..line(0, -4, 0, -2.5)
    ..line(0, 2.5, 0, 4)
    ..pair('X1', 'X2');
  load(DeviceKind.lamp, 'Signálka', 'P');
  b
    ..line(0, -4, 0, 4)
    ..line(0, 4, 5, 4)
    ..line(8, -4, 8, 1)
    ..line(16, -4, 16, 4)
    ..line(16, 4, 11, 4)
    ..row(-4, ['L', 'N', 'PE']);
  lamp(8, y: 4, radius: 3);
  load(DeviceKind.luminaire, 'Svítidlo s ochranným vodičem', 'E');
  b
    ..line(0, -4, 0, -2)
    ..rect(-2.5, -2, 2.5, .5)
    ..arc(0, .5, 2.5, 0, 180)
    ..line(0, 3, 0, 4)
    ..pair('1', '2');
  load(DeviceKind.horn, 'Houkačka', 'P');
  lamp(0);
  b
    ..line(0, -4, 0, -2.5)
    ..line(0, 2.5, 0, 4);
  b.poly([
    (3.2, 0.6),
    (3.8, 0.6),
    (3.8, -0.6),
    (4.6, -0.6),
    (4.6, 0.6),
    (5.2, 0.6),
  ]);
  b.pair('X1', 'X2');
  b.add(DeviceKind.lampFlash, 'Blikající signálka', SymbolCategory.loads, 'P');

  lamp(3);
  b
    ..circle(0, 0, 2.5)
    ..line(0, -4, 0, -2.5)
    ..line(0, 2.5, 0, 4);
  b.pair('X1', 'X2');
  b.add(
    DeviceKind.lampTrafo,
    'Signálka s transformátorem',
    SymbolCategory.loads,
    'P',
  );

  lamp(0);
  b
    ..line(0, -4, 0, -2.5)
    ..line(0, 2.5, 0, 4)
    ..arc(0, 0, 3.6, 200, 330)
    ..arrow(3.4, -1.6, 0.5, 0.9, 0.9);
  b.pair('X1', 'X2');
  b.add(DeviceKind.beacon, 'Otočný maják', SymbolCategory.loads, 'P');

  b
    ..line(0, -4, 0, -2)
    ..line(0, 2, 0, 4)
    ..rect(0, -2, 1.5, 2)
    ..poly([(1.5, -2), (4, -3.5), (4, 3.5), (1.5, 2)]);
  b.pair('1', '2');
  b.add(DeviceKind.siren, 'Siréna', SymbolCategory.loads, 'P');

  b
    ..line(0, -4, 0, 4)
    ..line(0, -2.5, 1, -2.5)
    ..line(0, 2.5, 1, 2.5)
    ..arc(1, 0, 2.5, 270, 450);
  b.pair('1', '2');
  b.add(DeviceKind.buzzer, 'Bzučák', SymbolCategory.loads, 'P');

  b.motor1('=');
  b
    ..line(16, -4, 16, 14)
    ..line(20, -4, 20, 14)
    ..winding(16, 14, 2, down: true);
  b
    ..pin(0, -4, 'A1')
    ..pin(8, -4, 'A2')
    ..pin(16, -4, 'E1')
    ..pin(20, -4, 'E2');
  b.add(
    DeviceKind.motorDcShunt,
    'Stejnosměrný derivační motor',
    SymbolCategory.loads,
    'M',
  );

  b
    ..motor3('EC', false)
    ..pin(0, -4, 'U')
    ..pin(8, -4, 'V')
    ..pin(16, -4, 'W');
  b.add(
    DeviceKind.motorEc,
    'Elektronicky komutovaný motor (EC)',
    SymbolCategory.loads,
    'M',
  );

  b.motor1('1~');
  b
    ..pin(0, -4, '1')
    ..pin(8, -4, '2');
  b.add(
    DeviceKind.motor1TwoLeads,
    'Jednofázový motor se dvěma vývody',
    SymbolCategory.loads,
    'M',
  );

  b
    ..motor1('1~')
    ..verticalWinding(0, -2, 2);
  b
    ..pin(0, -4, '1')
    ..pin(8, -4, '2');
  b.add(
    DeviceKind.motor1Series,
    'Jednofázový sériový motor (univerzální)',
    SymbolCategory.loads,
    'M',
  );

  b
    ..motor1('1~')
    ..line(16, -4, 16, 4)
    ..line(16, 4, 8.53, 5.89)
    ..line(24, -4, 24, 12)
    ..line(24, 12, 8.53, 10.11);
  b
    ..pin(0, -4, '1')
    ..pin(8, -4, '2')
    ..pin(16, -4, '3')
    ..pin(24, -4, '4');
  b.add(
    DeviceKind.motor1Aux,
    'Jednofázový motor s pomocným vinutím',
    SymbolCategory.loads,
    'M',
  );

  b
    ..motor1('1~')
    ..fan(4, 14);
  b
    ..pin(0, -4, '1')
    ..pin(8, -4, '2');
  b.add(DeviceKind.fan1, 'Jednofázový ventilátor', SymbolCategory.loads, 'M');

  b
    ..motor3('3~', true)
    ..earth();
  b
    ..pin(0, -4, 'U1')
    ..pin(8, -4, 'V1')
    ..pin(16, -4, 'W1')
    ..pin(0, 20, 'U2')
    ..pin(8, 20, 'V2')
    ..pin(16, 20, 'W2');
  b.add(
    DeviceKind.motor3SixLeads,
    'Třífázový motor se šesti vývody',
    SymbolCategory.loads,
    'M',
  );

  b
    ..motor3('3~', false)
    ..verticalWinding(0, -3, 1)
    ..verticalWinding(8, -3, 1)
    ..verticalWinding(16, -3, 1)
    ..earth();
  b
    ..pin(0, -4, 'U')
    ..pin(8, -4, 'V')
    ..pin(16, -4, 'W');
  b.add(
    DeviceKind.motor3Series,
    'Třífázový sériový motor',
    SymbolCategory.loads,
    'M',
  );

  b
    ..motor3('3~', true)
    ..circle(8, 8, 4.8)
    ..earth();
  b
    ..pin(0, -4, 'U')
    ..pin(8, -4, 'V')
    ..pin(16, -4, 'W')
    ..pin(0, 20, 'K')
    ..pin(8, 20, 'L')
    ..pin(16, 20, 'M');
  b.add(
    DeviceKind.motor3Slip,
    'Třífázový motor s kroužkovou kotvou',
    SymbolCategory.loads,
    'M',
  );

  b
    ..motor3('3~', false)
    ..line(1, 15, 15, 15)
    ..arrow(16, 15, 1, 0, 1)
    ..arrow(0, 15, -1, 0, 1)
    ..earth();
  b
    ..pin(0, -4, 'U')
    ..pin(8, -4, 'V')
    ..pin(16, -4, 'W');
  b.add(
    DeviceKind.motor3Linear,
    'Třífázový lineární motor',
    SymbolCategory.loads,
    'M',
  );

  b
    ..motor3('3~', false)
    ..fan(8, 14)
    ..earth();
  b
    ..pin(0, -4, 'U')
    ..pin(8, -4, 'V')
    ..pin(16, -4, 'W');
  b.add(DeviceKind.fan3, 'Třífázový ventilátor', SymbolCategory.loads, 'M');

  b
    ..motor3('3~', true)
    ..fan(-6, 6)
    ..earth();
  b
    ..pin(0, -4, 'U1')
    ..pin(8, -4, 'V1')
    ..pin(16, -4, 'W1')
    ..pin(0, 20, 'U2')
    ..pin(8, 20, 'V2')
    ..pin(16, 20, 'W2');
  b.add(
    DeviceKind.fan3SixLeads,
    'Třífázový ventilátor se šesti vývody',
    SymbolCategory.loads,
    'M',
  );

  void coil() =>
      b
        ..line(0, -4, 0, -2)
        ..rect(-3, -2, 3, 2)
        ..line(0, 2, 0, 4);
  coil();
  b
    ..line(-6, -2, -6, 2)
    ..line(-5, -2, -5, 2)
    ..line(-5, 0, -3, 0)
    ..pair('BD1', 'BD2');
  load(DeviceKind.brake, 'Elektromagnetická brzda', 'Q');
  coil();
  b
    ..line(-3, 0, -4.5, 0)
    ..line(-4.5, -1.5, -4.5, 1.5)
    ..line(-5.5, -1.5, -5.5, 1.5)
    ..line(-5.5, 0, -7, 0)
    ..pair('1', '2');
  load(DeviceKind.clutch, 'Elektromagnetická spojka', 'Q');
  coil();
  b
    ..line(-3, 0, -5, 0)
    ..poly([(-5, -1), (-6, 0), (-5, 1)], closed: true)
    ..pair('1', '2');
  load(DeviceKind.solenoid, 'Ovládací elektromagnet', 'M');
  b
    ..line(0, -4, 0, -3)
    ..rect(-2, -3, 2, 3)
    ..line(0, 3, 0, 4)
    ..pair('1', '2');
  for (final y in [-1.5, 0.0, 1.5]) {
    b.line(-2, y + 1, 2, y - 1);
  }
  load(DeviceKind.heater, 'Topné těleso', 'E');

  b
    ..rect(-3, 0, 27, 12)
    ..line(-3, 12, 27, 0)
    ..text(4, 3.5, '~', 3.5)
    ..text(20, 8.5, '~', 3.5)
    ..row(-4, ['L1', 'L2', 'L3', 'PE'], from: 0)
    ..row(16, ['U', 'V', 'W'], from: 12);
  load(DeviceKind.vfd, 'Frekvenční měnič', 'T');
  b
    ..rect(-3, 0, 19, 12)
    ..poly([(0, 9), (5, 9), (13, 3), (16, 3)])
    ..row(-4, ['1L1', '3L2', '5L3'], from: 0)
    ..row(16, ['2T1', '4T2', '6T3'], from: 12);
  load(DeviceKind.softstarter, 'Softstartér', 'Q');
  b
    ..arc(8, 2, 9, 0, 180)
    ..line(0, -4, 0, 4)
    ..line(8, -4, 8, 6)
    ..line(16, -4, 16, 4)
    ..row(-4, ['L', 'N', 'PE']);
  load(DeviceKind.socket, 'Zásuvka s ochranným kontaktem', 'X');
  const five = ['L1', 'L2', 'L3', 'N', 'PE'];
  b
    ..arc(16, 2, 18, 0, 180)
    ..text(16, -1.5, '3~', 2.5)
    ..row(-4, five);
  for (final x in [0.0, 8.0, 16.0, 24.0, 32.0]) {
    b.line(x, -4, x, x == 16 ? 6 : 4);
  }
  load(DeviceKind.socket3, 'Třífázová zásuvka', 'X');
  b
    ..rect(-3, 0, 35, 10)
    ..row(-4, five, from: 0);
  for (final x in [6.0, 14.0, 22.0]) {
    b.line(x - 3, 10, x + 3, 0);
  }
  load(DeviceKind.heater3, 'Třífázové topné těleso', 'E');
  b
    ..rect(-3, 0, 19, 10)
    ..circle(8, 5, 3.5)
    ..text(8, 5, 'M', 3)
    ..row(-4, ['1', '2', '3'], from: 0);
  load(DeviceKind.actuator, 'Motorový pohon ventilu', 'M');
}

void _meters(_Builder b) {
  for (final (kind, label, t, sub) in [
    (DeviceKind.ammeter, 'Ampérmetr', 'A', ''),
    (DeviceKind.voltmeter, 'Voltmetr', 'V', ''),
    (DeviceKind.ammeterReactive, 'Ampérmetr jalového proudu', 'A', 'I sin φ'),
    (DeviceKind.varmeter, 'Varmetr', 'var', ''),
    (DeviceKind.freqmeter, 'Kmitočtoměr', 'Hz', ''),
    (DeviceKind.voltmeterDiff, 'Rozdílový voltmetr', 'V', 'ΔU'),
    (DeviceKind.salinityMeter, 'Měřič salinity', 'NaCl', ''),
    (DeviceKind.tachometer, 'Otáčkoměr', 'n', ''),
    (DeviceKind.pfMeter, 'Měřič účiníku', 'cos φ', ''),
    (DeviceKind.phaseMeter, 'Fázoměr', 'φ', ''),
    (DeviceKind.wavemeter, 'Vlnoměr', 'λ', ''),
    (DeviceKind.thermometer, 'Teploměr nebo pyrometr', 'θ', ''),
    (DeviceKind.wattmeter, 'Wattmetr', 'W', ''),
    (DeviceKind.ohmmeter, 'Ohmmetr', 'Ω', ''),
    (DeviceKind.galvanometer, 'Galvanometr', '', ''),
  ]) {
    b
      ..line(0, -4, 0, -3)
      ..circle(0, 0, 3)
      ..line(0, 3, 0, 4)
      ..pair('1', '2');
    if (t.isEmpty) {
      b
        ..line(0, 1.8, 0, -.6)
        ..arrow(0, -1.8, 0, -1, 1.2);
    } else if (sub.isEmpty) {
      b.text(0, 0, t, t.length > 2 ? 1.6 : 2.5);
    } else {
      b
        ..text(0, -.8, t, 2)
        ..text(0, 1.3, sub, 1.1);
    }
    b.add(kind, label, SymbolCategory.measuring, 'P');
  }
  void register(
    DeviceKind kind,
    String name,
    void Function()? mark, {
    String unit = 'Wh',
  }) {
    b
      ..rect(-4, -4, 4, 4)
      ..line(-4, -1.5, 4, -1.5)
      ..text(0, 1, unit, 1.8)
      ..line(0, -8, 0, -4)
      ..line(0, 4, 0, 8)
      ..pin(0, -8, '1');
    if (mark == null) {
      b.pin(0, 8, '2');
    } else {
      b
        ..line(-8, 0, -4, 0)
        ..line(4, 0, 8, 0)
        ..pin(8, 0, '2')
        ..pin(0, 8, '3')
        ..pin(-8, 0, '4');
      mark();
    }
    b.add(kind, name, SymbolCategory.measuring, 'P');
  }

  register(DeviceKind.hourMeter, 'Počítadlo provozních hodin', null, unit: 'h');
  register(DeviceKind.ahMeter, 'Ampérhodinový měřič', null, unit: 'Ah');
  register(DeviceKind.whMeter, 'Elektroměr činné energie', null);
  register(
    DeviceKind.varhMeter,
    'Elektroměr jalové energie',
    null,
    unit: 'varh',
  );
  b
    ..rect(-4, -4, 4, 4)
    ..text(0, 0, 'W', 3);
  b
    ..line(0, -8, 0, -4)
    ..line(0, 4, 0, 8)
    ..line(-8, 0, -4, 0)
    ..line(4, 0, 8, 0);
  b
    ..pin(0, -8, '1')
    ..pin(8, 0, '2')
    ..pin(0, 8, '3')
    ..pin(-8, 0, '4');
  b.add(
    DeviceKind.wattmeterRec,
    'Registrační wattmetr',
    SymbolCategory.measuring,
    'P',
  );

  b
    ..rect(-4, -4, 12, 4)
    ..line(4, -4, 4, 4)
    ..text(0, 0, 'W', 3)
    ..text(8, 0, 'var', 2);
  b
    ..line(0, -8, 0, -4)
    ..line(8, -8, 8, -4)
    ..line(12, 0, 16, 0)
    ..line(8, 4, 8, 8)
    ..line(0, 4, 0, 8)
    ..line(-8, 0, -4, 0);
  b
    ..pin(0, -8, '1')
    ..pin(8, -8, '2')
    ..pin(16, 0, '3')
    ..pin(8, 8, '4')
    ..pin(0, 8, '5')
    ..pin(-8, 0, '6');
  b.add(
    DeviceKind.wattVarRec,
    'Registrační wattmetr a varmetr',
    SymbolCategory.measuring,
    'P',
  );

  register(
    DeviceKind.whUni,
    'Jednosměrný elektroměr',
    () =>
        b
          ..line(-2, -2.75, 1.6, -2.75)
          ..arrow(2.4, -2.75, 1, 0, 0.9),
  );
  register(
    DeviceKind.whFrom,
    'Elektroměr odběru z přípojnice',
    () =>
        b
          ..line(-2, -3.6, -2, -1.9)
          ..line(-2, -2.75, 1.6, -2.75)
          ..arrow(2.4, -2.75, 1, 0, 0.9),
  );
  register(
    DeviceKind.whTo,
    'Elektroměr dodávky do přípojnice',
    () =>
        b
          ..line(-2, -3.6, -2, -1.9)
          ..line(-1.2, -2.75, 2.4, -2.75)
          ..arrow(-2, -2.75, -1, 0, 0.9),
  );
  register(
    DeviceKind.whFromTo,
    'Obousměrný elektroměr na přípojnici',
    () =>
        b
          ..line(-2.6, -3.6, -2.6, -1.9)
          ..line(-1.8, -2.75, 1.6, -2.75)
          ..arrow(2.4, -2.75, 1, 0, 0.9)
          ..arrow(-2.6, -2.75, -1, 0, 0.9),
  );
  register(
    DeviceKind.whMulti,
    'Vícetarifní elektroměr',
    () => b.line(-4, -2.75, 4, -2.75),
  );
  register(
    DeviceKind.whExcess,
    'Elektroměr nadlimitní energie',
    () => b.text(0, 2.9, 'P>', 1.3),
  );
  register(
    DeviceKind.whTx,
    'Elektroměr s vysílačem',
    () =>
        b
          ..line(4, -2.75, 6.6, -2.75)
          ..arrow(7.4, -2.75, 1, 0, 0.9),
  );
  register(
    DeviceKind.whSlave,
    'Podružný elektroměr s dálkovým přenosem',
    () =>
        b
          ..line(-7, -2.75, -4.8, -2.75)
          ..arrow(-4, -2.75, 1, 0, 0.9),
  );
  register(
    DeviceKind.whSlavePrint,
    'Podružný elektroměr s tiskárnou',
    () =>
        b
          ..line(-7, -2.75, -4.8, -2.75)
          ..arrow(-4, -2.75, 1, 0, 0.9)
          ..line(-3, 3, 3, 3),
  );
  register(
    DeviceKind.whMaxdem,
    'Elektroměr s ukazatelem maxima',
    () => b.text(0, 2.9, 'Pmax', 1.3),
  );
  register(
    DeviceKind.whMaxrec,
    'Elektroměr se záznamem maxima',
    () =>
        b
          ..text(0, 2.9, 'Pmax', 1.3)
          ..line(-3, 3.8, 3, 3.8),
  );

  b
    ..rect(-3, 0, 27, 12)
    ..text(12, 6, 'Wh', 3)
    ..row(-4, ['1', '3', '5', 'N'], from: 0)
    ..row(16, ['2', '4', '6', "N'"], from: 12)
    ..add(
      DeviceKind.kwh3,
      'Třífázový elektroměr',
      SymbolCategory.measuring,
      'P',
    );
  b
    ..rect(-3, 0, 75, 12)
    ..text(36, 6, 'Wh', 3)
    ..row(-4, [
      '1S1',
      '1S2',
      '2S1',
      '2S2',
      '3S1',
      '3S2',
      'V1',
      'V2',
      'V3',
      'N',
    ], from: 0)
    ..add(
      DeviceKind.kwh3Ct,
      'Třífázový elektroměr pro nepřímé měření',
      SymbolCategory.measuring,
      'P',
    );
  b
    ..line(0, -8, 0, 8)
    ..circle(0, 0, 3)
    ..line(2.1, -2.1, 4, -4)
    ..line(4, -4, 8, -4)
    ..line(2.1, 2.1, 4, 4)
    ..line(4, 4, 8, 4)
    ..pin(0, -8, 'P1')
    ..pin(0, 8, 'P2')
    ..pin(8, -4, 'S1')
    ..pin(8, 4, 'S2')
    ..add(
      DeviceKind.currentTransformer,
      'Transformátor proudu',
      SymbolCategory.measuring,
      'T',
    );
  for (final two in [false, true]) {
    b.line(0, -16, 0, 16);
    if (two) {
      b
        ..circle(0, -5, 2.5)
        ..circle(0, 5, 2.5);
    } else {
      b.circle(0, 0, 3);
    }
    for (final sign in [-1.0, 1.0]) {
      for (final y in [4 * sign, 12 * sign]) {
        b.lead(
          Vec2(0, sign * (two ? 5 : 1)),
          two ? 2.5 : 2,
          Vec2(4, y),
          Vec2(8, y),
        );
      }
    }
    b
      ..pin(0, -16, 'P1')
      ..pin(0, 16, 'P2')
      ..pin(8, -12, '1S1')
      ..pin(8, -4, '1S2')
      ..pin(8, 4, '2S1')
      ..pin(8, 12, '2S2')
      ..add(
        two ? DeviceKind.ct2core : DeviceKind.ct2wind,
        two
            ? 'Transformátor proudu se dvěma jádry'
            : 'Transformátor proudu se dvěma sekundárními vinutími',
        SymbolCategory.measuring,
        'T',
      );
  }
}

void _power(_Builder b) {
  void add(DeviceKind kind, String name, [String prefix = 'T']) =>
      b.add(kind, name, SymbolCategory.power, prefix);
  void converter(double width, String input, String output) {
    b
      ..rect(-3, 0, width, 12)
      ..line(-3, 12, width, 0)
      ..text(1.5, 3.5, input, 3)
      ..text(width - 4.5, 8.5, output, 3);
  }

  b
    ..rect(-3, 0, 19, 12)
    ..line(-3, 12, 19, 0)
    ..text(3, 3.5, '~', 3.5)
    ..text(13, 8.5, '=', 3.5)
    ..row(-4, ['L', 'N', 'PE'], from: 0)
    ..line(0, 12, 0, 16)
    ..line(8, 12, 8, 16)
    ..pin(0, 16, 'L+', 'out')
    ..pin(8, 16, 'M');
  add(DeviceKind.supply, 'Napájecí zdroj AC/DC');
  converter(19, '=', '~');
  b
    ..row(-4, ['L+', 'M'], from: 0)
    ..row(16, ['L', 'N', 'PE'], from: 12);
  add(DeviceKind.psuDcac, 'Střídač DC/AC');
  converter(11, '=', '=');
  b
    ..row(-4, ['L+', 'M'], from: 0)
    ..row(16, ["L+'", "M'"], from: 12);
  add(DeviceKind.psuDcdc, 'Měnič DC/DC');
  converter(19, '~', '=');
  b
    ..line(.8, 10.8, 4.2, 10.8)
    ..arrow(0, 10.8, -1, 0, .9)
    ..arrow(5, 10.8, 1, 0, .9)
    ..row(-4, ['L', 'N', 'PE'], from: 0)
    ..row(16, ['L+', 'M'], from: 12);
  add(DeviceKind.psuBidir, 'Obousměrný měnič AC/DC');
  b
    ..line(0, -4, 0, -1)
    ..line(-3, -1, 3, -1)
    ..line(-1.5, 1, 1.5, 1)
    ..line(0, 1, 0, 4)
    ..text(3, -2.6, '+', 1.8, centered: false)
    ..pair('+', '-');
  add(DeviceKind.battery, 'Baterie', 'G');
  b
    ..line(0, -4, 0, 0)
    ..rect(-4, 0, 4, 12)
    ..line(-4, 12, 4, 0)
    ..line(0, 12, 0, 16);
  for (final y in [1.0, 5.0]) {
    b
      ..line(-10, y - 4, -6, y)
      ..poly([(-6, y), (-7.6, y - .4), (-6.4, y - 1.6)], fill: true);
  }
  b
    ..text(2, -2.4, '+', 1.8, centered: false)
    ..pin(0, -4, '+')
    ..pin(0, 16, '-');
  add(DeviceKind.pv, 'Fotovoltaický generátor', 'G');
  b
    ..rect(-3, 0, 35, 12)
    ..line(-3, 12, 35, 0)
    ..text(6, 3.5, '=', 3.5)
    ..text(26, 8.5, '~', 3.5)
    ..row(-4, ['PV+', 'PV-'], from: 0)
    ..row(-4, ['DC+', 'DC-'], x: 24, from: 0)
    ..row(16, ['L', 'N', 'PE'], from: 12);
  add(DeviceKind.hybridInverter, 'Hybridní střídač s baterií a fotovoltaikou');
  b
    ..rect(-3, 0, 11, 12)
    ..line(-3, 12, 11, 0)
    ..text(1, 3.5, '=', 3)
    ..text(7, 8.5, '=', 3)
    ..row(-4, ['PV+', 'PV-'], from: 0)
    ..row(16, ['DC+', 'DC-'], from: 12);
  add(DeviceKind.mppt, 'Solární regulátor nabíjení MPPT');
  b
    ..rect(-3, 0, 35, 12)
    ..line(-3, 12, 35, 0)
    ..text(6, 4, '~', 3.5)
    ..text(26, 8.5, '=', 3.5)
    ..line(12, 6, 20, 6)
    ..poly([(20, 6), (18.6, 5.2), (18.6, 6.8)], fill: true)
    ..poly([(12, 6), (13.4, 5.2), (13.4, 6.8)], fill: true)
    ..row(-4, ['ACin-L', 'ACin-N', 'PE'], from: 0)
    ..row(16, ['ACout1-L', 'ACout1-N'], from: 12)
    ..row(16, ['DC+', 'DC-'], x: 24, from: 12);
  add(DeviceKind.inverterCharger, 'Střídač s nabíječkou');

  for (final (kind, label) in [
    (DeviceKind.rectBridge, 'Můstkový usměrňovač'),
    (DeviceKind.rectC, 'Můstkový usměrňovač typu C'),
    (DeviceKind.rectD, 'Můstkový usměrňovač typu D'),
  ]) {
    final r = kind == DeviceKind.rectC ? 4.0 : 6.0;
    if (kind == DeviceKind.rectC) {
      b.rect(-4, -4, 4, 4);
    } else {
      b.poly([(0, -6), (6, 0), (0, 6), (-6, 0)], closed: true);
    }
    if (kind == DeviceKind.rectBridge) {
      const top = Vec2(0, -6),
          right = Vec2(6, 0),
          bottom = Vec2(0, 6),
          left = Vec2(-6, 0);
      for (final (a, c) in [
        (top, right),
        (bottom, right),
        (left, top),
        (left, bottom),
      ]) {
        b.diode((a + c) * .5, (c - a) / (c - a).length);
      }
    } else {
      b
        ..diode(Vec2.zero, const Vec2(1, 0))
        ..line(-2.5, 0, 2.5, 0);
    }
    b
      ..line(0, -8, 0, -r)
      ..line(0, r, 0, 8)
      ..line(r, 0, 8, 0)
      ..line(-8, 0, -r, 0)
      ..pin(0, -8, '~1')
      ..pin(0, 8, '~2')
      ..pin(8, 0, '+')
      ..pin(-8, 0, '-');
    add(kind, label);
  }
  b
    ..rect(-4, -4, 12, 4)
    ..diode(const Vec2(4, 0), const Vec2(0, 1))
    ..line(4, -2.5, 4, 2.5)
    ..row(-8, ['~1', '~2'], from: -4)
    ..row(8, ['+', '-'], from: 4)
    ..text(-2.5, -2.6, '~', 1.6)
    ..text(10.5, -2.6, '~', 1.6)
    ..text(-2.5, 2.6, '+', 1.6)
    ..text(10.5, 2.6, '-', 1.6);
  add(DeviceKind.rectB, 'Můstkový usměrňovač typu B');

  b
    ..circle(4, 3, 3.6)
    ..circle(4, 7, 3.6)
    ..line(0, -4, 0, 0)
    ..line(0, 0, 1.6, .4)
    ..line(8, -4, 8, 0)
    ..line(8, 0, 6.4, .4)
    ..line(0, 16, 0, 10)
    ..line(0, 10, 1.6, 9.6)
    ..line(8, 16, 8, 10)
    ..line(8, 10, 6.4, 9.6)
    ..row(-4, ['1.1', '1.2'])
    ..row(16, ['2.1', '2.2']);
  add(DeviceKind.transformer, 'Transformátor');
  void unit(double x) {
    b
      ..line(x, -8, x, -1.5)
      ..line(x + 8, -8, x + 8, -1.5)
      ..winding(x, -1.5, 4, down: true)
      ..line(x, 8, x, 1.5)
      ..line(x + 8, 8, x + 8, 1.5)
      ..winding(x, 1.5, 4);
  }

  for (final (kind, name) in [
    (DeviceKind.trafo1Var, 'Jednofázový transformátor s proměnnou vazbou'),
    (DeviceKind.trafo1Screen, 'Jednofázový transformátor se stíněním'),
    (DeviceKind.trafo1Ct, 'Jednofázový transformátor se střední odbočkou'),
    (DeviceKind.trafo1Taps, 'Jednofázový transformátor s odbočkami'),
    (DeviceKind.trafoThreeWindings, 'Transformátor se třemi vinutími'),
  ]) {
    unit(0);
    b
      ..row(-8, ['1L', '1N'])
      ..row(8, ['2L', '2N']);
    if (kind == DeviceKind.trafo1Var)
      b
        ..line(-1, 3, 8.4, -2.4)
        ..arrow(9.2, -2.9, .87, -.5, 1);
    if (kind == DeviceKind.trafo1Screen)
      b
        ..dash(-1, 0, 12, 0)
        ..pin(12, 0, 'E');
    if (kind == DeviceKind.trafo1Taps)
      b
        ..line(4, -8, 4, -.5)
        ..pin(4, -8, '1T');
    if (kind == DeviceKind.trafo1Taps || kind == DeviceKind.trafo1Ct)
      b
        ..line(4, 8, 4, .5)
        ..pin(4, 8, kind == DeviceKind.trafo1Ct ? '2M' : '2T');
    if (kind == DeviceKind.trafoThreeWindings)
      b
        ..line(12, 8, 12, 1.5)
        ..line(20, 8, 20, 1.5)
        ..winding(12, 1.5, 4)
        ..line(-1, 0, 21, 0)
        ..row(8, ['3L', '3N'], x: 12);
    add(kind, name);
  }
  for (final adjustable in [false, true]) {
    b
      ..line(0, -8, 0, -1.5)
      ..line(16, -8, 16, 8)
      ..winding(0, -1.5, 8, down: true)
      ..line(8, 8, 8, adjustable ? 1.8 : -.5);
    if (adjustable) b.arrow(8, .6, 0, -1, 1.2);
    b
      ..pin(0, -8, '1L')
      ..pin(16, -8, 'N')
      ..pin(8, 8, '2L')
      ..pin(16, 8, "N'");
    add(
      adjustable ? DeviceKind.autotrafo1Var : DeviceKind.autotrafo1,
      adjustable
          ? 'Regulovatelný jednofázový autotransformátor'
          : 'Jednofázový autotransformátor',
    );
  }
  for (final (kind, suffix, marks) in [
    (DeviceKind.trafo3, '', '--'),
    (DeviceKind.trafo3Dd, ' Dd', 'DD'),
    (DeviceKind.trafo3Yy, ' Yy', 'YY'),
    (DeviceKind.trafo3Dy, ' Dy', 'DY'),
    (DeviceKind.trafo3Yd, ' Yd', 'YD'),
    (DeviceKind.trafo3Yz, ' Yz', 'YZ'),
    (DeviceKind.trafo3Yyd, ' Yyd', 'YDY'),
    (DeviceKind.trafo3Taps, ' s odbočkami', '--'),
  ]) {
    final r = marks.length == 3 ? 6.0 : 3.5;
    for (var i = 0; i < marks.length; i++) {
      final y = -r + i * r * 2 / (marks.length - 1);
      b.circle(8, y, 5);
      switch (marks[i]) {
        case 'Y':
          b
            ..line(8, y, 8, y - 1.6)
            ..line(8, y, 6.6, y + .8)
            ..line(8, y, 9.4, y + .8);
        case 'D':
          b.poly([(8, y - 1.4), (9.4, y + 1), (6.6, y + 1)], closed: true);
        case 'Z':
          b
            ..poly([(8, y - 1.6), (8, y), (6.6, y + .8), (7.6, y + 1.6)])
            ..line(8, y, 9.4, y + .8);
      }
    }
    for (final x in [0.0, 8.0, 16.0]) {
      b
        ..lead(Vec2(8, -r), 5, Vec2(x, -12), Vec2(x, -16))
        ..lead(Vec2(8, r), 5, Vec2(x, 12), Vec2(x, 16));
    }
    b
      ..row(-16, ['1U', '1V', '1W'])
      ..row(16, ['2U', '2V', '2W']);
    if (kind == DeviceKind.trafo3Yyd || kind == DeviceKind.trafo3Taps) {
      final taps = kind == DeviceKind.trafo3Taps;
      final labels = taps ? ['1T1', '1T2'] : ['3U', '3V', '3W'];
      for (final (i, label) in labels.indexed) {
        final y = (taps ? -8.0 : 0.0) + i * 4;
        b
          ..lead(Vec2(8, taps ? -r : 0), 5, Vec2(20, y), Vec2(24, y))
          ..pin(24, y, label);
      }
    }
    add(kind, 'Třífázový transformátor$suffix');
  }
  const phases = ['U', 'V', 'W'];
  for (final star in [false, true]) {
    for (final (i, p) in phases.indexed) {
      final x = i * 24.0;
      b
        ..line(x, -8, x, -1.5)
        ..winding(x, -1.5, 6, down: true)
        ..line(x + 12, -1.5, x + 12, 4)
        ..line(x + 4, -1.5, x + 4, 8)
        ..pin(x, -8, '1$p')
        ..pin(x + 4, 8, '2$p');
      if (!star)
        b
          ..line(x + 12, 4, x + 12, 8)
          ..pin(x + 12, 8, '1${p}2');
    }
    if (star)
      b
        ..line(12, 4, 60, 4)
        ..line(60, 4, 60, 8)
        ..pin(60, 8, 'N');
    add(
      star ? DeviceKind.autotrafo3Star : DeviceKind.autotrafo3,
      star
          ? 'Třífázový autotransformátor zapojený do hvězdy'
          : 'Třífázový autotransformátor',
    );
  }
  for (final (i, p) in phases.indexed) {
    final x = i * 16.0;
    unit(x);
    b
      ..row(-8, ['1${p}1', '1${p}2'], x: x)
      ..row(8, ['2${p}1', '2${p}2'], x: x);
  }
  add(DeviceKind.trafo3Bank, 'Sestava tří jednofázových transformátorů');
}

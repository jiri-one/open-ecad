// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
part of 'catalog.dart';

const _no = -.9;
const _nc = .96;

enum _Operator {
  manual,
  push,
  pull,
  turn,
  key,
  pushKey,
  mushroom,
  mushroomTurn,
  mushroomPull,
  mushroomKey,
  foot,
  cam,
  roller,
  camProfile,
  pressure,
  flow,
  gasFlow,
  level,
  thermal,
  clock,
  counter,
  counterCam,
  counterSwitch,
  lock,
}

extension _SwitchDrawing on _Builder {
  void contact(double x, {bool nc = false}) {
    line(x, -4, x, -2);
    line(x, 2, x, 4);
    if (nc) line(x, -2, x + 1.8, -2);
    line(x, 2, nc ? x + 2.3 : x - 2, nc ? -2.6 : -2.4);
  }

  void changeover({bool timed = false}) {
    line(0, 4, 0, 2);
    line(0, 2, 2.3, -2.6);
    line(0, -4, 0, -2);
    line(4, -4, 4, -2);
    line(4, -2, 1.8, -2);
    pin(0, 4, timed ? '15' : '11');
    pin(4, -4, timed ? '16' : '12');
    pin(0, -4, timed ? '18' : '14');
  }

  void delay(double x, bool on, bool off) {
    line(x, -.5, -4, -.5);
    line(x, .5, -4, .5);
    if (off) arc(-4, 0, 1.5, 90, 270);
    if (on) arc(off ? -7 : -5.5, 0, 1.5, 270, 450);
  }

  void turn(double x) {
    line(x, -1.5, x, 1.5);
    line(x, -1.5, x + 1, -1.5);
    line(x, 1.5, x - 1, 1.5);
  }

  void clock(double x, double r) {
    circle(x, 0, r);
    line(x, 0, x, -r * .75);
    line(x, 0, x + r * .55, r * .3);
  }

  void bimetal(double x) => poly([
    (x, 0),
    (x - 1, 0),
    (x - 1, -1.2),
    (x - 2.2, -1.2),
    (x - 2.2, 0),
    (x - 3, 0),
  ]);

  void operatorMark(double blade, _Operator op, {bool latch = false}) {
    const x = -5.0;
    dash(blade, 0, x, 0);
    if (latch) poly([(-3.6, -1), (-3, 0), (-2.4, -1)]);
    void key(double at) {
      line(at, 0, at - 1.4, 0);
      line(at - .6, 0, at - .6, 1);
      circle(at - 2.4, 0, 1);
    }

    void pull(double at) {
      line(at, -1.5, at, 1.5);
      line(at, -1.5, at - 1, -1.5);
      line(at, 1.5, at - 1, 1.5);
    }

    void cam(double cx) {
      const a = 35 * math.pi / 180;
      arc(cx, 0, 1.5, 35, 325);
      for (final sign in [-1, 1]) {
        line(cx, 0, cx + 1.5 * math.cos(a), sign * 1.5 * math.sin(a));
      }
    }

    void counter(double at) {
      rect(at - 3, -1.5, at, 1.5);
      circle(at - 1.5, 0, .7);
      if (op != _Operator.counterSwitch) text(at - 1.5, -2.6, 'n', 1.6);
    }

    switch (op) {
      case _Operator.manual:
        line(x, -1.5, x, 1.5);
      case _Operator.push || _Operator.pushKey:
        line(x - 1, -1.5, x - 1, 1.5);
        line(x - 1, -1.5, x, -1.5);
        line(x - 1, 1.5, x, 1.5);
        line(x, 0, x - 1, 0);
        if (op == _Operator.pushKey) key(x - 1);
      case _Operator.pull:
        pull(x);
      case _Operator.turn:
        turn(x);
      case _Operator.key:
        key(x);
      case _Operator.mushroom ||
          _Operator.mushroomKey ||
          _Operator.mushroomTurn ||
          _Operator.mushroomPull:
        line(x, -1.8, x, 1.8);
        arc(x, 0, 1.8, 90, 270);
        if (op == _Operator.mushroomKey) key(x - 1.8);
        if (op == _Operator.mushroomPull || op == _Operator.mushroomTurn) {
          line(x - 1.8, 0, x - 2.6, 0);
          if (op == _Operator.mushroomPull) {
            pull(x - 2.6);
          } else {
            turn(x - 2.6);
          }
        }
      case _Operator.foot:
        line(x, 0, x, 1.5);
        line(x, 1.5, x - 2.5, -1);
      case _Operator.cam:
        cam(x - 1.5);
      case _Operator.roller || _Operator.camProfile:
        circle(x - 1.5, 0, 1.5);
        if (op == _Operator.camProfile) arc(x - 1.5, -1.5, .7, 180, 360);
      case _Operator.pressure:
        rect(x - 3, -1.5, x, 1.5);
        text(x - 1.5, 0, 'p', 1.6);
      case _Operator.flow || _Operator.gasFlow:
        rect(x - 3, -1.5, x, 1.5);
        poly(
          [(x - 2.4, 1), (x - 2.4, -1), (x - .6, -1)],
          closed: true,
          fill: op == _Operator.gasFlow,
        );
      case _Operator.level:
        circle(x - 1.5, 0, 1.5);
        line(x - 4, 1.5, x + (blade == _no ? 1 : .5), 1.5);
      case _Operator.thermal:
        bimetal(x);
      case _Operator.clock:
        clock(x - 1.5, 1.5);
      case _Operator.counter:
        counter(x);
      case _Operator.counterCam:
        cam(x - 1.5);
        line(x - 3, 0, x - 3.5, 0);
        counter(x - 3.5);
      case _Operator.counterSwitch:
        counter(x);
        line(x - 3, -1.5, x - 3, 1.5);
      case _Operator.lock:
        rect(x - 2, -.8, x, .8);
        line(x - 2, 0, x - 3, 0);
        line(x - 3, -1.5, x - 3, 1.5);
    }
  }

  void switchContact(bool nc) {
    contact(0, nc: nc);
    pair(nc ? '11' : '13', nc ? '12' : '14');
  }

  void positions(double x, List<bool> active) {
    final angles = active.length == 2 ? [-110, -70] : [-135, -90, -45];
    for (final (i, on) in active.indexed) {
      final a = angles[i] * math.pi / 180;
      final c = math.cos(a), s = math.sin(a);
      line(x, -2.5, x + c * 2.2, -2.5 + s * 2.2);
      if (on) circle(x + c * 2.6, -2.5 + s * 2.6, .35, fill: true);
    }
  }

  void trip(double x) => rect(x - 1.5, -.6, x - .5, .6, fill: true);

  void release({bool rotary = false}) {
    rect(-14, -1.5, -5, 1.5);
    bimetal(-5.5);
    text(-11.5, 0, 'I>', 1.6);
    if (rotary) {
      dash(-9.5, -1.5, -9.5, -4);
      rect(-11, -7, -8, -4);
      line(-9.5, -7, -9.5, -4);
      line(-11, -5.5, -8, -5.5);
    }
  }

  void breaker(double x) {
    line(x - .7, -2.7, x + .7, -1.3);
    line(x - .7, -1.3, x + .7, -2.7);
  }

  void fuseBlade(double x) {
    contact(x);
    const v = Vec2(-2, -4.4);
    final d = v / v.length, n = Vec2(-d.y, d.x);
    final middle = Vec2(x - 1, -.2);
    Vec2 corner(double a, double b) => middle + d * a + n * b;
    _graphics.add(
      SymbolPath([
        corner(1.6, .7),
        corner(-1.6, .7),
        corner(-1.6, -.7),
        corner(1.6, -.7),
      ], closed: true),
    );
  }
}

void _contacts(_Builder b) {
  void contact(DeviceKind kind, String label) =>
      b.add(kind, label, SymbolCategory.contacts, 'K');
  for (final (kind, label, nc) in [
    (DeviceKind.contactNo, 'Spínací kontakt', false),
    (DeviceKind.contactNc, 'Rozpínací kontakt', true),
  ]) {
    b
      ..contact(0, nc: nc)
      ..pair(nc ? '21' : '13', nc ? '22' : '14');
    contact(kind, label);
    for (final (key, early) in [
      (nc ? DeviceKind.ncEarly : DeviceKind.noEarly, true),
      (nc ? DeviceKind.ncLate : DeviceKind.noLate, false),
    ]) {
      final (tx, ty) = nc ? (2.3, -2.6) : (-2.0, -2.4);
      b
        ..contact(0, nc: nc)
        ..line(tx, ty, tx - 1, ty + (early ? 1.2 : -1.2))
        ..pair(nc ? '21' : '13', nc ? '22' : '14');
      contact(key, '$label ${early ? 's předstihem' : 'se zpožděním'}');
    }
    for (final (key, op, name) in [
      (
        nc ? DeviceKind.clockNc : DeviceKind.clockNo,
        _Operator.clock,
        'spínacích hodin',
      ),
      (
        nc ? DeviceKind.counterNc : DeviceKind.counterNo,
        _Operator.counter,
        'čítače',
      ),
      (
        nc ? DeviceKind.counterCamNc : DeviceKind.counterCamNo,
        _Operator.counterCam,
        'čítače ovládaný vačkou',
      ),
    ]) {
      b
        ..contact(0, nc: nc)
        ..operatorMark(nc ? _nc : _no, op)
        ..pair(nc ? '21' : '13', nc ? '22' : '14');
      contact(key, '$label $name');
    }
  }
  b.changeover();
  contact(DeviceKind.contactChangeover, 'Přepínací kontakt');
  b
    ..changeover()
    ..arc(2.6, -2, 1.2, 100, 260);
  contact(DeviceKind.coMbb, 'Přepínací kontakt s překrytím');
  b
    ..changeover()
    ..line(-1.2, -2.6, -1.2, -.4)
    ..arrow(-1.2, -.2, 0, 1, .9);
  contact(DeviceKind.coPass, 'Přepínací kontakt s přechodným sepnutím');
  for (final (key, on, off, label) in [
    (DeviceKind.noPass, true, false, 'při přítahu'),
    (DeviceKind.noPassRel, false, true, 'při odpadu'),
    (DeviceKind.noPassBoth, true, true, 'při přítahu i odpadu'),
  ]) {
    b
      ..contact(0)
      ..pair('13', '14');
    if (on)
      b
        ..line(1.2, -2.6, 1.2, -.4)
        ..arrow(1.2, -.2, 0, 1, .9);
    if (off)
      b
        ..line(2.4, -.2, 2.4, -2.4)
        ..arrow(2.4, -2.6, 0, -1, .9);
    contact(key, 'Spínací kontakt s krátkým sepnutím $label');
  }
  for (final (no, nc, co, on, off, label) in [
    (
      DeviceKind.noOn,
      DeviceKind.ncOn,
      DeviceKind.coOn,
      true,
      false,
      'při přítahu',
    ),
    (
      DeviceKind.noOff,
      DeviceKind.ncOff,
      DeviceKind.coOff,
      false,
      true,
      'při odpadu',
    ),
    (
      DeviceKind.noOnOff,
      DeviceKind.ncOnOff,
      DeviceKind.coOnOff,
      true,
      true,
      'při přítahu i odpadu',
    ),
  ]) {
    b
      ..contact(0)
      ..delay(_no, on, off)
      ..pair('17', '18');
    contact(no, 'Spínací kontakt se zpožděním $label');
    b
      ..contact(0, nc: true)
      ..delay(1, on, off)
      ..pair('15', '16');
    contact(nc, 'Rozpínací kontakt se zpožděním $label');
    b
      ..changeover(timed: true)
      ..delay(1, on, off);
    contact(co, 'Přepínací kontakt se zpožděním $label');
  }
  for (final (kind, n, name) in [
    (DeviceKind.contactor, 1, 'Jednopólový stykač'),
    (DeviceKind.main3, 3, 'Třípólový stykač'),
    (DeviceKind.main4, 4, 'Čtyřpólový stykač'),
    (DeviceKind.main3Nc, 3, 'Třípólový stykač s rozpínacími kontakty'),
    (DeviceKind.main3Trip, 3, 'Třípólový stykač se samočinným vypnutím'),
    (DeviceKind.main3Semi, 3, 'Třípólový polovodičový stykač'),
  ]) {
    final nc = kind == DeviceKind.main3Nc;
    for (var i = 0; i < n; i++) {
      final x = i * 8.0;
      b
        ..contact(x, nc: nc)
        ..arc(x + (nc ? 0.8 : 0), -1.3, .7, 180, 360);
      if (kind == DeviceKind.main3Trip) b.trip(x);
      if (kind == DeviceKind.main3Semi) b.line(x - 2, 1, x + 1.5, 1);
    }
    if (n > 1)
      b.dash(
        nc
            ? _nc
            : kind == DeviceKind.main3Trip
            ? -.5
            : _no,
        0,
        (n - 1) * 8 + (nc ? _nc : _no),
        0,
      );
    b.poles(n);
    contact(kind, name);
  }
  b
    ..contact(0, nc: true)
    ..dash(_nc, 0, -5, 0)
    ..rect(-8, -1.5, -5, 1.5)
    ..poly([(-7.6, 1), (-7, 1), (-7, -1), (-6, -1), (-6, 1), (-5.4, 1)])
    ..pair('95', '96')
    ..add(
      DeviceKind.olNc,
      'Rozpínací kontakt nadproudového relé',
      SymbolCategory.contacts,
      'F',
    );
}

void _switches(_Builder b) {
  void add(DeviceKind kind, String label, [String letter = 'S']) =>
      b.add(kind, label, SymbolCategory.switches, letter);
  for (final (kind, nc, op, latch, letter, name) in [
    (
      DeviceKind.manNo,
      false,
      _Operator.manual,
      false,
      'S',
      'Ruční spínač, spínací',
    ),
    (
      DeviceKind.manNc,
      true,
      _Operator.manual,
      false,
      'S',
      'Ruční spínač, rozpínací',
    ),
    (
      DeviceKind.manNoM,
      false,
      _Operator.manual,
      true,
      'S',
      'Ruční spínač, spínací, s aretací',
    ),
    (
      DeviceKind.manNcM,
      true,
      _Operator.manual,
      true,
      'S',
      'Ruční spínač, rozpínací, s aretací',
    ),
    (
      DeviceKind.pbNoM,
      false,
      _Operator.push,
      true,
      'S',
      'Tlačítko, spínací, s aretací',
    ),
    (
      DeviceKind.pbNcM,
      true,
      _Operator.push,
      true,
      'S',
      'Tlačítko, rozpínací, s aretací',
    ),
    (
      DeviceKind.pullNo,
      false,
      _Operator.pull,
      false,
      'S',
      'Tahové tlačítko, spínací',
    ),
    (
      DeviceKind.pullNc,
      true,
      _Operator.pull,
      false,
      'S',
      'Tahové tlačítko, rozpínací',
    ),
    (
      DeviceKind.pullNoM,
      false,
      _Operator.pull,
      true,
      'S',
      'Tahové tlačítko, spínací, s aretací',
    ),
    (
      DeviceKind.pullNcM,
      true,
      _Operator.pull,
      true,
      'S',
      'Tahové tlačítko, rozpínací, s aretací',
    ),
    (
      DeviceKind.keyNc,
      true,
      _Operator.key,
      false,
      'S',
      'Klíčový spínač, rozpínací',
    ),
    (
      DeviceKind.keyNoM,
      false,
      _Operator.key,
      true,
      'S',
      'Klíčový spínač, spínací, s aretací',
    ),
    (
      DeviceKind.keyNcM,
      true,
      _Operator.key,
      true,
      'S',
      'Klíčový spínač, rozpínací, s aretací',
    ),
    (
      DeviceKind.pbKeyNoM,
      false,
      _Operator.pushKey,
      true,
      'S',
      'Tlačítko s klíčem, spínací, s aretací',
    ),
    (
      DeviceKind.pbKeyNcM,
      true,
      _Operator.pushKey,
      true,
      'S',
      'Tlačítko s klíčem, rozpínací, s aretací',
    ),
    (
      DeviceKind.estopNo,
      false,
      _Operator.mushroom,
      false,
      'S',
      'Nouzové zastavení, spínací',
    ),
    (
      DeviceKind.estopTurnNo,
      false,
      _Operator.mushroomTurn,
      true,
      'S',
      'Nouzové zastavení s odjištěním otočením, spínací',
    ),
    (
      DeviceKind.estopTurnNc,
      true,
      _Operator.mushroomTurn,
      true,
      'S',
      'Nouzové zastavení s odjištěním otočením, rozpínací',
    ),
    (
      DeviceKind.estopPullNo,
      false,
      _Operator.mushroomPull,
      true,
      'S',
      'Nouzové zastavení s odjištěním tahem, spínací',
    ),
    (
      DeviceKind.estopPullNc,
      true,
      _Operator.mushroomPull,
      true,
      'S',
      'Nouzové zastavení s odjištěním tahem, rozpínací',
    ),
    (
      DeviceKind.estopKeyNo,
      false,
      _Operator.mushroomKey,
      true,
      'S',
      'Nouzové zastavení s odjištěním klíčem, spínací',
    ),
    (
      DeviceKind.estopKeyNc,
      true,
      _Operator.mushroomKey,
      true,
      'S',
      'Nouzové zastavení s odjištěním klíčem, rozpínací',
    ),
    (
      DeviceKind.selNoM,
      false,
      _Operator.turn,
      true,
      'S',
      'Otočný přepínač, spínací, s aretací',
    ),
    (
      DeviceKind.selNcM,
      true,
      _Operator.turn,
      true,
      'S',
      'Otočný přepínač, rozpínací, s aretací',
    ),
    (
      DeviceKind.footNo,
      false,
      _Operator.foot,
      false,
      'S',
      'Nožní spínač, spínací',
    ),
    (
      DeviceKind.footNc,
      true,
      _Operator.foot,
      false,
      'S',
      'Nožní spínač, rozpínací',
    ),
    (
      DeviceKind.counterSwNo,
      false,
      _Operator.counterSwitch,
      false,
      'S',
      'Spínač čítače, spínací',
    ),
    (
      DeviceKind.counterSwNc,
      true,
      _Operator.counterSwitch,
      false,
      'S',
      'Spínač čítače, rozpínací',
    ),
    (
      DeviceKind.thermoNo,
      false,
      _Operator.thermal,
      false,
      'B',
      'Bimetalový spínač, spínací',
    ),
    (
      DeviceKind.thermoNc,
      true,
      _Operator.thermal,
      false,
      'B',
      'Bimetalový spínač, rozpínací',
    ),
    (
      DeviceKind.pressureNc,
      true,
      _Operator.pressure,
      false,
      'B',
      'Tlakový spínač, rozpínací',
    ),
    (
      DeviceKind.flowNo,
      false,
      _Operator.flow,
      false,
      'B',
      'Průtokový spínač kapaliny, spínací',
    ),
    (
      DeviceKind.flowNc,
      true,
      _Operator.flow,
      false,
      'B',
      'Průtokový spínač kapaliny, rozpínací',
    ),
    (
      DeviceKind.gasflowNo,
      false,
      _Operator.gasFlow,
      false,
      'B',
      'Průtokový spínač plynu, spínací',
    ),
    (
      DeviceKind.gasflowNc,
      true,
      _Operator.gasFlow,
      false,
      'B',
      'Průtokový spínač plynu, rozpínací',
    ),
    (
      DeviceKind.levelNc,
      true,
      _Operator.level,
      false,
      'B',
      'Plovákový spínač, rozpínací',
    ),
    (
      DeviceKind.camNo,
      false,
      _Operator.cam,
      false,
      'B',
      'Vačkový spínač, spínací',
    ),
    (
      DeviceKind.camNc,
      true,
      _Operator.cam,
      false,
      'B',
      'Vačkový spínač, rozpínací',
    ),
    (
      DeviceKind.rollerNo,
      false,
      _Operator.roller,
      false,
      'B',
      'Kladkový spínač, spínací',
    ),
    (
      DeviceKind.rollerNc,
      true,
      _Operator.roller,
      false,
      'B',
      'Kladkový spínač, rozpínací',
    ),
    (
      DeviceKind.camprofNo,
      false,
      _Operator.camProfile,
      false,
      'B',
      'Spínač ovládaný profilem vačky, spínací',
    ),
    (
      DeviceKind.camprofNc,
      true,
      _Operator.camProfile,
      false,
      'B',
      'Spínač ovládaný profilem vačky, rozpínací',
    ),
    (
      DeviceKind.pushbuttonNo,
      false,
      _Operator.push,
      false,
      'S',
      'Spínací tlačítko',
    ),
    (
      DeviceKind.pushbuttonNc,
      true,
      _Operator.push,
      false,
      'S',
      'Rozpínací tlačítko',
    ),
    (
      DeviceKind.levelNo,
      false,
      _Operator.level,
      false,
      'B',
      'Plovákový spínač, spínací',
    ),
  ]) {
    b
      ..switchContact(nc)
      ..operatorMark(nc ? _nc : _no, op, latch: latch);
    add(kind, name, letter);
  }

  for (final nc in [false, true]) {
    final label = nc ? 'rozpínací' : 'spínací';
    final blade = nc ? _nc : _no;
    b
      ..switchContact(nc)
      ..dash(blade, 0, -4, 0)
      ..poly([(-4, -1.5), (-5, -1.5), (-5, 1.5), (-6, 1.5)]);
    add(nc ? DeviceKind.selNc : DeviceKind.sel, 'Otočný přepínač, $label');
    b
      ..switchContact(nc)
      ..dash(blade, 0, -4, 0)
      ..poly([(-4, -1.5), (-6, 0), (-4, 1.5)]);
    add(
      nc ? DeviceKind.limitNc : DeviceKind.limit,
      'Polohový spínač, $label',
      'B',
    );
    for (final (kind, name, active, latch) in [
      (
        nc ? DeviceKind.selNcPa : DeviceKind.selNoPa,
        'diagram A',
        [false, true],
        false,
      ),
      (
        nc ? DeviceKind.selNcPb : DeviceKind.selNoPb,
        'diagram B',
        [true, false],
        false,
      ),
      (
        nc ? DeviceKind.selNcMPd : DeviceKind.selNoMPd,
        's aretací a diagramem poloh',
        [false, true],
        true,
      ),
    ]) {
      b
        ..switchContact(nc)
        ..operatorMark(blade, _Operator.turn, latch: latch)
        ..positions(-6, active);
      add(kind, 'Otočný přepínač, $label, $name');
    }
    for (final (kind, name, latches, active) in [
      (
        nc ? DeviceKind.sel3NcSrOff : DeviceKind.sel3NoSrOff,
        's návratem do vypnuté střední polohy',
        [false, true, false],
        [true, false, true],
      ),
      (
        nc ? DeviceKind.sel3NcRetOff : DeviceKind.sel3NoRetOff,
        's aretací a návratem do vypnuté polohy',
        [false, true, true],
        [false, false, true],
      ),
      (
        nc ? DeviceKind.sel3NcMOff : DeviceKind.sel3NoMOff,
        's aretací, střed vypnut',
        [true, true, true],
        [true, false, true],
      ),
      (
        nc ? DeviceKind.sel3NcSrMid : DeviceKind.sel3NoSrMid,
        's návratem a aretací uprostřed',
        [false, true, false],
        [false, true, false],
      ),
      (
        nc ? DeviceKind.sel3NcSrMm : DeviceKind.sel3NoSrMm,
        's návratem a aretací dvou poloh',
        [false, true, true],
        [false, true, true],
      ),
      (
        nc ? DeviceKind.sel3NcM : DeviceKind.sel3NoM,
        's aretací',
        [true, true, true],
        [false, false, true],
      ),
    ]) {
      b
        ..switchContact(nc)
        ..dash(blade, 0, -11, 0)
        ..turn(-11);
      for (final (i, latch) in latches.indexed) {
        final x = -3 - i * 2.6;
        if (latch) {
          b.poly([(x - .6, -1), (x, 0), (x + .6, -1)]);
        } else {
          b.poly([(x - .5, -.9), (x + .5, -.45), (x - .5, 0)], closed: true);
        }
      }
      b.positions(-12, active);
      add(kind, 'Třípolohový přepínač, $label, $name');
    }
  }

  b
    ..switchContact(true)
    ..dash(_nc, 0, -4, 0)
    ..line(-4, -1.8, -4, 1.8)
    ..arc(-4, 0, 1.8, 90, 270);
  add(DeviceKind.estop, 'Nouzové zastavení, rozpínací');
  b
    ..contact(0)
    ..dash(_no, 0, -5, 0)
    ..poly([(-5, 0), (-6.5, -1.5), (-8, 0), (-6.5, 1.5)], closed: true)
    ..pair('BN', 'BK');
  add(DeviceKind.prox, 'Bezdotykový snímač, spínací', 'B');
  b
    ..switchContact(false)
    ..dash(_no, 0, -4, 0)
    ..line(-4, 0, -6, 0)
    ..circle(-7, 0, 1)
    ..line(-5, 0, -5, 1);
  add(DeviceKind.keyNo, 'Klíčový spínač, spínací');
  for (final nc in [false, true]) {
    b
      ..switchContact(nc)
      ..dash(nc ? _nc : _no, 0, -4, 0)
      ..rect(-8, -1.5, -4, 1.5)
      ..text(-6, 0, nc ? 'θ' : 'p', 1.6);
    add(
      nc ? DeviceKind.tempNc : DeviceKind.pressureNo,
      nc ? 'Teplotní spínač, rozpínací' : 'Tlakový spínač, spínací',
      'B',
    );
  }
  for (final (kind, name, op) in [
    (DeviceKind.coCam, 'Přepínač ovládaný vačkou', _Operator.cam),
    (DeviceKind.coRoller, 'Přepínač ovládaný kladkou', _Operator.roller),
    (
      DeviceKind.coCamprof,
      'Přepínač ovládaný profilem vačky',
      _Operator.camProfile,
    ),
    (DeviceKind.coMan, 'Ruční přepínač', _Operator.manual),
  ]) {
    b
      ..changeover()
      ..operatorMark(1, op);
    add(kind, name, op == _Operator.manual ? 'S' : 'B');
  }
  b
    ..line(0, -4, 0, -2)
    ..line(4, -4, 4, -2)
    ..line(0, 4, 0, 2)
    ..line(4, 4, 4, 2)
    ..line(0, -2, 4, 2)
    ..line(4, -2, 0, 2)
    ..operatorMark(2, _Operator.manual)
    ..pin(0, -4, '1')
    ..pin(4, -4, '2')
    ..pin(0, 4, '3')
    ..pin(4, 4, '4');
  add(DeviceKind.coInter, 'Ruční křížový přepínač');
  b
    ..rect(-3, -1, 11, 6)
    ..line(-3, 6, 11, -1)
    ..row(-4, ['+', '-'], from: -1)
    ..text(1, 4, 'p', 1.8)
    ..text(8, 2, 'I', 1.8);
  add(DeviceKind.transmitter, 'Měřicí převodník tlaku na proud', 'B');
  b
    ..line(0, -4, 0, -3)
    ..rect(-1.2, -3, 1.2, 3)
    ..line(0, 3, 0, 4)
    ..line(-3.2, 2.6, -2.2, 2.6)
    ..line(-2.2, 2.6, 2.2, -2.6)
    ..text(2.6, 2.4, 'θ', 1.6, centered: false)
    ..pair('T1', 'T2');
  add(DeviceKind.ptc, 'Termistor PTC', 'B');

  for (final (keys, name, op, load, trip) in [
    (
      [
        DeviceKind.disconnector,
        DeviceKind.isol2,
        DeviceKind.threePoleDisconnector,
        DeviceKind.isol4,
      ],
      'odpojovač',
      null,
      false,
      false,
    ),
    (
      [
        DeviceKind.isol1Lock,
        DeviceKind.isol2Lock,
        DeviceKind.isol3Lock,
        DeviceKind.isol4Lock,
      ],
      'uzamykatelný odpojovač',
      _Operator.lock,
      false,
      false,
    ),
    (
      [
        DeviceKind.swdisc1,
        DeviceKind.swdisc2,
        DeviceKind.swdisc3,
        DeviceKind.swdisc4,
      ],
      'odpínač',
      null,
      true,
      false,
    ),
    (
      [
        DeviceKind.swdisc1Trip,
        DeviceKind.swdisc2Trip,
        DeviceKind.swdisc3Trip,
        DeviceKind.swdisc4Trip,
      ],
      'odpínač se samočinným vypnutím',
      null,
      true,
      true,
    ),
    (
      [DeviceKind.mainSw1, DeviceKind.mainSw2, DeviceKind.disc3],
      'hlavní vypínač',
      _Operator.manual,
      false,
      false,
    ),
    (
      [
        DeviceKind.swdisc1Turn,
        DeviceKind.swdisc2Turn,
        DeviceKind.swdisc3Turn,
        DeviceKind.swdisc4Turn,
      ],
      'otočný odpínač',
      _Operator.turn,
      true,
      false,
    ),
  ]) {
    for (final (index, kind) in keys.indexed) {
      final n = index + 1;
      for (var i = 0; i < n; i++) {
        final x = i * 8.0;
        b
          ..contact(x)
          ..line(x - .8, -2, x + .8, -2);
        if (load) b.circle(x, -2.7, .7);
        if (trip) b.trip(x);
      }
      if (op == _Operator.manual) {
        b
          ..dash(-5, 0, _no, 0)
          ..line(-5, -1.5, -5, 1.5)
          ..line(-5, -1.5, -6.5, -1.5);
      } else if (op != null) {
        b.operatorMark(_no, op);
      }
      if (n > 1) b.dash(op == null ? _no : -5, 0, index * 8 + _no, 0);
      b.poles(n, neutral: n == 4);
      add(
        kind,
        kind == DeviceKind.disconnector
            ? 'Odpojovač'
            : '${_poleNames[index]} $name',
        'Q',
      );
    }
  }
}

const _poleNames = ['Jednopólový', 'Dvoupólový', 'Třípólový', 'Čtyřpólový'];

void _protection(_Builder b) {
  void add(DeviceKind kind, String name, [String prefix = 'F']) =>
      b.add(kind, name, SymbolCategory.protection, prefix);
  for (var i = 0; i < 4; i++) {
    final n = i + 1;
    final end = i * 8.0;
    final poles = _poleNames[i];
    for (final thermal in [false, true]) {
      for (var j = 0; j < n; j++) {
        b
          ..contact(j * 8.0)
          ..breaker(j * 8.0);
      }
      b
        ..dash(-5, 0, end + _no, 0)
        ..poles(n);
      if (thermal) {
        b.release();
        add(
          [
            DeviceKind.cb1Tm,
            DeviceKind.cb2Tm,
            DeviceKind.cb3Tm,
            DeviceKind.cb4Tm,
          ][i],
          '$poles jistič s tepelnou a elektromagnetickou spouští',
          n >= 3 ? 'Q' : 'F',
        );
      } else {
        b
          ..rect(-9, -1.5, -5, 1.5)
          ..text(-7, 0, 'I>', 1.6);
        add(
          [
            DeviceKind.breaker,
            DeviceKind.cb2,
            DeviceKind.threePoleBreaker,
            DeviceKind.cb4,
          ][i],
          n == 1 ? 'Jistič' : '$poles jistič',
          n >= 3 ? 'Q' : 'F',
        );
      }
    }
    for (var j = 0; j < n; j++) {
      b.contact(j * 8.0);
    }
    b
      ..rect(-1.5, 2.6, end + 1.5, 3.4)
      ..dash(-5, 0, end + _no, 0)
      ..rect(-11, -1.5, -5, 1.5)
      ..text(-8, 0, 'IΔ', 1.6)
      ..poles(n, neutral: n == 4);
    add(
      [DeviceKind.rcd1, DeviceKind.rcd2, DeviceKind.rcd3, DeviceKind.rcd4][i],
      '$poles proudový chránič',
    );
    if (n == 4) continue;
    for (var j = 0; j < n; j++) {
      b
        ..contact(j * 8.0)
        ..breaker(j * 8.0);
    }
    b
      ..dash(-5, 0, end + _no, 0)
      ..poles(n);
    if (n == 3) {
      b
        ..rect(-13, -1.5, -5, 1.5)
        ..text(-9, 0, 'I>  θ>', 1.6);
    } else {
      b.release(rotary: true);
    }
    add(
      [DeviceKind.mcb1, DeviceKind.mcb2, DeviceKind.mps3][i],
      '$poles motorový spouštěč',
      'Q',
    );
    for (final hbc in [false, true]) {
      for (var j = 0; j < n; j++) {
        final x = j * 8.0;
        b
          ..line(x, -4, x, 4)
          ..rect(x - 1.2, -2.6, x + 1.2, 2.6);
        if (hbc)
          b
            ..line(x - 1.2, -1.8, x + 1.2, -1.8)
            ..line(x - 1.2, 1.8, x + 1.2, 1.8);
      }
      b.poles(n);
      final name = '${poles.substring(0, poles.length - 1)}á';
      if (hbc) {
        add(
          [DeviceKind.fuseHbc1, DeviceKind.fuseHbc2, DeviceKind.fuseHbc3][i],
          '$name výkonová pojistka nn (HBC)',
        );
      } else {
        add(
          [DeviceKind.fuse, DeviceKind.fuse2, DeviceKind.fuse3][i],
          n == 1 ? 'Pojistka' : '$name pojistka',
        );
      }
    }
    for (final (keys, name, bar, circle, motor) in [
      (
        [DeviceKind.fuseSw1, DeviceKind.fuseSw2, DeviceKind.fuseSw3],
        'pojistkový spínač',
        false,
        false,
        false,
      ),
      (
        [DeviceKind.fuseDisc1, DeviceKind.fuseDisc2, DeviceKind.fuseDisc3],
        'pojistkový odpojovač',
        true,
        false,
        false,
      ),
      (
        [
          DeviceKind.fuseSwdisc1,
          DeviceKind.fuseSwdisc2,
          DeviceKind.fuseSwdisc3,
        ],
        'pojistkový odpínač',
        true,
        true,
        false,
      ),
      (
        [DeviceKind.fuseMcb1, DeviceKind.fuseMcb2, DeviceKind.fuseMcb3],
        'pojistkový odpojovač s motorovým spouštěčem',
        true,
        false,
        true,
      ),
    ]) {
      for (var j = 0; j < n; j++) {
        final x = j * 8.0;
        b.fuseBlade(x);
        if (bar) b.line(x - .8, -2, x + .8, -2);
        if (circle) b.circle(x, -2.7, .7);
      }
      b
        ..dash(-5, 0, end - 1.6, 0)
        ..poles(n);
      if (motor) {
        b.release(rotary: true);
      } else {
        b.line(-5, -1.5, -5, 1.5);
      }
      add(keys[i], '$poles $name', motor ? 'Q' : 'F');
    }

    b.rect(-2, -2.5, end + 2, 2.5);
    for (var j = 0; j < n; j++) {
      final x = j * 8.0;
      b
        ..line(x, -4, x, -2.5)
        ..line(x, 2.5, x, 4)
        ..poly([
          (x, -2.5),
          (x, -1),
          (x + 1.2, -1),
          (x + 1.2, 1),
          (x, 1),
          (x, 2.5),
        ]);
    }
    b.poles(n);
    add(
      [DeviceKind.ol1, DeviceKind.ol2, DeviceKind.ol3][i],
      'Tepelné nadproudové relé $n P',
    );
    b
      ..rect(-3, -3, end + 3, 3)
      ..line(-3, 0, end + 3, 0);
    for (var j = 0; j < n; j++) {
      final x = j * 8.0;
      b
        ..line(x, -4, x, -3)
        ..line(x, 3, x, 4)
        ..poly([
          (x - 1, -1),
          (x - .2, -1),
          (x - .2, -2.2),
          (x + .8, -2.2),
          (x + .8, -1),
          (x + 1.6, -1),
        ])
        ..text(x, 1.5, 'I>', 1.5);
    }
    b.poles(n);
    add(
      [DeviceKind.olm1, DeviceKind.olm2, DeviceKind.olm3][i],
      'Tepelné a elektromagnetické nadproudové relé $n P',
    );
  }
  for (final (kind, n, neutral) in [
    (DeviceKind.rcbo1n, 2, true),
    (DeviceKind.rcbo2, 2, false),
    (DeviceKind.rcbo3n, 4, true),
    (DeviceKind.rcbo4, 4, false),
  ]) {
    for (var i = 0; i < n; i++) {
      final x = i * 8.0;
      b.contact(x);
      if (!neutral || i < n - 1) b.breaker(x);
    }
    b
      ..rect(-1.5, 2.6, (n - 1) * 8 + 1.5, 3.4)
      ..dash(-5, 0, (n - 1) * 8 + _no, 0)
      ..release()
      ..rect(-20, -1.5, -14, 1.5)
      ..text(-17, 0, 'IΔ', 1.6)
      ..poles(n, neutral: neutral);
    add(
      kind,
      'Proudový chránič s jističem (RCBO) ${neutral ? '${n - 1}P+N' : '${n}P'}',
    );
  }
  b
    ..line(0, -4, 0, -3)
    ..rect(-1.2, -3, 1.2, 3)
    ..line(0, 3, 0, 4)
    ..line(-2.4, 3, 1, -.6)
    ..line(1, -.6, 2.4, -.6)
    ..poly([(-2.6, 3.4), (-1.6, 3.1), (-2.2, 2.4)], fill: true)
    ..pair('L', 'PE');
  add(DeviceKind.spd, 'Svodič přepětí');
  b
    ..line(0, -4, 0, 0)
    ..line(-3, 0, 3, 0)
    ..line(-2, 1.2, 2, 1.2)
    ..line(-1, 2.4, 1, 2.4)
    ..pin(0, -4, '1');
  add(DeviceKind.earthElectrode, 'Zemnič', 'E');
}

// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'wire_numbering.dart';

final _numericRun = RegExp('[0-9]+');
String wireNumberKey(String value) =>
    value.toLowerCase().replaceAllMapped(_numericRun, (m) {
      final run = m[0]!;
      var i = 0;
      while (i < run.length - 1 && run.codeUnitAt(i) == 48) {
        i++;
      }
      return run.substring(i);
    });

String _checkedKey(String number) {
  if (number.isEmpty ||
      number.runes.length > WireNumbering.maxNumber ||
      WireNumbering.forbidden.hasMatch(number)) {
    throw const EcadException(
      Msg.invalidWireNumber,
      code: 'invalid_wire_number',
    );
  }
  return wireNumberKey(number);
}

final class _NumberPool {
  _NumberPool(this.owner, this.series) {
    final s = series;
    if (s.start < 1 || s.start > 1000000 || s.step < 1 || s.step > 1000000) {
      throw const EcadException(
        Msg.invalidNumberingStep,
        code: 'invalid_numbering',
      );
    }
    if (s.digits < 1 ||
        s.digits > WireNumbering.maxDigits ||
        s.prefix.runes.length > WireNumbering.maxPrefix ||
        WireNumbering.forbidden.hasMatch(s.prefix)) {
      throw const EcadException(
        Msg.invalidWireSeries,
        code: 'invalid_numbering',
      );
    }
    if (s.fields.toSet().length != s.fields.length ||
        !s.fields.contains(WireNumberField.counter) ||
        s.separator.runes.length > 8 ||
        WireNumbering.forbidden.hasMatch(s.separator)) {
      throw const EcadException(
        Msg.wireFormatInvalid,
        code: 'invalid_numbering',
      );
    }
    if (s.reserved.length + s.ranges.length > WireNumbering.maxInputs)
      throw const EcadException(Msg.wireNumberLimit, code: 'limit_exceeded');
    var end = 0;
    for (final range in s.ranges) {
      if (range.first <= end ||
          range.last < range.first ||
          range.last > WireNumberRange.maximum)
        throw invalidWireRange;
      end = range.last;
    }
    for (final number in s.reserved) {
      if (!reserved.add(_checkedKey(number))) _inUse(number);
    }
  }

  final WireNumbering owner;
  final WireNumberSeries series;
  final reserved = <String>{};
  final used =
      <
        (String, String),
        ({String number, WireNumberTarget target, bool fixed})
      >{};
  final counters = <String, int>{};

  String _group(WireNumberTarget t) {
    switch (series.scope) {
      case WireNumberScope.project:
        return '';
      case WireNumberScope.sheet:
        return t.sheet.id;
      case WireNumberScope.structure:
        return t.sheet.structure.key;
      case WireNumberScope.potentialKind:
        final p = owner._potentials.forNet(owner._net(t));
        if (p == null) return 'unknown';
        if (p.conflict != null) return 'conflict';
        return p.source.protective ? 'protective' : 'supply';
    }
  }

  Never _inUse(String number) =>
      throw EcadException(
        Msg.wireNumberInUse(number),
        code: 'wire_number_in_use',
      );

  void claim(WireNumberTarget t, String number, bool fixed) {
    final key = _checkedKey(number);
    if (reserved.contains(key)) _inUse(number);
    final slot = (_group(t), key);
    final previous = used[slot];
    if (previous != null &&
        (!fixed ||
            !previous.fixed ||
            previous.number != number ||
            owner._net(previous.target) != owner._net(t)))
      _inUse(number);
    used[slot] = (number: number, target: t, fixed: fixed);
  }

  int _availableCounter(int n) {
    final ranges = series.ranges;
    var low = 0, high = ranges.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (ranges[mid].last < n) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    for (var i = low; i < ranges.length && ranges[i].first <= n; i++) {
      if (n <= ranges[i].last)
        n += ((ranges[i].last - n) ~/ series.step + 1) * series.step;
    }
    if (n > WireNumberRange.maximum) throw invalidWireRange;
    return n;
  }

  String _format(WireNumberTarget t, int n) {
    final fields = series.fields.map(
      (f) => switch (f) {
        WireNumberField.counter => n.toString().padLeft(series.digits, '0'),
        WireNumberField.sheet => t.sheet.number,
        WireNumberField.column =>
          t.address?.column.toString() ??
              (throw const EcadException(
                Msg.wireNumberColumnMissing,
                code: 'missing_wire_column',
              )),
      },
    );
    return series.prefix + fields.join(series.separator);
  }

  String allocate(WireNumberTarget t) {
    final group = _group(t);
    while (true) {
      final n = _availableCounter(counters[group] ?? series.start);
      counters[group] = n + series.step;
      final number = _format(t, n);
      final key = _checkedKey(number);
      if (reserved.contains(key) || used.containsKey((group, key))) continue;
      used[(group, key)] = (number: number, target: t, fixed: false);
      return number;
    }
  }
}

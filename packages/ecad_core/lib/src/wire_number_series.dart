// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'wire_numbering.dart';

final _numericRun = RegExp('[0-9]+');
String wireNumberKey(String value) =>
    printedTextKey(value).replaceAllMapped(_numericRun, (m) {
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

WireNumberBook _issueBook(
  WireNumberSeries series,
  List<WireNumberBinding> bindings,
  int nextId,
  bool visible,
  List<PendingWireMove> moves,
  Iterable<String> pending,
) {
  final held = <String>[];
  if (pending.isNotEmpty) {
    final used = {
      for (final b in bindings) wireNumberKey(b.number),
      for (final move in moves)
        for (final b in move.bindings) wireNumberKey(b.number),
    };
    final reserved = [...series.reserved];
    for (final value in pending) {
      (used.contains(wireNumberKey(value)) ? held : reserved).add(value);
    }
    if (reserved.length != series.reserved.length)
      series = series.withReservations(reserved);
  }
  return WireNumberBook(
    series: series,
    bindings: bindings,
    nextId: nextId,
    visible: visible,
    pendingMoves: moves,
    pendingReservations: held,
  );
}

final class _NumberPool {
  _NumberPool(
    this.owner,
    this.series, {
    List<PendingWireMove> moves = const [],
    Iterable<String> pending = const [],
  }) {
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
    if (s.reserved.length + s.ranges.length + pending.length >
        WireNumbering.maxInputs)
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
    for (final value in pending) {
      final key = _checkedKey(value);
      if (reserved.contains(key) || !held.add(key)) _inUse(value);
    }
    for (final move in moves) {
      for (final b in move.bindings) {
        final key = _checkedKey(b.number);
        if (reserved.contains(key)) _inUse(b.number);
        held.add(key);
      }
    }
  }

  final WireNumbering owner;
  final WireNumberSeries series;
  final reserved = <String>{};
  final held = <String>{};
  final used =
      <
        (String, String),
        ({String number, WireNumberTarget target, bool fixed})
      >{};
  final counters = <String, int>{};

  Iterable<String> _groups(WireNumberTarget t) {
    switch (series.scope) {
      case WireNumberScope.project:
        return const [''];
      case WireNumberScope.sheet:
        return {t.sheet.id, for (final s in t.sheets) s.id};
      case WireNumberScope.structure:
        return {
          t.sheet.structure.key,
          for (final s in t.sheets) s.structure.key,
        };
      case WireNumberScope.potentialKind:
        final p = owner._potentials.forNet(owner._net(t));
        if (p == null) return const ['unknown'];
        if (p.conflict != null) return const ['conflict'];
        return [p.source.protective ? 'protective' : 'supply'];
    }
  }

  Never _inUse(String number) =>
      throw EcadException(
        Msg.wireNumberInUse(number),
        code: 'wire_number_in_use',
      );

  void claim(
    WireNumberTarget t,
    String number,
    bool fixed, {
    bool retained = false,
    bool checkOnly = false,
  }) {
    final key = _checkedKey(number);
    if (reserved.contains(key) ||
        !retained && held.contains(key) ||
        _inReservedRange(t, key))
      _inUse(number);
    for (final group in _groups(t)) {
      final slot = (group, key);
      final previous = used[slot];
      if (previous != null &&
          (!fixed ||
              !previous.fixed ||
              previous.number != number ||
              owner._net(previous.target) != owner._net(t))) {
        if (!retained) _inUse(number);
        throw EcadException(
          Msg.wireRouteConflict(
            number,
            previous.target.firstWireId,
            t.firstWireId,
          ),
          code: 'wire_number_in_use',
        );
      }
      if (!checkOnly) used[slot] = (number: number, target: t, fixed: fixed);
    }
  }

  int _rangeIndex(int n) {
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
    return low;
  }

  int _availableCounter(int n) {
    final ranges = series.ranges;
    for (
      var i = _rangeIndex(n);
      i < ranges.length && ranges[i].first <= n;
      i++
    ) {
      if (n <= ranges[i].last)
        n += ((ranges[i].last - n) ~/ series.step + 1) * series.step;
    }
    if (n > WireNumberRange.maximum) throw invalidWireRange;
    return n;
  }

  (String, String) _affixes(WireNumberTarget t) {
    final fields = series.fields;
    final k = fields.indexOf(WireNumberField.counter);
    String part(WireNumberField f) => switch (f) {
      WireNumberField.sheet => t.sheet.number,
      WireNumberField.column =>
        t.address?.column.toString() ??
            (throw const EcadException(
              Msg.wireNumberColumnMissing,
              code: 'missing_wire_column',
            )),
      WireNumberField.counter => '',
    };
    return (
      series.prefix + fields.take(k + 1).map(part).join(series.separator),
      fields.skip(k).map(part).join(series.separator),
    );
  }

  String _format((String, String) affixes, int n) =>
      affixes.$1 + n.toString().padLeft(series.digits, '0') + affixes.$2;

  bool _inReservedRange(WireNumberTarget t, String key) {
    if (series.ranges.isEmpty ||
        t.address == null && series.fields.contains(WireNumberField.column))
      return false;
    final affixes = _affixes(t);
    // A numeric neighbour can share the counter's run when the separator is empty.
    final start = wireNumberKey('${affixes.$1}1').length - 1;
    final end = key.length - wireNumberKey('1${affixes.$2}').length + 1;
    if (end <= start || end - start > WireNumbering.maxDigits) return false;
    final n = int.tryParse(key.substring(start, end), radix: 10);
    if (n == null || n <= 0 || wireNumberKey(_format(affixes, n)) != key)
      return false;
    final index = _rangeIndex(n);
    return index < series.ranges.length && series.ranges[index].first <= n;
  }

  String allocate(WireNumberTarget t) {
    final groups = _groups(t);
    final group = groups.first;
    final affixes = _affixes(t);
    while (true) {
      final n = _availableCounter(counters[group] ?? series.start);
      counters[group] = n + series.step;
      final number = _format(affixes, n);
      final key =
          affixes.$1.isEmpty && affixes.$2.isEmpty
              ? n.toString()
              : _checkedKey(number);
      if (reserved.contains(key) ||
          held.contains(key) ||
          groups.any((g) => used.containsKey((g, key))))
        continue;
      for (final g in groups) {
        used[(g, key)] = (number: number, target: t, fixed: false);
      }
      return number;
    }
  }
}

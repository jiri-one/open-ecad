// SPDX-License-Identifier: GPL-3.0-or-later
part of 'model.dart';

enum WireNumberScope { project, structure, sheet, potentialKind }

enum WireNumberField { sheet, column, group, counter }

typedef FixedWireNumber = ({String wireId, String number});

const invalidWireBinding = EcadException(
  Msg.wireBindingInvalid,
  code: 'invalid_wire_binding',
);
const invalidWireRange = EcadException(
  Msg.wireRangeInvalid,
  code: 'invalid_wire_range',
);

final class WireNumberRange {
  const WireNumberRange(this.first, this.last);
  final int first, last;
  static const maximum = 999999999999;
  Map<String, Object> toJson() => {'first': first, 'last': last};
  factory WireNumberRange.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaWireRange,
      allowed: const {'first', 'last'},
    );
    return WireNumberRange(
      jsonInteger(map, 'first', max: maximum),
      jsonInteger(map, 'last', max: maximum),
    );
  }
}

final class WireNumberSeries {
  WireNumberSeries({
    this.start = 1,
    this.step = 1,
    this.digits = 1,
    String prefix = '',
    this.scope = WireNumberScope.project,
    String separator = '-',
    List<WireNumberField>? fields,
    List<String> reserved = const [],
    List<WireNumberRange> ranges = const [],
  }) : prefix = printedIdentifier(prefix),
       separator = printedIdentifier(separator),
       fields = List.unmodifiable(fields ?? defaultFields(scope)),
       reserved = List.unmodifiable(reserved.map(printedIdentifier)),
       ranges = List.unmodifiable(
         ranges.toList()..sort((a, b) => a.first.compareTo(b.first)),
       );

  final int start, step, digits;
  final String prefix, separator;
  final WireNumberScope scope;
  final List<WireNumberField> fields;
  final List<String> reserved;
  final List<WireNumberRange> ranges;

  static List<WireNumberField> defaultFields(WireNumberScope scope) =>
      switch (scope) {
        WireNumberScope.project => const [WireNumberField.counter],
        WireNumberScope.sheet => const [
          WireNumberField.sheet,
          WireNumberField.counter,
        ],
        _ => const [WireNumberField.group, WireNumberField.counter],
      };

  static bool supports(WireNumberScope scope, List<WireNumberField> fields) =>
      fields.toSet().length == fields.length &&
      fields.contains(WireNumberField.counter) &&
      switch (scope) {
        WireNumberScope.project => !fields.contains(WireNumberField.group),
        WireNumberScope.sheet =>
          fields.contains(WireNumberField.sheet) &&
              !fields.contains(WireNumberField.group),
        _ => fields.contains(WireNumberField.group),
      };

  WireNumberSeries withReservations(List<String> labels) => WireNumberSeries(
    start: start,
    step: step,
    digits: digits,
    prefix: prefix,
    scope: scope,
    separator: separator,
    fields: fields,
    reserved: labels,
    ranges: ranges,
  );

  Map<String, Object> toJson() => {
    'start': start,
    'step': step,
    'digits': digits,
    'prefix': prefix,
    'scope': scope.name,
    'fields': fields.map((f) => f.name).toList(),
    'separator': separator,
    'reserved': reserved,
    'ranges': ranges.map((r) => r.toJson()).toList(),
  };
  factory WireNumberSeries.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaWireSeries,
      allowed: const {
        'start',
        'step',
        'digits',
        'prefix',
        'scope',
        'fields',
        'separator',
        'reserved',
        'ranges',
      },
    );
    return WireNumberSeries(
      start: jsonInteger(map, 'start'),
      step: jsonInteger(map, 'step'),
      digits: jsonInteger(map, 'digits'),
      prefix: jsonString(map, 'prefix'),
      scope: jsonEnum(map, 'scope', WireNumberScope.values),
      fields: [
        for (final f in jsonList(
          map,
          'fields',
          max: WireNumberField.values.length,
        ))
          WireNumberField.values.where((v) => v.name == f).firstOrNull ??
              (throw invalidWireBinding),
      ],
      separator: jsonString(map, 'separator'),
      reserved: [
        for (final s in jsonList(map, 'reserved', max: 1000))
          if (s is String) s else throw invalidWireBinding,
      ],
      ranges:
          jsonList(
            map,
            'ranges',
            max: 1000,
          ).map(WireNumberRange.fromJson).toList(),
    );
  }
}

final class WireNumberBinding {
  WireNumberBinding({
    required this.id,
    required this.wireId,
    required String number,
    required this.fixed,
    required this.from,
    required this.to,
    Map<String, Vec2> offsets = const {},
  }) : number = printedIdentifier(number),
       offsets = Map.unmodifiable(offsets);
  final int id;
  final String wireId, number;
  final bool fixed;
  final WireEndpoint? from, to;
  final Map<String, Vec2> offsets;
  WireNumberBinding withOffsets(Map<String, Vec2> values) => WireNumberBinding(
    id: id,
    wireId: wireId,
    number: number,
    fixed: fixed,
    from: from,
    to: to,
    offsets: values,
  );
  Map<String, Object> toJson() => {
    'id': id,
    'wireId': wireId,
    'number': number,
    'fixed': fixed,
    if (from != null) 'from': from!.toJson(),
    if (to != null) 'to': to!.toJson(),
    if (offsets.isNotEmpty)
      'offsets': offsets.map((key, p) => MapEntry(key, p.toJson())),
  };
  factory WireNumberBinding.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaWireBinding,
      allowed: const {
        'id',
        'wireId',
        'number',
        'fixed',
        'from',
        'to',
        'offsets',
      },
    );
    return WireNumberBinding(
      id: jsonInteger(map, 'id'),
      wireId: jsonString(map, 'wireId', max: 533),
      number: jsonString(map, 'number', max: 128),
      fixed: jsonBool(map, 'fixed'),
      from: map.containsKey('from') ? WireEndpoint.fromJson(map['from']) : null,
      to: map.containsKey('to') ? WireEndpoint.fromJson(map['to']) : null,
      offsets:
          map.containsKey('offsets')
              ? jsonObject(
                map['offsets'],
                Msg.schemaWireBinding,
              ).map((key, p) => MapEntry(key, Vec2.fromJson(p)))
              : const {},
    );
  }
}

final class PendingWireMove {
  PendingWireMove(
    this.projectId,
    this.fragmentId,
    List<WireNumberBinding> bindings,
  ) : bindings = List.unmodifiable(bindings);

  final String projectId, fragmentId;
  final List<WireNumberBinding> bindings;

  Map<String, Object> toJson() => {
    'projectId': projectId,
    'fragmentId': fragmentId,
    'bindings': bindings.map((b) => b.toJson()).toList(),
  };

  factory PendingWireMove.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaWireBook,
      allowed: const {'projectId', 'fragmentId', 'bindings'},
    );
    return PendingWireMove(
      jsonString(map, 'projectId'),
      jsonString(map, 'fragmentId'),
      jsonList(
        map,
        'bindings',
        max: ProjectLimits.maxWires + ProjectLimits.maxPorts,
      ).map(WireNumberBinding.fromJson).toList(),
    );
  }
}

final class WireNumberBook {
  factory WireNumberBook.empty() =>
      WireNumberBook(series: WireNumberSeries(), nextId: 1, bindings: const []);
  WireNumberBook({
    required this.series,
    required this.nextId,
    required List<WireNumberBinding> bindings,
    this.visible = true,
    List<PendingWireMove> pendingMoves = const [],
    List<String> pendingReservations = const [],
  }) : bindings = _ordered(bindings),
       pendingMoves = List.unmodifiable(pendingMoves),
       pendingReservations = List.unmodifiable(
         pendingReservations.map(printedIdentifier),
       );
  // A local edit and a full rebuild must serialize the same binding order.
  static List<WireNumberBinding> _ordered(List<WireNumberBinding> values) {
    for (var i = 1; i < values.length; i++) {
      if (values[i - 1].id > values[i].id) {
        return List.unmodifiable(
          values.toList()..sort((a, b) => a.id.compareTo(b.id)),
        );
      }
    }
    return List.unmodifiable(values);
  }

  final WireNumberSeries series;
  final int nextId;
  final bool visible;
  final List<WireNumberBinding> bindings;
  final List<PendingWireMove> pendingMoves;
  Iterable<WireNumberBinding> get pendingBindings =>
      pendingMoves.expand((m) => m.bindings);
  final List<String> pendingReservations;
  bool _sameContent(WireNumberBook? other) =>
      other != null &&
      nextId == other.nextId &&
      visible == other.visible &&
      _sameJson(series.toJson(), other.series.toJson()) &&
      _sameJson(pendingReservations, other.pendingReservations) &&
      _sameItems(pendingMoves, other.pendingMoves, (m) => m.toJson()) &&
      _sameItems(bindings, other.bindings, (b) => b.toJson());
  WireNumberBook copyWith({bool? visible, List<WireNumberBinding>? bindings}) =>
      WireNumberBook(
        series: series,
        nextId: nextId,
        visible: visible ?? this.visible,
        bindings: bindings ?? this.bindings,
        pendingMoves: pendingMoves,
        pendingReservations: pendingReservations,
      );
  Map<String, Object> toJson({JsonRecords records = encodeRecords}) => {
    'series': series.toJson(),
    'nextId': nextId,
    'visible': visible,
    'bindings': records(bindings, (v) => v.toJson()),
    if (pendingMoves.isNotEmpty)
      'pendingMoves': records(pendingMoves, (m) => m.toJson()),
    if (pendingReservations.isNotEmpty)
      'pendingReservations': pendingReservations,
  };
  factory WireNumberBook.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaWireBook,
      allowed: const {
        'series',
        'nextId',
        'visible',
        'bindings',
        'pendingMoves',
        'pendingReservations',
      },
    );
    return WireNumberBook(
      series: WireNumberSeries.fromJson(map['series']),
      nextId: jsonInteger(map, 'nextId'),
      visible: jsonBool(map, 'visible'),
      pendingMoves: [
        if (map.containsKey('pendingMoves'))
          for (final m in jsonList(
            map,
            'pendingMoves',
            max: ProjectLimits.maxWires + ProjectLimits.maxPorts,
          ))
            PendingWireMove.fromJson(m),
      ],
      pendingReservations: [
        if (map.containsKey('pendingReservations'))
          for (final value in jsonList(map, 'pendingReservations', max: 1000))
            if (value is String) value else throw invalidWireBinding,
      ],
      bindings:
          jsonList(
            map,
            'bindings',
            max: ProjectLimits.maxWires + ProjectLimits.maxPorts,
          ).map(WireNumberBinding.fromJson).toList(),
    );
  }
}

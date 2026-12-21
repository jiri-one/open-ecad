// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'catalog.dart';
import 'model.dart';

const invalidPackage = EcadException(
  Msg.invalidPackage,
  code: 'invalid_package',
);
const _invalid = EcadException(Msg.invalidCustomSymbol, code: 'invalid_symbol');

final class CustomSymbol {
  CustomSymbol({
    required this.key,
    required this.name,
    required this.revision,
    required this.drawing,
    this.scale = 1,
    this.library = '',
  }) {
    final ids = <String>{}, places = <Vec2>{};
    bool within(Vec2 p) => p.x.abs() <= 10000 && p.y.abs() <= 10000;
    bool positive(double n) => n > 0 && n <= 10000;
    final leads = <Vec2>{};
    for (final shape in drawing.graphics) {
      switch (shape) {
        case SymbolPath(:final points):
          if (points.length < 2 ||
              points.length > 4096 ||
              !points.every(within))
            throw _invalid;
          leads.addAll([points.first, points.last]);
        case SymbolCircle(:final center, :final radius):
          if (!within(center) || !positive(radius)) throw _invalid;
        case SymbolText(:final position, :final text, :final size):
          if (!within(position) ||
              !positive(size) ||
              text.length > 256 ||
              text.contains('\x00'))
            throw _invalid;
      }
    }
    final base = definitionFor(kind);
    if (!ProjectLimits.identifier.hasMatch(key) ||
        SymbolCatalog.byKey(key) != null ||
        library.trim() != library ||
        library.length > 128 ||
        library.contains('\x00') ||
        name.isEmpty ||
        name.trim() != name ||
        name.length > 128 ||
        name.contains('\x00') ||
        revision < 1 ||
        revision > ProjectLimits.maxRevision ||
        scale < 1 ||
        scale > 10 ||
        base.isLogical ||
        kind == DeviceKind.terminal ||
        drawing.category != base.category ||
        drawing.poles != base.poles ||
        drawing.prefix != base.prefix ||
        drawing.ports.length != base.ports.length ||
        drawing.graphics.isEmpty ||
        drawing.graphics.length > 1024 ||
        !positive(drawing.width) ||
        !positive(drawing.height))
      throw _invalid;
    for (final (i, p) in drawing.ports.indexed) {
      if (!ProjectLimits.identifier.hasMatch(p.id) ||
          !ids.add(p.id) ||
          p.label.isEmpty ||
          p.label.length > 128 ||
          p.label.contains('\x00') ||
          !places.add(p.position) ||
          !PortSide.values.any((s) => sideDirection(s) == p.direction) ||
          !within(p.position) ||
          p.position.snapped(10) != p.position ||
          !leads.contains(p.position) ||
          p.position.x.abs() > drawing.width / 2 ||
          p.position.y.abs() > drawing.height / 2 ||
          reservedPin(base.ports[i]) != reservedPin(p))
        throw _invalid;
    }
  }

  final String key, name, library;
  final int revision, scale;
  final SymbolDefinition drawing;
  DeviceKind get kind => drawing.kind;
  late final definition = SymbolDefinition(
    snapshot: this,
    kind: kind,
    prefix: drawing.prefix,
    category: drawing.category,
    width: drawing.width * scale,
    height: drawing.height * scale,
    poles: drawing.poles,
    ports: [
      for (final p in drawing.ports)
        PortDefinition(
          id: p.id,
          label: p.label,
          direction: p.direction,
          position: p.position * scale.toDouble(),
        ),
    ],
    graphics: [
      for (final g in drawing.graphics)
        switch (g) {
          SymbolPath() => SymbolPath(
            g.points.map((p) => p * scale.toDouble()),
            filled: g.filled,
            closed: g.closed,
          ),
          SymbolCircle() => SymbolCircle(
            g.center * scale.toDouble(),
            g.radius * scale,
            g.filled,
          ),
          SymbolText() => SymbolText(
            g.position * scale.toDouble(),
            g.text,
            g.size,
            g.centered,
          ),
        },
    ],
  );

  CustomSymbol copyWith({
    String? key,
    String? name,
    String? library,
    int? revision,
    int? scale,
    SymbolDefinition? drawing,
  }) => CustomSymbol(
    key: key ?? this.key,
    name: name ?? this.name,
    library: library ?? this.library,
    revision: revision ?? this.revision,
    scale: scale ?? this.scale,
    drawing: drawing ?? this.drawing,
  );

  bool same(CustomSymbol? other) =>
      identical(this, other) ||
      other != null && jsonEncode(toJson()) == jsonEncode(other.toJson());

  Map<String, Object?> toJson() => {
    'key': key,
    'name': name,
    if (library.isNotEmpty) 'library': library,
    'revision': revision,
    'scale': scale,
    'kind': kind.name,
    'width': drawing.width,
    'height': drawing.height,
    'ports': [
      for (final p in drawing.ports)
        {
          'id': p.id,
          'label': p.label,
          'position': p.position.toJson(),
          'direction': p.direction!.toJson(),
        },
    ],
    'graphics': [
      for (final g in drawing.graphics)
        switch (g) {
          SymbolPath() => {
            'points': g.points.map((p) => p.toJson()).toList(),
            'closed': g.closed,
            'filled': g.filled,
          },
          SymbolCircle() => {
            'center': g.center.toJson(),
            'radius': g.radius,
            'filled': g.filled,
          },
          SymbolText() => {
            'position': g.position.toJson(),
            'text': g.text,
            'size': g.size,
            'centered': g.centered,
          },
        },
    ],
  };

  factory CustomSymbol.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.schemaSymbol,
      allowed: const {
        'key',
        'name',
        'library',
        'revision',
        'scale',
        'kind',
        'width',
        'height',
        'ports',
        'graphics',
      },
    );
    final base = definitionFor(jsonEnum(m, 'kind', DeviceKind.values));
    PortDefinition pin(Object? v) {
      final p = jsonObject(
        v,
        Msg.schemaSymbol,
        allowed: const {'id', 'label', 'position', 'direction'},
      );
      return PortDefinition(
        id: jsonString(p, 'id', max: 128),
        label: jsonString(p, 'label', max: 128),
        position: Vec2.fromJson(p['position']),
        direction: Vec2.fromJson(p['direction']),
      );
    }

    SymbolPrimitive primitive(Object? v) {
      final p = jsonObject(v, Msg.schemaSymbol);
      if (p.containsKey('points'))
        return SymbolPath(
          jsonList(p, 'points', max: 4096).map(Vec2.fromJson),
          closed: jsonBool(p, 'closed'),
          filled: jsonBool(p, 'filled'),
        );
      if (p.containsKey('center'))
        return SymbolCircle(
          Vec2.fromJson(p['center']),
          jsonNumber(p, 'radius'),
          jsonBool(p, 'filled'),
        );
      return SymbolText(
        Vec2.fromJson(p['position']),
        jsonString(p, 'text', max: 256),
        jsonNumber(p, 'size'),
        jsonBool(p, 'centered'),
      );
    }

    return CustomSymbol(
      key: jsonString(m, 'key', max: 128),
      name: jsonString(m, 'name', max: 128),
      library: jsonString(m, 'library', max: 128, fallback: ''),
      revision: jsonInteger(m, 'revision'),
      scale: jsonInteger(m, 'scale'),
      drawing: SymbolDefinition(
        kind: base.kind,
        prefix: base.prefix,
        category: base.category,
        poles: base.poles,
        width: jsonNumber(m, 'width'),
        height: jsonNumber(m, 'height'),
        ports: jsonList(m, 'ports', max: 256).map(pin).toList(),
        graphics: jsonList(m, 'graphics', max: 1024).map(primitive).toList(),
      ),
    );
  }

  static String encode(Iterable<CustomSymbol> items) => jsonEncode({
    'format': 'open-ecad-iec',
    'version': 1,
    'symbols': items.map((s) => s.toJson()).toList(),
  });
  static List<CustomSymbol> decode(String source) {
    if (source.length > ProjectLimits.maxFileBytes) throw invalidPackage;
    final m = jsonObject(
      jsonDecode(source),
      Msg.schemaSymbol,
      allowed: const {'format', 'version', 'symbols'},
    );
    if (m['format'] != 'open-ecad-iec' || m['version'] != 1)
      throw invalidPackage;
    final entries =
        jsonList(
          m,
          'symbols',
          max: ProjectLimits.maxDevices,
        ).map(CustomSymbol.fromJson).toList();
    if (entries.isEmpty) throw invalidPackage;
    checkLibrary(entries);
    return entries;
  }
}

String? reservedPin(PortDefinition p) => switch (p.label) {
  'N' || "N'" || 'PE' || 'PEN' => p.label,
  _ => null,
};

void checkLibrary(List<CustomSymbol> symbols) {
  final keys = <String>{}, names = <String>{};
  if (symbols.length > ProjectLimits.maxDevices) throw invalidPackage;
  for (final s in symbols) {
    if (!keys.add(s.key) || !names.add(s.name.toLowerCase()))
      throw EcadException(Msg.symbolNameTaken(s.name), code: 'symbol_conflict');
  }
}

Map<String, List<CustomSymbol>> symbolLibraries(
  Iterable<CustomSymbol> symbols,
) {
  final groups = <String, List<CustomSymbol>>{};
  for (final s in symbols) {
    (groups[s.library] ??= []).add(s);
  }
  return groups;
}

extension ProjectSymbols on EcadProject {
  CustomSymbol? customSymbol(String key) =>
      findById(customSymbols, key, (s) => s.key);
  CustomSymbol? symbolConflict(CustomSymbol s) =>
      customSymbol(s.key) ??
      customSymbols
          .where((o) => o.name.toLowerCase() == s.name.toLowerCase())
          .firstOrNull;
  Iterable<SymbolDefinition> get symbols sync* {
    for (final library in symbolLibraries(customSymbols).values) {
      yield* library.map((s) => s.definition);
    }
    yield* SymbolCatalog.definitions;
  }

  Iterable<({Sheet page, Device device, CustomSymbol? snapshot})> symbolUses({
    String? key,
    DeviceKind? builtin,
  }) sync* {
    for (final page in pages) {
      for (final device in page.devices) {
        if (device.symbol case BuiltinSymbolSpec(
          :final snapshot,
          :final resolvedKind,
        )) {
          if (snapshot != null
              ? snapshot.key == key
              : builtin != null && resolvedKind == builtin)
            yield (page: page, device: device, snapshot: snapshot);
        }
      }
    }
  }
}

extension PinnedSymbol on Device {
  CustomSymbol? get snapshot => switch (symbol) {
    BuiltinSymbolSpec s => s.snapshot,
    _ => null,
  };
  SymbolDefinition get symbolDrawing =>
      snapshot?.definition ?? definitionFor(kind!);
}

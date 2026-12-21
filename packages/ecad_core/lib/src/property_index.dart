// SPDX-License-Identifier: GPL-3.0-or-later
import 'model.dart';

final class SheetUses {
  factory SheetUses(Sheet page) => _cache[page] ??= SheetUses._(page);
  static final _cache = Expando<SheetUses>();
  SheetUses._(Sheet page) {
    for (final d in page.devices) {
      (byComponent[d.componentId] ??= []).add(d);
      final layout = d.captionOverride;
      if (layout == null) {
        (byKind[d.captionKind] ??= []).add(d);
      } else {
        for (final field in layout.entries) {
          (byField[field.field] ??= {}).add(d);
        }
      }
      if (d.properties.values.isNotEmpty) stored.add(d);
    }
  }
  final byComponent = <String, List<Device>>{};
  final byKind = <CaptionKind, List<Device>>{};
  final byField = <String, Set<Device>>{};
  final stored = <Device>[];
}

void _track<K, V>(Map<K, Set<V>> groups, K key, V value, bool add) {
  if (add) {
    (groups[key] ??= {}).add(value);
  } else {
    final values = groups[key];
    if (values != null && values.remove(value) && values.isEmpty)
      groups.remove(key);
  }
}

typedef _Requirement = ({PropertyScope scope, int zeros});

final class PropertyIndex {
  static final _cache = Expando<PropertyIndex>();
  factory PropertyIndex(EcadProject project) =>
      _cache[project] ??= PropertyIndex._(project);
  PropertyIndex._(EcadProject project) {
    for (final a in project.articles) {
      _store(a.properties, PropertyScope.article, true);
    }
    for (final c in project.components) {
      _component(c, true);
    }
    for (final page in project.pages) {
      _page(page, true);
    }
    for (final scheme in project.propertyBook.schemes.values) {
      _scheme(scheme, true);
    }
  }

  final byKind = <CaptionKind, Set<Sheet>>{};
  final byField = <String, Set<Sheet>>{};
  final byArticle = <String, Set<Component>>{};
  final fieldKinds = <String, Set<CaptionKind>>{};
  final _stored = <String, Map<_Requirement, int>>{};

  // All supported quantity steps are powers of ten, up to 10^9 millionths.
  int _zeros(Object value) {
    if (value is! PropertyAmount) return -1;
    if (value.micro == BigInt.zero) return 9;
    final digits = value.micro.toString();
    var n = 0;
    while (n < 9 &&
        n < digits.length &&
        digits.codeUnitAt(digits.length - n - 1) == 48) {
      n++;
    }
    return n;
  }

  void _store(PropertyBag bag, PropertyScope scope, bool add) {
    for (final item in bag.values.entries) {
      final counts = _stored[item.key] ??= {};
      final key = (scope: scope, zeros: _zeros(item.value));
      final n = (counts[key] ?? 0) + (add ? 1 : -1);
      if (n == 0) {
        counts.remove(key);
        if (counts.isEmpty) _stored.remove(item.key);
      } else {
        counts[key] = n;
      }
    }
  }

  void validateChange(PropertySpec old, PropertySpec? next) {
    if (next == null && byField.containsKey(old.id)) throw usedProperty;
    final counts = _stored[old.id];
    if (counts == null) return;
    if (next == null || !old.compatible(next)) throw usedProperty;
    for (final key in counts.keys) {
      if (!next.allows(key.scope) ||
          key.zeros >= 0 &&
              !next.accepts(PropertyAmount(BigInt.from(10).pow(key.zeros))))
        throw usedProperty;
    }
  }

  void _scheme(CaptionScheme scheme, bool add) {
    for (final e in scheme.layout.entries) {
      if (e.visible) _track(fieldKinds, e.field, scheme.kind, add);
    }
  }

  void _component(Component c, bool add) {
    _store(c.properties, PropertyScope.component, add);
    if (c.valueArticleId case final id?) _track(byArticle, id, c, add);
  }

  void _page(Sheet page, bool add) {
    final uses = SheetUses(page);
    for (final d in uses.stored) {
      _store(d.properties, PropertyScope.occurrence, add);
    }
    for (final key in uses.byKind.keys) {
      _track(byKind, key, page, add);
    }
    for (final key in uses.byField.keys) {
      _track(byField, key, page, add);
    }
  }

  static void commit(EcadProject before, EcadProject after) {
    final index = _cache[before];
    if (index == null) return;
    // Trial edits share the source project. Move the index only after a real commit.
    _cache[before] = null;
    void update<T>(List<T> a, List<T> b, void Function(T, bool) track) {
      if (identical(a, b)) return;
      for (var i = 0; i < a.length; i++) {
        if (i >= b.length || !identical(a[i], b[i])) track(a[i], false);
      }
      for (var i = 0; i < b.length; i++) {
        if (i >= a.length || !identical(a[i], b[i])) track(b[i], true);
      }
    }

    update(before.pages, after.pages, index._page);
    update(before.components, after.components, index._component);
    update(
      before.articles,
      after.articles,
      (a, add) => index._store(a.properties, PropertyScope.article, add),
    );
    if (!identical(before.propertyBook, after.propertyBook)) {
      final previous = before.propertyBook.schemes,
          current = after.propertyBook.schemes;
      for (final key in {...previous.keys, ...current.keys}) {
        final a = previous[key], b = current[key];
        if (identical(a, b)) continue;
        if (a != null) index._scheme(a, false);
        if (b != null) index._scheme(b, true);
      }
    }
    _cache[after] = index;
  }
}

// SPDX-License-Identifier: GPL-3.0-or-later
part of 'model.dart';

int projectFileSizeBound(EcadProject project) {
  final estimate = _FileSize.estimate.project(project);
  return estimate <= ProjectLimits.maxFileBytes
      ? estimate
      : _FileSize.exact.project(project);
}

void requireProjectFileSize(EcadProject project) {
  if (projectFileSizeBound(project) > ProjectLimits.maxFileBytes) {
    throw const EcadException(
      Msg.outputExceedsThe128MibFileLimit,
      code: 'limit_exceeded',
    );
  }
}

Iterable<void> prepareProjectFileSize(EcadProject project) sync* {
  for (final measure in [_FileSize.estimate, _FileSize.exact]) {
    yield* measure._prepare(project);
    if (measure.project(project) <= ProjectLimits.maxFileBytes) return;
  }
  requireProjectFileSize(project);
}

class _FileSize {
  _FileSize(this._exact);
  static final estimate = _FileSize(false), exact = _FileSize(true);
  final bool _exact;
  final _encoder = JsonUtf8Encoder();

  // Drafts share immutable sheets and objects. Weak keys let discarded edits go.
  final _bytes = Expando<int>();

  int project(EcadProject project) =>
      _bytes[project] ??= _measure(project._json);

  int _records<T extends Object>(
    List<T> values,
    Map<String, Object?> Function(T) encode,
  ) {
    var total = values.length - 1;
    for (final item in values) {
      total +=
          _bytes[item] ??= switch (item) {
            Sheet page => _measure(
              (items) => page._json(items, expand: _exact),
            ),
            SheetTemplate template => project(template.content),
            Article article when article.attachments.files.isNotEmpty =>
              _measure((items) => article.toJson(records: items)),
            SheetDocument doc =>
              doc.encodedLength + _size(encode(item)..['data'] = ''),
            DrawingElement graphic when graphic.imageData.isNotEmpty =>
              graphic.imageData.length +
                  _size(encode(item)..['imageData'] = ''),
            _ => _size(encode(item)),
          };
      if (total > ProjectLimits.maxFileBytes) break;
    }
    return total;
  }

  Iterable<void> _prepare(EcadProject project) sync* {
    if (_bytes[project] != null) return;
    for (final block in project.blockDefinitions) {
      if (_bytes[block] != null) continue;
      final data = block.source.data;
      yield* _prepare(data);
      _bytes[block] ??=
          _size(block.toJson(includeContent: false)) -
          _size(null) +
          this.project(data);
      yield null;
    }
    // Renumbering can replace every component while keeping every sheet.
    for (final component in project.components) {
      _bytes[component] ??= _size(component.toJson());
      yield null;
    }
    for (final h in project.harnesses) {
      _bytes[h] ??= _size(h.toJson());
      yield null;
    }
    if (project.wireNumbers case final book?) {
      for (final b in book.bindings) {
        _bytes[b] ??= _size(b.toJson());
        yield null;
      }
    }
    for (final sheet in project.pages) {
      if (_bytes[sheet] != null) continue;
      yield* _prepareSheet(sheet);
      _bytes[sheet] ??= _measure((items) => sheet._json(items, expand: _exact));
      yield null;
    }
  }

  Iterable<void> _prepareSheet(Sheet sheet) sync* {
    final batches = <Iterable<void>>[];
    List<Object?> items<T extends Object>(
      List<T> values,
      Map<String, Object?> Function(T) encode,
    ) {
      if (values.length > 64 && _bytes[values] == null) {
        Iterable<void> measure() sync* {
          var total = 0;
          for (var start = 0; start < values.length; start += 64) {
            if (_bytes[values] != null) return;
            final end = math.min(start + 64, values.length);
            total += _records(values.sublist(start, end), encode) + 1;
            yield null;
          }
          _bytes[values] ??= total - 1;
        }

        batches.add(measure());
      }
      return const [];
    }

    sheet._json(items, expand: _exact);
    for (final batch in batches) {
      yield* batch;
    }
  }

  int _measure(Map<String, Object?> Function(JsonRecords) fields) {
    var total = 0;
    List<Object?> items<T extends Object>(
      List<T> values,
      Map<String, Object?> Function(T) encode,
    ) {
      if (values.isNotEmpty)
        total += _bytes[values] ??= _records(values, encode);
      // The envelope contributes the array brackets, the loop includes commas.
      return const [];
    }

    final json = fields(items);
    if (json['document'] case final Map<String, Object?> document) {
      // Canonical Base64 needs neither escaping nor a second copy.
      total += (document['data'] as String).length;
      document['data'] = '';
    }
    return total + _size(json);
  }

  int _size(Object? value) {
    if (_exact) return _encoder.convert(value).length;
    return switch (value) {
      // One UTF-16 code unit needs at most six bytes as a JSON escape.
      String text => 2 + 6 * text.length,
      // Reserve fixed keys and numeric fields without encoding sheet metadata.
      SizeMm _ => 96,
      StructureContext s => 64 + _size(s.paths),
      FrameChoice f =>
        256 +
            _size(f.templateId) +
            f.titles.byType.values.fold<int>(0, (n, id) => n + 32 + _size(id)),
      SheetDocument d => 32 + _size(d.name) + d.encodedLength,
      MountingView m => 512 + _size(m.layoutId),
      BomTableSpec r => _size(r.toJson()),
      Map<Object?, Object?> map => map.entries.fold<int>(
        2,
        (n, e) => n + _size(e.key) + 2 + _size(e.value),
      ),
      List<Object?> list => list.fold<int>(2, (n, e) => n + 1 + _size(e)),
      num _ => 32,
      null || bool _ => 5,
      _ => _encoder.convert(value).length,
    };
  }
}

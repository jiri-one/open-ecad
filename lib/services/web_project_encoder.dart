// SPDX-License-Identifier: GPL-3.0-or-later
part of 'project_persistence.dart';

class _RecordCache {
  _RecordCache(this.previous);
  final Expando<String> previous;
  final current = Expando<String>();

  Object defer<T extends Object>(
    List<T> items,
    Map<String, Object?> Function(T) encode,
  ) => _Records(items, encode, this);
}

class _Records<T extends Object> {
  const _Records(this.items, this.encode, this.cache);
  final List<T> items;
  final Map<String, Object?> Function(T) encode;
  final _RecordCache cache;

  Iterable<void> write(StringBuffer out) sync* {
    out.write('[');
    var first = true;
    for (final item in items) {
      if (!first) out.write(',');
      first = false;
      final cached = cache.previous[item];
      if (cached != null) {
        cache.current[item] = cached;
        out.write(cached);
      } else if (item is Sheet ||
          item is Article ||
          item is MountingLayout ||
          item is SheetTemplate) {
        final body = StringBuffer();
        yield* _writeFields(body, encode(item));
        final source = body.toString();
        cache.current[item] = source;
        out.write(source);
      } else if (item is DrawingElement || item is SheetDocument) {
        yield* _writeFields(out, encode(item));
      } else {
        final source = jsonEncode(canonicalJson(encode(item)));
        if (item is Component) {
          cache.current[item] = source;
        }
        out.write(source);
      }
      yield null;
    }
    out.write(']');
  }
}

Iterable<void> _writeFields(
  StringBuffer out,
  Map<String, Object?> fields,
) sync* {
  final keys = fields.keys.toList()..sort();
  out.write('{');
  for (final (i, key) in keys.indexed) {
    if (i > 0) out.write(',');
    out.write(jsonEncode(key));
    out.write(':');
    final value = fields[key];
    if (value is _Records) {
      yield* value.write(out);
    } else if (value is Map<String, Object?>) {
      yield* _writeFields(out, value);
    } else if (value is String && value.length > 32768) {
      out.write('"');
      for (final chunk in _chunks(value, 32768)) {
        final part = jsonEncode(chunk);
        out.write(part.substring(1, part.length - 1));
        yield null;
      }
      out.write('"');
    } else {
      out.write(jsonEncode(canonicalJson(value)));
    }
  }
  out.write('}');
}

Iterable<String> _chunks(String source, int length) sync* {
  var start = 0;
  while (start < source.length) {
    var end = (start + length).clamp(0, source.length);
    if (end < source.length &&
        (source.codeUnitAt(end - 1) & 0xfc00) == 0xd800) {
      end--;
    }
    yield source.substring(start, end);
    start = end;
  }
}

class _WebProjectEncoder {
  var _records = Expando<String>();

  void warm(EcadProject project, bool Function() current) {
    final cache = _RecordCache(_records);
    final out = StringBuffer();
    late final steps =
        _writeFields(out, project.toJson(records: cache.defer)).iterator;
    void slice() {
      if (!current() || !identical(cache.previous, _records)) return;
      final clock = Stopwatch()..start();
      try {
        while (steps.moveNext()) {
          if (out.length > ProjectPersistence.maxFileBytes) return;
          if (clock.elapsedMicroseconds < 2000) continue;
          SchedulerBinding.instance.scheduleTask(slice, Priority.idle);
          return;
        }
        _records = cache.current;
      } on Exception {
        // A failed warm-up must leave error reporting to the actual save.
        return;
      }
    }

    SchedulerBinding.instance.scheduleTask(slice, Priority.idle);
  }

  Future<EncodedProject> prepare(EcadProject project) async {
    await Future<void>.delayed(Duration.zero);
    final clock = Stopwatch()..start();
    final out = StringBuffer();
    final cache = _RecordCache(_records);
    for (final _ in _writeFields(out, project.toJson(records: cache.defer))) {
      if (out.length > ProjectPersistence.maxFileBytes) {
        throw _PayloadTooLarge();
      }
      if (clock.elapsedMicroseconds < 4000) continue;
      await Future<void>.delayed(Duration.zero);
      clock.reset();
    }
    // Undo history holds older sheets alive, even with weak cache keys.
    _records = cache.current;
    final source = out.toString();
    final parts = BytesBuilder(copy: false);
    for (final chunk in _chunks(source, 256 * 1024)) {
      if (clock.elapsedMicroseconds >= 4000) {
        await Future<void>.delayed(Duration.zero);
        clock.reset();
      }
      parts.add(platform.encodeUtf8(chunk));
      if (parts.length > ProjectPersistence.maxFileBytes) {
        throw _PayloadTooLarge();
      }
    }
    final bytes = parts.takeBytes();
    if (bytes.length > _backgroundThreshold) {
      await Future<void>.delayed(Duration.zero);
    }
    return EncodedProject(
      source: source,
      bytes: bytes,
      hash: await _webHash(bytes),
    );
  }
}

Future<String> _webHash(Uint8List bytes) async {
  if (await platform.sha256Bytes(bytes) case final digest?) {
    return Digest(digest).toString();
  }
  // Web Crypto is unavailable in insecure browser contexts.
  final result = _DigestSink();
  final hash = sha256.startChunkedConversion(result);
  final clock = Stopwatch()..start();
  for (var start = 0; start < bytes.length; start += 4096) {
    hash.add(
      Uint8List.sublistView(
        bytes,
        start,
        (start + 4096).clamp(0, bytes.length),
      ),
    );
    if (clock.elapsedMicroseconds >= 4000) {
      await Future<void>.delayed(Duration.zero);
      clock.reset();
    }
  }
  hash.close();
  return result.value.toString();
}

Future<_EncodedWorkingCopy> _prepareWebCopy(_WorkingCopyInput input) async {
  final (:metadata, :encoded) = input;
  final header = utf8.encode(jsonEncode(metadata));
  final bytes =
      Uint8List(header.length + encoded.bytes.length)
        ..setRange(0, header.length, header)
        ..setRange(
          header.length,
          header.length + encoded.bytes.length,
          encoded.bytes,
        );
  if (bytes.length > _backgroundThreshold) {
    await Future<void>.delayed(Duration.zero);
  }
  final token = await _webHash(bytes);
  return _assembleWorkingCopy(input, token);
}

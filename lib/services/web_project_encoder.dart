// SPDX-License-Identifier: GPL-3.0-or-later
part of 'project_persistence.dart';

const _chunkLength = 16 * 1024;

class _RecordCache {
  _RecordCache(this.previous);
  final Expando<List<String>> previous;
  final current = Expando<List<String>>();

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
    for (var i = 0; i < items.length; i++) {
      if (i > 0) out.write(',');
      final item = items[i];
      if (item is Vec2 && item.x.isFinite && item.y.isFinite) {
        // Avoid allocating a JSON map and encoder for every vertex.
        out.write('{"x":${item.x},"y":${item.y}}');
        if (i % 32 == 31) yield null;
        continue;
      }
      if (item is Sheet ||
          item is Component ||
          item is Article ||
          item is MountingLayout ||
          item is SheetTemplate) {
        yield* _writeRecord(out, item);
      } else {
        yield* _writeJson(out, encode(item));
      }
      yield null;
    }
    out.write(']');
  }

  Iterable<void> _writeRecord(StringBuffer out, T item) sync* {
    final cached = cache.previous[item];
    if (cached != null) {
      for (final part in cached) {
        out.write(part);
        yield null;
      }
      cache.current[item] = cached;
      return;
    }
    // Flattening a whole sheet into one string can itself block a frame.
    final parts = <String>[];
    final body = StringBuffer();
    void flush() {
      final part = body.toString();
      parts.add(part);
      out.write(part);
      body.clear();
    }

    for (final _ in _writeJson(body, encode(item))) {
      if (body.length >= _chunkLength) flush();
      yield null;
    }
    if (body.isNotEmpty) flush();
    cache.current[item] = parts;
  }
}

Iterable<void> _writeJson(StringBuffer out, Object? value) sync* {
  if (value is _Records) {
    yield null;
    yield* value.write(out);
  } else if (value is Map<String, Object?>) {
    final keys = value.keys.toList()..sort();
    out.write('{');
    for (final (i, key) in keys.indexed) {
      if (i > 0) out.write(',');
      out.write(jsonEncode(key));
      out.write(':');
      yield* _writeJson(out, value[key]);
      yield null;
    }
    out.write('}');
  } else if (value is List) {
    out.write('[');
    for (var i = 0; i < value.length; i++) {
      if (i > 0) out.write(',');
      yield* _writeJson(out, value[i]);
      yield null;
    }
    out.write(']');
  } else if (value is String && value.length > _chunkLength) {
    out.write('"');
    for (final chunk in _chunks(value, _chunkLength)) {
      final part = jsonEncode(chunk);
      out.write(part.substring(1, part.length - 1));
      yield null;
    }
    out.write('"');
  } else {
    out.write(jsonEncode(value));
  }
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
  var _records = Expando<List<String>>();

  void warm(EcadProject project, bool Function() current) {
    final cache = _RecordCache(_records);
    final out = StringBuffer();
    late final steps =
        _writeJson(out, project.toJson(records: cache.defer)).iterator;
    void slice() {
      if (!current() || !identical(cache.previous, _records)) return;
      final clock = Stopwatch()..start();
      try {
        while (steps.moveNext()) {
          if (out.length > ProjectPersistence.maxFileBytes) return;
          // Leave half the 2 ms budget for the final batch and scheduling.
          if (clock.elapsedMicroseconds < 1000) continue;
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
    for (final _ in _writeJson(out, project.toJson(records: cache.defer))) {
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

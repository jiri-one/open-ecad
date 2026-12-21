// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart' show ProjectLimits;
import 'package:web/web.dart' as web;

import '../l10n/language.dart';
import 'project_storage.dart';

ProjectStorage createProjectStorage() => BrowserProjectStorage();

class WorkingCopyGuard {
  WorkingCopyGuard() {
    web.window.addEventListener('beforeunload', _preventClose);
  }

  static String _prefix(String id) => 'open_ecad.pending.$id.';
  // The quota check in a different tab needs the same key length.
  late final _writer = base64Url.encode(
    (web.window.crypto.getRandomValues(Uint8List(24).toJS) as JSUint8Array)
        .toDart,
  );
  String? _key;
  late final _preventClose =
      ((web.BeforeUnloadEvent event) {
        if (_key == null) return;
        event.preventDefault();
        event.returnValue = 'true';
      }).toJS;

  void pending(String id, int revision) {
    final key = '${_prefix(id)}$_writer';
    if (_key != key) {
      clear();
      _key = key;
    }
    // A forced close can interrupt IndexedDB even after beforeunload.
    try {
      web.window.localStorage.setItem(key, '$revision');
    } catch (_) {
      // The close prompt still works when storage is disabled or full.
    }
  }

  void clear() {
    final key = _key;
    if (key == null) return;
    _key = null;
    try {
      web.window.localStorage.removeItem(key);
    } catch (_) {}
  }

  void dispose() {
    web.window.removeEventListener('beforeunload', _preventClose);
    clear();
  }

  bool mayBeOutdated(String id, int revision) {
    final prefix = _prefix(id);
    try {
      final storage = web.window.localStorage;
      for (var i = 0; i < storage.length; i++) {
        final key = storage.key(i);
        if (key == null || !key.startsWith(prefix)) continue;
        final pending = int.tryParse(storage.getItem(key) ?? '');
        if (pending != null && pending > revision) return true;
      }
      // Quota includes the key, and a later revision can have more digits.
      final probe = 'open_ecad.probe.$id.$_writer';
      final markerSize = '$prefix$_writer${ProjectLimits.maxRevision}'.length;
      storage.setItem(probe, '0' * (markerSize - probe.length));
      storage.removeItem(probe);
      return false;
    } catch (_) {
      return true;
    }
  }
}

class BrowserProjectStorage implements ProjectStorage {
  static const _database = 'open_ecad.recovery';
  static const _headers = 'headers', _projects = 'projects';
  static final _order = 'index'.toJS;

  Future<web.IDBDatabase> _open() {
    final ready = Completer<web.IDBDatabase>();
    final request = web.window.indexedDB.open(_database, 1);
    request.onupgradeneeded =
        ((web.Event _) {
          (request.result! as web.IDBDatabase)
            ..createObjectStore(_headers)
            ..createObjectStore(_projects);
        }).toJS;
    request.onsuccess =
        ((web.Event _) {
          ready.complete(request.result! as web.IDBDatabase);
        }).toJS;
    request.onerror =
        ((web.Event _) {
          ready.completeError(
            LocalizedStateError(() => l10n.browserStorageUnavailable),
          );
        }).toJS;
    return ready.future;
  }

  Future<void> _done(
    web.IDBTransaction transaction, {
    Object? Function()? failure,
  }) {
    final done = Completer<void>();
    transaction.oncomplete = ((web.Event _) => done.complete()).toJS;
    transaction.onabort =
        ((web.Event _) {
          done.completeError(
            failure?.call() ??
                LocalizedStateError(() => l10n.browserStorageUnavailable),
          );
        }).toJS;
    return done.future;
  }

  Future<String?> _read(String store, String id) async {
    validateProjectStorageId(id);
    final db = await _open();
    try {
      final tx = db.transaction(store.toJS);
      final read = tx.objectStore(store).get(id.toJS);
      await _done(tx);
      return (read.result as JSString?)?.toDart;
    } finally {
      db.close();
    }
  }

  @override
  Future<String?> read(String id) => _read(_projects, id);

  @override
  Future<String?> readHeader(String id) => _read(_headers, id);

  @override
  Future<List<String>> list() async {
    final db = await _open();
    try {
      final tx = db.transaction(_headers.toJS);
      final headers = tx.objectStore(_headers);
      final order = headers.get(_order);
      final keys = headers.getAllKeys();
      await _done(tx);
      final available =
          (keys.result.dartify()! as List).cast<String>().toSet()
            ..remove('index');
      return [..._ids(order).where(available.remove), ...available];
    } finally {
      db.close();
    }
  }

  List<String> _ids(web.IDBRequest order) =>
      (order.result.dartify() as List?)?.cast<String>() ?? const [];

  Future<void> _change(String id, String? source, String? token) async {
    validateProjectStorageId(id);
    final db = await _open();
    try {
      final tx = db.transaction(
        [_headers.toJS, _projects.toJS].toJS,
        'readwrite',
      );
      final headers = tx.objectStore(_headers);
      final projects = tx.objectStore(_projects);
      final order = headers.get(_order);
      final key = id.toJS;
      final current = headers.get(key);
      Object? failure;
      // The version check and both writes must share a transaction across tabs.
      current.onsuccess =
          ((web.Event _) {
            try {
              if (projectStorageToken((current.result as JSString?)?.toDart) !=
                  token) {
                throw ProjectStorageConflict(id);
              }
              if (source == null) {
                headers.delete(key);
                projects.delete(key);
              } else {
                headers.put(projectStorageHeader(source).toJS, key);
                projects.put(source.toJS, key);
              }
              final ids = [
                if (source != null) id,
                for (final other in _ids(order))
                  if (other != id) other,
              ];
              headers.put(ids.jsify(), _order);
            } catch (error) {
              failure = error;
              tx.abort();
            }
          }).toJS;
      await _done(tx, failure: () => failure);
    } finally {
      db.close();
    }
  }

  @override
  Future<void> write(
    String id,
    String source, {
    required String? expectedToken,
    Uint8List? bytes,
  }) => _change(id, source, expectedToken);

  @override
  Future<void> remove(String id, {required String? expectedToken}) =>
      _change(id, null, expectedToken);
}

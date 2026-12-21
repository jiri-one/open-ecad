// SPDX-License-Identifier: GPL-3.0-or-later
@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/project_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web/web.dart' as web;

bool _wouldPrompt() {
  final event = web.Event('beforeunload', web.EventInit(cancelable: true));
  web.window.dispatchEvent(event);
  return event.defaultPrevented;
}

class _DelayedPersistence extends ProjectPersistence {
  final writing = Completer<void>();
  final resume = Completer<void>();
  bool fail = false;

  @override
  Future<String> saveWorkingCopy(
    WorkingCopy copy, {
    EncodedProject? encoded,
  }) async {
    if (copy.project.revision == 1 && !writing.isCompleted) {
      writing.complete();
      await resume.future;
    }
    if (fail) throw StateError('Storage unavailable');
    return super.saveWorkingCopy(copy, encoded: encoded);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'closing during a save prompts and recovery warns until the latest commit',
    () async {
      final storage = _DelayedPersistence();
      final editor = EditorController(
        initialProject: DemoProject.create(),
        persistence: storage,
      );
      addTearDown(editor.dispose);
      final id = editor.documentSessionId;
      expect(await editor.flushWorkingCopy(), isTrue);
      expect(_wouldPrompt(), isFalse);
      var prevented = false;
      final observer =
          ((web.Event e) {
            prevented = e.defaultPrevented;
          }).toJS;
      web.window.addEventListener('beforeunload', observer);
      addTearDown(
        () => web.window.removeEventListener('beforeunload', observer),
      );
      expect(editor.execute([const RenameProject('First')], 'First'), isTrue);
      expect(_wouldPrompt(), isTrue);
      expect(prevented, isTrue);
      await storage.writing.future;
      editor.undo();
      expect(_wouldPrompt(), isTrue);
      final other = EditorController(startEmpty: true);
      addTearDown(other.dispose);
      await other.initialize();
      expect(await other.flushWorkingCopy(), isTrue);
      expect(other.documentSessionId, id);
      expect(other.project.revision, 0);
      expect(other.status, l10n.interruptedRecovery(0));
      expect(other.recoveryWarning, other.status);
      expect(_wouldPrompt(), isTrue);
      storage.resume.complete();
      expect(await editor.flushWorkingCopy(), isTrue);
      expect(_wouldPrompt(), isFalse);
      final guard = WorkingCopyGuard();
      addTearDown(guard.dispose);
      expect(guard.mayBeOutdated(id, 0), isFalse);
      expect(await other.restoreWorkingCopy(id), isTrue);
      expect(await other.flushWorkingCopy(), isTrue);
      expect(other.project.revision, 2);
      expect(other.recoveryWarning, isNull);
      final saved = await storage.loadAutosave(sessionId: id);
      await storage.storage.remove(id, expectedToken: saved!.storageToken);
    },
  );

  test(
    'a failed save still prompts and a successful retry disarms it',
    () async {
      final storage = _DelayedPersistence()..fail = true;
      final editor = EditorController(
        initialProject: DemoProject.create(),
        persistence: storage,
      );
      addTearDown(editor.dispose);
      storage.resume.complete();
      expect(editor.execute([const RenameProject('Retry')], 'Retry'), isTrue);
      expect(await editor.flushWorkingCopy(), isFalse);
      expect(_wouldPrompt(), isTrue);
      storage.fail = false;
      expect(await editor.retryAutosave(), isTrue);
      expect(_wouldPrompt(), isFalse);
      final id = editor.documentSessionId;
      final saved = await storage.loadAutosave(sessionId: id);
      await storage.storage.remove(id, expectedToken: saved!.storageToken);
    },
  );

  test('writers only release their own document guard', () {
    final first = WorkingCopyGuard(), second = WorkingCopyGuard();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final id = newId('session');
    first.pending(id, 4);
    second.pending(id, 3);
    second.clear();
    expect(_wouldPrompt(), isTrue);
    expect(second.mayBeOutdated(id, 3), isTrue);
    expect(second.mayBeOutdated(id, 4), isFalse);
    expect(second.mayBeOutdated('${id}_other', 3), isFalse);
    first.clear();
    expect(_wouldPrompt(), isFalse);
  });

  test('recovery warns if the pending revision barely exceeds the quota', () {
    final first = WorkingCopyGuard(), second = WorkingCopyGuard();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final storage = web.window.localStorage;
    final id = newId('session'), filler = newId('filler');
    addTearDown(() => storage.removeItem(filler));
    first.pending(id, 1);
    final marker = Iterable.generate(storage.length, (i) => storage.key(i))
        .whereType<String>()
        .singleWhere((key) => key.startsWith('open_ecad.pending.$id.'));
    var low = 0, high = 16 * 1024 * 1024;
    while (high - low > 1) {
      final mid = (low + high) ~/ 2;
      try {
        storage.setItem(filler, 'x' * mid);
        low = mid;
      } catch (error) {
        expect((error as web.DOMException).name, 'QuotaExceededError');
        high = mid;
      }
    }
    first.clear();
    for (final saved in [1, 9]) {
      // Both writes must exceed the quota by exactly one character.
      storage.setItem(filler, 'x' * (low + (saved == 1 ? 1 : 0)));
      first.pending(id, saved + 1);
      expect(storage.getItem(marker), isNull);
      expect(_wouldPrompt(), isTrue);
      expect(second.mayBeOutdated(id, saved), isTrue);
      first.clear();
    }
    storage.removeItem(filler);
    expect(second.mayBeOutdated(id, 9), isFalse);
  });
}

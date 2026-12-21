// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

Future<void> nextReportBatch() => BatchPause().wait();

class BatchPause {
  Timer? _timer;
  Completer<void>? _pending;

  Future<void> wait() {
    assert(_pending == null);
    final pending = _pending = Completer<void>();
    _timer = Timer(Duration.zero, _resume);
    return pending.future;
  }

  void _resume() {
    _timer = null;
    _pending?.complete();
    _pending = null;
  }

  void cancel() {
    _timer?.cancel();
    _resume();
  }
}

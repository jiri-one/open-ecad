// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'report_batch_native.dart' as timers;

@JS('window.scheduler')
external web.Scheduler? get _scheduler;

final _resume = (() {}).toJS;

Future<void> nextReportBatch() => BatchPause().wait();

class BatchPause extends timers.BatchPause {
  web.AbortController? _task;

  @override
  Future<void> wait() async {
    // Nested timers add a delay to every batch in browsers.
    final scheduler = _scheduler;
    if (scheduler == null) return super.wait();
    assert(_task == null);
    final task = _task = web.AbortController();
    try {
      await scheduler
          .postTask(_resume, web.SchedulerPostTaskOptions(signal: task.signal))
          .toDart;
    } catch (_) {
      if (!task.signal.aborted) rethrow;
    } finally {
      if (identical(_task, task)) _task = null;
    }
  }

  @override
  void cancel() {
    _task?.abort();
    _task = null;
    super.cancel();
  }
}

// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:js_interop';

import 'package:web/web.dart' as web;

@JS('window.scheduler')
external web.Scheduler? get _scheduler;

final _resume = (() {}).toJS;

Future<void> nextReportBatch() async {
  // Nested timers add a delay to every batch in browsers.
  final scheduler = _scheduler;
  if (scheduler == null) {
    await Future<void>.delayed(Duration.zero);
  } else {
    await scheduler.postTask(_resume).toDart;
  }
}

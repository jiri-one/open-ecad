// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:isolate';
import 'dart:math' show min;

import 'graphics.dart';
import 'model.dart';

Future<R> runActionWorker<A, R extends Object>(
  EcadProject project,
  A input,
  R Function(EcadProject, A) evaluate, {
  bool includeGraphics = true,
}) async {
  final ready = ReceivePort();
  final result = _start(ready.sendPort, Languages.current, input, evaluate);
  try {
    final worker = await Future.any<Object>([
      ready.cast<SendPort>().first,
      result,
    ]);
    if (worker is! SendPort) return await result;
    final clock = Stopwatch()..start();
    try {
      for (final chunk in _chunks(project, includeGraphics)) {
        worker.send(chunk);
        if (clock.elapsedMicroseconds >= 3000) {
          await Future<void>.delayed(Duration.zero);
          clock.reset();
        }
      }
    } finally {
      worker.send(null);
    }
    return await result;
  } finally {
    ready.close();
  }
}

// Sending the entire object graph copies it synchronously on the UI isolate.
Iterable<Object> _chunks(EcadProject project, bool includeGraphics) sync* {
  yield project.copyWith(
    pages: const [],
    components: const [],
    articles: const [],
    harnesses: const [],
  );
  Iterable<List<T>> split<T>(List<T> items) sync* {
    for (var i = 0; i < items.length; i += 128) {
      yield items.sublist(i, min(i + 128, items.length));
    }
  }

  yield* split(project.articles);
  yield* split(project.components);
  yield* split(project.harnesses);
  for (final page in project.pages) {
    yield* split(page.devices);
    yield* split(page.wires);
    // Block text and single-line connections participate in validation.
    if (includeGraphics ||
        page.blocks.isNotEmpty ||
        page.lineSourceId != null ||
        page.graphics.any((g) => g.cableId != null)) {
      yield* split(page.graphics);
    }
    yield page.copyWith(devices: const [], wires: const [], graphics: const []);
  }
}

// Keep the project and any editor callbacks out of the isolate closure.
Future<R> _start<A, R>(
  SendPort ready,
  String language,
  A input,
  R Function(EcadProject, A) evaluate,
) => Isolate.run(() async {
  Languages.current = language;
  final inbox = ReceivePort();
  ready.send(inbox.sendPort);
  late EcadProject header;
  final articles = <Article>[], components = <Component>[], pages = <Sheet>[];
  final harnesses = <WireHarness>[];
  final devices = <Device>[], wires = <Wire>[], graphics = <DrawingElement>[];
  try {
    await for (final chunk in inbox) {
      if (chunk == null) break;
      switch (chunk) {
        case final EcadProject project:
          header = project;
        case final List<Article> items:
          articles.addAll(items);
        case final List<Component> items:
          components.addAll(items);
        case final List<WireHarness> items:
          harnesses.addAll(items);
        case final List<Device> items:
          devices.addAll(items);
        case final List<Wire> items:
          wires.addAll(items);
        case final List<DrawingElement> items:
          graphics.addAll(items);
        case final Sheet page:
          pages.add(
            page.copyWith(devices: devices, wires: wires, graphics: graphics),
          );
          devices.clear();
          wires.clear();
          graphics.clear();
      }
    }
  } finally {
    inbox.close();
  }
  final project = header.copyWith(
    articles: articles,
    components: components,
    harnesses: harnesses,
    pages: pages,
  );
  return evaluate(project, input);
});

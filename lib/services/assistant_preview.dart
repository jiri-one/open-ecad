// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' show min;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb;

typedef _Input = ({EcadProject project, Object? args});
typedef _Result = Map<String, Object?>;

class AssistantPreview {
  AssistantPreview(this.prompt, this._start, {required this.useSelection});

  final String prompt;
  final int _start;
  final bool useSelection;
  static const _tool = 'preview_actions';
  static const maxBytes = 16 * 1024;

  _Input _input(EcadProject project, String sheetId, Set<String> selected) {
    if (prompt.length > ProjectReadTools.maxRequestBytes ||
        utf8.encode(prompt).length > ProjectReadTools.maxRequestBytes) {
      throw const EcadException(Msg.requestSizeLimit, code: 'limit_exceeded');
    }
    final Object? raw;
    try {
      raw = jsonDecode(prompt.substring(_start));
    } on FormatException {
      throw const EcadException(Msg.invalidJson, code: 'invalid_json');
    }
    if (!useSelection) return (project: project, args: raw);
    final args = jsonObject(raw, Msg.schemaArguments);
    return (
      project: project,
      args: {
        'sheetId': sheetId,
        if ((args['sheetId'] ?? sheetId) == sheetId)
          'selectedDeviceIds': selected.toList(),
        ...args,
      },
    );
  }

  static Map<String, Object?> failure(
    EcadProject project,
    EcadException error,
  ) => ProjectReadTools(project, maxPageBytes: maxBytes).failure(_tool, error);

  static Iterable<_Result?> _steps(_Input input) sync* {
    final tools = ProjectReadTools(input.project, maxPageBytes: maxBytes);
    try {
      yield* tools.previewSteps(input.args);
    } on EcadException catch (error) {
      yield tools.failure(_tool, error);
    }
  }

  static _Result _run(_Input input) => _steps(input).last!;

  Map<String, Object?> run(
    EcadProject project,
    String sheetId,
    Set<String> selected,
  ) {
    try {
      return _run(_input(project, sheetId, selected));
    } on EcadException catch (error) {
      return failure(project, error);
    }
  }

  Future<Map<String, Object?>> runInEditor(
    EcadProject project,
    String sheetId,
    Set<String> selected,
  ) async {
    await Future<void>.delayed(Duration.zero);
    try {
      final input = _input(project, sheetId, selected);
      if (!kIsWeb) return await _runNative(input);
      late _Result result;
      for (final step in _steps(input)) {
        if (step != null) {
          result = step;
        } else {
          await Future<void>.delayed(Duration.zero);
        }
      }
      return result;
    } on EcadException catch (error) {
      return failure(project, error);
    }
  }

  static Future<_Result> _runNative(_Input input) async {
    final ready = ReceivePort();
    final result = compute(_receive, (ready.sendPort, Languages.current));
    try {
      final worker = await Future.any<Object>([
        ready.cast<SendPort>().first,
        result,
      ]);
      if (worker is! SendPort) return await result;
      final clock = Stopwatch()..start();
      try {
        for (final chunk in _chunks(input)) {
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
  static Iterable<Object> _chunks(_Input input) sync* {
    final project = input.project;
    yield (
      project: project.copyWith(
        pages: const [],
        components: const [],
        articles: const [],
      ),
      args: input.args,
    );
    Iterable<List<T>> split<T>(List<T> items) sync* {
      for (var i = 0; i < items.length; i += 128) {
        yield items.sublist(i, min(i + 128, items.length));
      }
    }

    yield* split(project.articles);
    yield* split(project.components);
    for (final page in project.pages) {
      yield* split(page.devices);
      yield* split(page.wires);
      // Saving a linked block compares the text of its drawing members too.
      if (page.blocks.isNotEmpty) yield* split(page.graphics);
      yield page.copyWith(
        devices: const [],
        wires: const [],
        graphics: const [],
      );
    }
  }

  static Future<_Result> _receive((SendPort, String) start) async {
    Languages.current = start.$2;
    final inbox = ReceivePort();
    start.$1.send(inbox.sendPort);
    late _Input input;
    final articles = <Article>[], components = <Component>[], pages = <Sheet>[];
    final devices = <Device>[], wires = <Wire>[], graphics = <DrawingElement>[];
    try {
      await for (final chunk in inbox) {
        if (chunk == null) break;
        switch (chunk) {
          case _Input header:
            input = header;
          case List<Article> items:
            articles.addAll(items);
          case List<Component> items:
            components.addAll(items);
          case List<Device> items:
            devices.addAll(items);
          case List<Wire> items:
            wires.addAll(items);
          case List<DrawingElement> items:
            graphics.addAll(items);
          case Sheet page:
            pages.add(
              page.copyWith(devices: devices, wires: wires, graphics: graphics),
            );
            graphics.clear();
            devices.clear();
            wires.clear();
        }
      }
    } finally {
      inbox.close();
    }
    return _run((
      project: input.project.copyWith(
        articles: articles,
        components: components,
        pages: pages,
      ),
      args: input.args,
    ));
  }
}

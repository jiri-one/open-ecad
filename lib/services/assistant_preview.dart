// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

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
      raw = decodeEcadJson(prompt.substring(_start));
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
      if (!kIsWeb) {
        return await ProjectReadTools(
          project,
          maxPageBytes: maxBytes,
        ).previewInWorker(
          input.args,
          includeGraphics: switch (input.args) {
            {'actions': [{'op': 'mark_cable'}]} => true,
            _ => false,
          },
        );
      }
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
}

// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:xml/xml.dart';

typedef _Field =
    (String sheet, String instance, String owner, String kind, String? pin);

Map<_Field, String> _paper(EcadProject project) {
  final fields = <_Field, String>{};
  final export = ProjectExportService();
  for (final page in project.pages) {
    if (page.blocks.isEmpty) continue;
    final owners = {
      for (final b in page.blocks)
        for (final id in b.ids.values) id: b.id,
    };
    final svg = XmlDocument.parse(export.svg(project, sheetId: page.id));
    String? device;
    void add(String? owner, String kind, String text, [String? pin]) {
      final instance = owners[owner];
      if (instance == null) return;
      final key = (page.id, instance, owner!, kind, pin);
      fields[key] = [if (fields[key] case final line?) line, text].join(' ');
    }

    for (final node in svg.descendants.whereType<XmlElement>()) {
      if (node.getAttribute('data-device') case final id?) device = id;
      if (node.getAttribute('data-graphic') case final id?) {
        add(
          id,
          'graphic',
          node.findAllElements('text').map((e) => e.innerText).join('\n'),
        );
      }
      if (node.getAttribute('data-pin') case final port?) {
        add(
          device,
          'pin',
          node.findAllElements('text').map((e) => e.innerText).join(' '),
          port,
        );
      }
      if (node.getAttribute('data-field') case final kind?) {
        add(device, kind, node.innerText, node.getAttribute('data-caption'));
      }
    }
  }
  return fields;
}

List<BlockTextEffect> checkPrintedFields(
  ProjectEngine engine,
  void Function(BlockTextConfirmation?) action,
) {
  final project = engine.project;
  final undo = engine.undoHistory.length, redo = engine.redoHistory.length;
  final before = _paper(project);
  final effects = <BlockTextEffect>[];
  try {
    action(null);
  } on EcadException catch (error) {
    expect(engine.project, same(project));
    expect(engine.undoHistory, hasLength(undo));
    expect(engine.redoHistory, hasLength(redo));
    if (error.code != 'block_editor_required') rethrow;
    action((effect) {
      expect(effect.project, same(project));
      effects.add(effect);
      return effect.confirm();
    });
    expect(effects, isNotEmpty);
  }
  final after = _paper(engine.project);
  for (final key in {...before.keys, ...after.keys}) {
    if (before[key] == after[key]) continue;
    expect(
      effects.any((e) {
        final id = e.printedField;
        return (
                  e.sheetId,
                  e.instanceId,
                  id?.deviceId ?? e.memberId,
                  id?.kind.name,
                  id?.portId ?? id?.captionNumber?.toString(),
                ) ==
                key &&
            e.previousRendered == before[key] &&
            e.rendered == after[key];
      }),
      isTrue,
      reason: '$key  ${before[key]} → ${after[key]}',
    );
  }
  return effects;
}

List<BlockTextEffect> applyWithSvgCheck(
  ProjectEngine e,
  List<EcadCommand> commands,
) {
  final revision = e.project.revision;
  return checkPrintedFields(
    e,
    (confirm) => e.execute(
      commands,
      expectedRevision: revision,
      confirmBlockText: confirm,
    ),
  );
}

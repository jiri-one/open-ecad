// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../action_placement.dart';
import '../action_plan.dart';
import '../action_preview.dart';
import '../action_worker.dart';
import '../commands.dart';
import '../engine.dart';
import '../model.dart';
import '../read_tools.dart';
import '../schematic_preview.dart' show PlacementCheck;
import 'schemas.dart';

final class McpProposal {
  McpProposal._(
    this.requestId,
    this.before,
    this.after,
    this.plan,
    this.preview,
  );

  final String requestId;
  final EcadProject before;
  final EcadProject after;
  final ActionPlan plan;
  final ActionPreview preview;
  late final List<AffectedObject> affected = List.unmodifiable(
    preview.affected,
  );
}

typedef _Trial =
    ({EcadProject before, EcadProject after, ActionPreview preview});

_Trial _evaluate(
  EcadProject project,
  ({String sheetId, List<EcadCommand> commands}) edit,
) {
  final engine = ProjectEngine(project)
    ..execute(edit.commands, expectedRevision: project.revision);
  final preview =
      ActionPreview.compare(project, engine.project, edit.sheetId).last!;
  return (
    before: project,
    after: engine.project,
    preview: preview.materialized(),
  );
}

enum _Outcome {
  pending,
  failed,
  applied,
  expired,
  rejected,
  stale;

  String get code => this == stale ? 'stale_revision' : name;
}

final class _Receipt {
  _Receipt(this.digest, this.baseRevision);
  final int baseRevision;
  final Digest digest;
  _Outcome status = _Outcome.pending;
  int? appliedRevision;
}

Object? _ordered(Object? value) => switch (value) {
  Json() => SplayTreeMap<String, Object?>.from(
    value.map((key, item) => MapEntry(key, _ordered(item))),
  ),
  List() => value.map(_ordered).toList(),
  _ => value,
};

final class McpSession {
  McpSession({
    required this.current,
    required this.busy,
    required this.changed,
    this.placement = const ActionPlacement(),
    this.checkPlacement,
    this.clock = DateTime.now,
  }) : _documentId = current().id;

  final EcadProject Function() current;
  final bool Function() busy;
  final void Function() changed;
  final ActionPlacement placement;
  final PlacementCheck? checkPlacement;
  final DateTime Function() clock;
  final String _documentId;
  final String _sessionId = newId('session');
  final _requests = Queue<int>();
  final _receipts = <String, _Receipt>{};
  ProjectReadTools? _queries;
  McpProposal? _pending;
  McpProposal? get pending => _pending;
  int _expires = 0;
  Timer? _timer;
  bool _closed = false;
  bool _computing = false;
  int get _now => clock().millisecondsSinceEpoch;

  Future<Json> call(String name, Json arguments) async {
    final project = current();
    if (_closed || project.id != _documentId) {
      return {'code': 'disconnected', 'message': Msg.mcpUnavailable.render()};
    }
    if (!identical(project, _queries?.project)) {
      _queries = ProjectReadTools(project, sessionId: _sessionId);
    }
    final queries = _queries!;
    try {
      final now = _now;
      while (_requests.isNotEmpty && _requests.first <= now - 60000) {
        _requests.removeFirst();
      }
      if (_requests.length >= 120) {
        throw const EcadException(Msg.mcpLimit, code: 'rate_limited');
      }
      _requests.addLast(now);
      if (utf8.encode(jsonEncode(arguments)).length >
          ProjectReadTools.maxRequestBytes) {
        throw const EcadException(Msg.requestSizeLimit, code: 'limit_exceeded');
      }
      final tool = liveTools[name];
      if (tool == null) {
        if (name == 'preview_actions') {
          final result = await queries.previewInWorker(arguments);
          _requireCurrent(project);
          return result;
        }
        final slice = Stopwatch()..start();
        for (final page in queries.callSteps(name, arguments)) {
          if (page != null) return page;
          if (slice.elapsedMilliseconds >= 8) {
            await Future<void>.delayed(Duration.zero);
            if (_closed) {
              throw const EcadException(
                Msg.mcpUnavailable,
                code: 'disconnected',
              );
            }
            slice.reset();
          }
        }
        throw const EcadException(Msg.requestFailed, code: 'internal_error');
      }
      final args = tool.input.decode(arguments, Msg.schemaArguments);
      if (name == 'editor_status') {
        return {...queries.identity, 'status': 'connected', 'now': now};
      }
      if (args['documentId'] != _documentId ||
          args['sessionId'] != _sessionId) {
        throw const EcadException(Msg.mcpWrongSession, code: 'wrong_session');
      }
      invalidate();
      final id = args['requestId'] as String;
      final digest =
          name == 'propose_actions'
              ? sha256.convert(utf8.encode(jsonEncode(_ordered(arguments))))
              : null;
      final receipt = _receipts[id];
      if (receipt == null) {
        if (digest == null) {
          throw const EcadException(Msg.mcpMissing, code: 'unknown_request');
        }
        if (_computing) {
          throw const EcadException(Msg.mcpBusy, code: 'editor_busy');
        }
        _computing = true;
        try {
          await _propose(id, digest, project, args);
        } finally {
          _computing = false;
        }
        _requireCurrent(project);
      } else if (digest != null && digest != receipt.digest) {
        throw const EcadException(Msg.mcpDuplicate, code: 'duplicate_request');
      }
      final result = _receipts[id]!;
      return {
        ...queries.identity,
        'requestId': id,
        'status': result.status.code,
        if (result.appliedRevision != null)
          'appliedRevision': result.appliedRevision,
        if (result.status == _Outcome.stale ||
            result.status == _Outcome.expired)
          'code': result.status.code,
        if (result.status == _Outcome.stale)
          'message':
              Msg.revisionMismatch(
                result.baseRevision,
                project.revision,
              ).render(),
        if (result.status == _Outcome.expired)
          'message': Msg.mcpExpired.render(),
      };
    } on EcadException catch (error) {
      return queries.failure(name, error);
    } on Object {
      return queries.failure(
        name,
        const EcadException(Msg.requestFailed, code: 'request_failed'),
      );
    }
  }

  void _requireCurrent(EcadProject project, {bool editing = false}) {
    final live = current();
    if (_closed || live.id != _documentId) {
      throw const EcadException(Msg.mcpUnavailable, code: 'disconnected');
    }
    if (!identical(live, project)) {
      throw EcadException(
        Msg.revisionMismatch(project.revision, live.revision),
        code: 'stale_revision',
      );
    }
    if (editing && busy()) {
      throw const EcadException(Msg.mcpBusy, code: 'editor_busy');
    }
  }

  Future<void> _propose(
    String id,
    Digest digest,
    EcadProject project,
    Map<String, Object> args,
  ) async {
    final revision = args['baseRevision'] as int;
    requireRevision(project, revision);
    final issued = args['issuedAt'] as int;
    final expires = issued + 120000;
    if (_now >= expires || issued > _now + 5000) {
      throw const EcadException(Msg.mcpExpired, code: 'expired');
    }
    if (_pending != null || busy()) {
      throw const EcadException(Msg.mcpBusy, code: 'editor_busy');
    }
    // Never evict a receipt while its ID can be replayed.
    if (_receipts.length >= 256) {
      throw const EcadException(Msg.mcpLimit, code: 'session_limit');
    }
    final selected = args['selectedDeviceIds'] as Set<String>;
    final sheet = ActionPreview.requireSelection(
      project,
      args['sheetId'] as String,
      selected,
    );
    final slice = Stopwatch()..start();
    late final ActionPlan plan;
    for (final step in ActionPlan.steps(
      args['actions'] as List<Map<String, Object>>,
      project: project,
      sheetId: sheet.id,
      selectedDeviceIds: selected,
      placement: placement,
    )) {
      if (step != null) {
        plan = step;
      } else if (slice.elapsedMilliseconds >= 3) {
        await Future<void>.delayed(Duration.zero);
        _requireCurrent(project, editing: true);
        slice.reset();
      }
    }
    if (plan.standalone != null || plan.commands.isEmpty) {
      throw const EcadException(Msg.mcpEditOnly, code: 'invalid_schema');
    }
    final trial = await runActionWorker(project, (
      sheetId: sheet.id,
      commands: plan.commands,
    ), _evaluate);
    _requireCurrent(project, editing: true);
    // Both snapshots must share unchanged sheets for the editor's layout check.
    checkPlacement?.call(trial.before, trial.after, plan.commands);
    final remaining = expires - _now;
    if (remaining <= 0) {
      throw const EcadException(Msg.mcpExpired, code: 'expired');
    }
    _pending = McpProposal._(id, project, trial.after, plan, trial.preview);
    _receipts[id] = _Receipt(digest, revision);
    _expires = expires;
    _timer = Timer(
      Duration(milliseconds: remaining),
      () => _finish(_Outcome.expired),
    );
    changed();
  }

  void invalidate() {
    final proposal = _pending;
    if (proposal == null) return;
    if (!identical(proposal.before, current())) {
      _finish(_Outcome.stale);
    } else if (_now >= _expires) {
      _finish(_Outcome.expired);
    }
  }

  bool approve(McpProposal proposal, bool Function() apply) {
    invalidate();
    if (_closed || !identical(proposal, _pending) || busy()) return false;
    // A normal edit notifies listeners synchronously, including invalidate().
    final receipt = _receipts[proposal.requestId]!;
    _pending = null;
    _timer?.cancel();
    receipt.status = _Outcome.failed;
    try {
      if (!apply()) return false;
      receipt.status = _Outcome.applied;
      receipt.appliedRevision = current().revision;
      return true;
    } finally {
      changed();
    }
  }

  void reject(McpProposal proposal) {
    invalidate();
    if (identical(proposal, _pending)) _finish(_Outcome.rejected);
  }

  void _finish(_Outcome status) {
    final proposal = _pending;
    if (proposal == null) return;
    _timer?.cancel();
    _receipts[proposal.requestId]!.status = status;
    _pending = null;
    changed();
  }

  void close() {
    _closed = true;
    _pending = null;
    _timer?.cancel();
    _queries = null;
    _receipts.clear();
  }
}

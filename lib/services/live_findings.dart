// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart';

import '../l10n/language.dart';

class FindingsResult {
  FindingsResult._(this.findings, ProjectFindings? previous) {
    try {
      for (final item in findings.items) {
        switch (item.severity) {
          case DiagnosticSeverity.error:
            errors++;
          case DiagnosticSeverity.warning:
            warnings++;
          case DiagnosticSeverity.info:
            info++;
        }
      }
    } on OverlapLimitExceeded catch (error) {
      failure = Msg.tooManyOverlaps(error.layoutId);
      return;
    }
    if (previous == null) return;
    try {
      final delta = findings.changesSince(previous);
      resolved = delta.resolved.length;
      // Matching consumes earlier occurrences of the same key first.
      var remaining = delta.introduced.length;
      for (var i = findings.items.length - 1; remaining > 0; i--) {
        if (findings.items[i].key == delta.introduced[remaining - 1].key) {
          introduced.add(i);
          remaining--;
        }
      }
    } on OverlapLimitExceeded {
      // The current list still fits even if the previous one did not.
      resolved = null;
    }
  }

  final ProjectFindings findings;
  List<ProjectFinding> get items => failure == null ? findings.items : const [];
  final introduced = <int>{};
  int errors = 0, warnings = 0, info = 0;
  int? resolved = 0;
  CoreText? failure;
}

typedef _Request =
    ({EcadProject project, EcadProject? previous, ProjectFindings? cached});

FindingsResult _evaluate(_Request request) => FindingsResult._(
  ProjectFindings(request.project),
  request.cached ??
      (request.previous == null ? null : ProjectFindings(request.previous!)),
);

const _inlineLimit = 100;

bool _large(EcadProject project) {
  var size =
      project.pages.length +
      project.components.length +
      project.articles.length +
      project.continuationLinks.length +
      project.terminalStrips.length;
  if (size > _inlineLimit) return true;
  for (final component in project.components) {
    size += component.electrical?.terminals.length ?? 0;
  }
  for (final layout in project.mountingLayouts) {
    size += layout.placements.length;
    if (size > _inlineLimit) return true;
  }
  for (final sheet in project.pages) {
    size +=
        sheet.devices.length +
        sheet.graphics.length +
        sheet.wires.length +
        sheet.continuations.length +
        sheet.corners.length;
    if (size > _inlineLimit) return true;
    for (final wire in sheet.wires) {
      size += wire.waypoints.length;
    }
  }
  return size > _inlineLimit;
}

class LiveFindings extends ChangeNotifier {
  LiveFindings(this._project);

  EcadProject _project;
  EcadProject? _previous;
  FindingsResult? _cached;
  Timer? _timer;
  int _generation = 0;
  int? _running;
  Future<void>? _pending;
  FindingsResult? _last;
  FindingsResult? get last => _last;
  FindingsResult? get current =>
      _last?.findings.revision == _project.revision ? _last : null;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (current == null && _timer == null && _running != _generation) {
      _schedule();
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      _timer?.cancel();
      _timer = null;
    }
  }

  void update(EcadProject next, {bool reset = false}) {
    if (!reset && identical(next, _project)) return;
    _generation++;
    // Two edits within one debounce interval still have distinct baselines.
    _cached = reset ? null : current;
    _previous = reset || _cached != null ? null : _project;
    if (reset) _last = null;
    _project = next;
    if (hasListeners) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 120), refresh);
  }

  Future<void> refresh() {
    _timer?.cancel();
    _timer = null;
    if (_running == _generation) return _pending!;
    final generation = _generation;
    _running = generation;
    return _pending = _refresh(generation, _pending).whenComplete(() {
      if (_running == generation) {
        _pending = null;
        _running = null;
      }
    });
  }

  Future<void> _refresh(int generation, Future<void>? pending) async {
    // Limit each document to one worker even when validation is slower than edits.
    if (pending != null) await pending;
    if (_generation != generation) return;
    final request = (
      project: _project,
      previous: _previous,
      cached: _cached?.findings,
    );
    final background =
        _large(_project) ||
        (_cached?.items.length ?? 0) > _inlineLimit ||
        _cached?.failure != null ||
        (_previous != null && _large(_previous!));
    final result =
        background
            ? await computeLocalized(_evaluate, request)
            : _evaluate(request);
    if (generation != _generation) return;
    _last = result;
    notifyListeners();
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    super.dispose();
  }
}

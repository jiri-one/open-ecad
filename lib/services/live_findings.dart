// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart';

import 'cabinet_guides.dart';
import 'schematic_annotations.dart';

class FindingsResult {
  FindingsResult._(this.findings);

  Iterable<void> _evaluate(ProjectFindings? previous) sync* {
    try {
      yield* findings.prepareItems();
      for (final (i, item) in findings.items.indexed) {
        if (i % 256 == 255) yield null;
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
      yield* previous.prepareItems();
      late FindingDelta delta;
      for (final step in findings.comparisonSteps(previous)) {
        if (step == null) {
          yield null;
        } else {
          delta = step;
        }
      }
      resolved = delta.resolved.length;
      // Matching consumes earlier occurrences of the same key first.
      var remaining = delta.introduced.length;
      for (var i = findings.items.length - 1; remaining > 0; i--) {
        if (i % 256 == 255) yield null;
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
  bool _hasLayoutWarnings = false;
  List<ProjectFinding> get items => failure == null ? findings.items : const [];
  final introduced = <int>{};
  int errors = 0, warnings = 0, info = 0;
  int? resolved = 0;
  CoreText? failure;
}

class LiveFindings extends ChangeNotifier {
  LiveFindings(this._project, {this.hasActiveGesture});

  final bool Function()? hasActiveGesture;

  EcadProject _project;
  EcadProject? _previous;
  FindingsResult? _cached;
  Timer? _timer;
  int _generation = 0;
  int? _running;
  bool _manual = false;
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
    _timer = Timer(
      const Duration(milliseconds: 120),
      () => _start(manual: false),
    );
  }

  Future<void> refresh() => _start(manual: true);

  Future<void> _start({required bool manual}) {
    _timer?.cancel();
    _timer = null;
    if (_running == _generation) {
      _manual |= manual;
      return _pending!;
    }
    _manual = manual;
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
    await pending;
    bool interrupted() {
      if (_generation != generation) return true;
      if (_manual || hasActiveGesture?.call() != true) return false;
      if (hasListeners) _schedule();
      return true;
    }

    if (interrupted()) return;
    final project = _project;
    final previous = _previous;
    final cached = _cached?.findings;
    late FindingsResult result;
    Iterable<void> evaluate() sync* {
      var baseline = cached;
      for (final snapshot in [project, if (previous != null) previous]) {
        yield* prepareProjectValidation(snapshot);
        final diagnostics = <Diagnostic>[];
        final base = ProjectFindings(snapshot);
        final core = base.diagnostics;
        if (!core.any((d) => d.severity == DiagnosticSeverity.error)) {
          final resolver = ProjectResolver(snapshot);
          for (final sheet in snapshot.pages) {
            if (sheet.mountingView != null) {
              for (final guides in CabinetGuides.prepare(resolver, sheet)) {
                if (guides != null) diagnostics.addAll(guides.warnings);
                yield null;
              }
            } else if (sheet.devices.isNotEmpty ||
                sheet.continuations.isNotEmpty) {
              for (final layout in SchematicLayout.prepare(resolver, sheet)) {
                if (layout != null) diagnostics.addAll(layout.warnings);
                yield null;
              }
            } else {
              continue;
            }
            yield null;
          }
        }
        final findings =
            diagnostics.isEmpty
                ? base
                : ProjectFindings(
                  snapshot,
                  diagnostics: [...core, ...diagnostics],
                );
        if (identical(snapshot, project)) {
          result = FindingsResult._(findings)
            .._hasLayoutWarnings = diagnostics.isNotEmpty;
          final ready = _cached;
          if (ready != null &&
              !ready._hasLayoutWarnings &&
              diagnostics.isEmpty &&
              ready.failure == null &&
              identical(
                ready.findings.diagnostics,
                result.findings.diagnostics,
              )) {
            yield* result.findings.prepareItems();
            result
              ..errors = ready.errors
              ..warnings = ready.warnings
              ..info = ready.info;
            return;
          }
        } else {
          baseline = findings;
        }
      }
      yield* result._evaluate(baseline);
    }

    // Web compute blocks input, and native isolates copy the entire drawing.
    final clock = Stopwatch()..start();
    var steps = 0;
    for (final _ in evaluate()) {
      if (++steps < 1024 && clock.elapsedMicroseconds < 3000) continue;
      await Future<void>.delayed(Duration.zero);
      if (interrupted()) return;
      steps = 0;
      clock.reset();
    }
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

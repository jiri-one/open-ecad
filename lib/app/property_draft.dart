// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/widgets.dart';

import '../l10n/language.dart';
import 'controller.dart';

abstract class PropertyDraft {
  PropertyDraft(this.app, this.sheetId, this.objectId)
    : generation = app.documentGeneration;

  final EditorController app;
  final String sheetId, objectId;
  final int generation;
  LocalizedText? error;
  int _views = 0;
  bool get changed;
  bool get current;
  bool commit();
  void resetFields();
  void dispose();

  static T attach<T extends PropertyDraft>(
    EditorController app,
    String sheetId,
    String objectId,
    T Function() create,
  ) {
    final existing =
        app.propertyDrafts
            .whereType<T>()
            .where(
              (d) =>
                  d.sheetId == sheetId && d.objectId == objectId && d.current,
            )
            .firstOrNull;
    final draft = existing ?? create();
    draft._views++;
    app.propertyDrafts.add(draft);
    return draft;
  }

  void detach() {
    _views--;
    if (_views == 0 && (!app.propertyDrafts.contains(this) || !changed)) {
      discard();
    }
  }

  void discard() {
    app.propertyDrafts.remove(this);
    if (_views == 0) dispose();
  }

  bool apply() {
    if (!app.isDocumentCurrent(generation) || !current) {
      error = () => l10n.staleProperties;
      return false;
    }
    try {
      final before = app.project;
      if (!commit()) {
        error = app.statusText;
        return false;
      }
      error = null;
      // An unchanged model keeps the same form mounted for the next edit.
      if (_views == 0 || !identical(app.project, before)) {
        discard();
      } else if (changed) {
        resetFields();
      }
      return true;
    } catch (e) {
      error = () => errorText(e);
      return false;
    }
  }
}

abstract class PositionDraft extends PropertyDraft {
  PositionDraft(super.app, super.sheetId, super.objectId);
  final _saved = <TextEditingController, double?>{};
  String _language = Languages.current;

  TextEditingController coordinate(double? value) {
    final field = TextEditingController(
      text: localDecimal(value?.toString() ?? ''),
    );
    _saved[field] = value;
    return field;
  }

  bool coordinateUnchanged(TextEditingController field) {
    final value = _saved[field];
    if (value == null) return field.text.isEmpty;
    final number = field.text.replaceAll(',', '.');
    // A trailing decimal separator can still be waiting for digits.
    return !number.endsWith('.') && double.tryParse(number) == value;
  }

  @override
  void resetFields() {
    for (final MapEntry(key: field, :value) in _saved.entries) {
      field.text = localDecimal(value?.toString() ?? '', _language);
    }
  }

  void setLanguage(String language) {
    if (_language == language) return;
    for (final MapEntry(key: field, :value) in _saved.entries) {
      if (field.text == localDecimal(value?.toString() ?? '', _language)) {
        field.text = localDecimal(value?.toString() ?? '', language);
      }
    }
    _language = language;
  }

  @override
  void dispose() {
    for (final field in _saved.keys) {
      field.dispose();
    }
  }
}

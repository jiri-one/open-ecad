// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io' show FileSystemException;
import 'dart:ui';
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:ecad_core/ecad_core.dart';
import 'generated/app_localizations.dart';

typedef LocalizedText = String Function();

final _translations = {
  for (final locale in AppLocalizations.supportedLocales)
    locale.languageCode: lookupAppLocalizations(locale),
};

AppLocalizations translations(String language) => _translations[language]!;
AppLocalizations get l10n => translations(Languages.current);
Locale get appLocale => Locale(Languages.current);
String localDecimal(String value, [String? language]) =>
    Languages.decimal(value, language ?? Languages.current);

String frameTemplateName(FrameTemplate template, {String? language}) =>
    template.id == FrameTemplates.builtinId &&
            template.name == FrameTemplates.builtin.name
        ? translations(language ?? Languages.current).basicFrame
        : template.name;

FrameTemplate copyFrameDefinition(FrameTemplate template, String language) =>
    template.copyWith(
      id: newId('frame'),
      name: frameTemplateName(template, language: language),
    );

String junctionLabel(ConnectionCorner? node) => switch (node?.kind) {
  JunctionKind.tee => l10n.teeJunction,
  JunctionKind.cross => l10n.conductingCross,
  _ => l10n.connectionCorner(node?.glyph ?? ''),
};

double parseDecimal(String text) {
  final value = double.tryParse(text.replaceAll(',', '.'));
  if (value == null || !value.isFinite) {
    throw LocalizedFormatException(() => l10n.enterValidNumbers);
  }
  return value;
}

class LocalizedFormatException extends FormatException {
  LocalizedFormatException(this._render);
  final String Function() _render;
  @override
  String get message => _render();
}

class LocalizedStateError extends StateError {
  LocalizedStateError(this._render) : super('');
  final String Function() _render;
  @override
  String get message => _render();
}

String errorText(Object error) => switch (error) {
  EcadException e => e.message,
  FileSystemException(:final path) =>
    (path == null ? Msg.fileError : Msg.fileErrorAt(path)).render(),
  FormatException e => e.message,
  StateError e => e.message,
  _ => error.toString(),
};

Future<R> computeLocalized<Q, R>(R Function(Q) callback, Q input) {
  final language = Languages.current;
  return compute((Q value) {
    if (!kIsWeb) Languages.current = language;
    return callback(value);
  }, input);
}

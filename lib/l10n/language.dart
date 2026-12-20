// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui';
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:ecad_core/ecad_core.dart';
import 'generated/app_localizations.dart';

final _translations = {
  for (final locale in AppLocalizations.supportedLocales)
    locale.languageCode: lookupAppLocalizations(locale),
};

AppLocalizations translations(String language) => _translations[language]!;
AppLocalizations get l10n => translations(Languages.current);
Locale get appLocale => Locale(Languages.current);
String localDecimal(String value, [String? language]) =>
    Languages.decimal(value, language ?? Languages.current);

Future<R> computeLocalized<Q, R>(R Function(Q) callback, Q input) {
  final language = Languages.current;
  return compute((Q value) {
    if (!kIsWeb) Languages.current = language;
    return callback(value);
  }, input);
}

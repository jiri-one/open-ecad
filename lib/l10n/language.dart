// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui';
import 'package:ecad_core/ecad_core.dart';
import 'generated/app_localizations.dart';

final _translations = {
  for (final locale in AppLocalizations.supportedLocales)
    locale.languageCode: lookupAppLocalizations(locale),
};

AppLocalizations translations(String language) => _translations[language]!;
AppLocalizations get ui => translations(Languages.current);
Locale get appLocale => Locale(Languages.current);
String decimal(String value, [String? language]) =>
    Languages.decimal(value, language ?? Languages.current);

// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:intl/intl.dart';

part 'messages.g.dart';

String symbolLabel(String key, String language) => _symbols[language]![key]!;

abstract final class Languages {
  static Iterable<String> get supported => _messages.keys;
  static String resolve(String? locale) {
    final code = locale?.split(RegExp('[-_.@]')).first.toLowerCase();
    return supported.contains(code) ? code! : 'en';
  }

  static String current = 'en';

  static final _decimalSeparators = {
    for (final language in supported)
      language: NumberFormat.decimalPattern(language).symbols.DECIMAL_SEP,
  };
  static String decimal(String number, String language) =>
      number.replaceAll('.', _decimalSeparators[language]!);
}

class CoreText {
  const CoreText._(this.key, [this._parameters = const {}]);
  final String key;
  final Map<String, Object> _parameters;
  Map<String, Object> get parameters => {
    for (final entry in _parameters.entries)
      entry.key: switch (entry.value) {
        CoreText text => text.toJson(),
        final value => value,
      },
  };
  Map<String, Object> toJson() => {'key': key, 'parameters': parameters};

  static final _slot = RegExp(r'\{([a-zA-Z]\w*)\}');
  String render([String? language]) {
    final locale = language ?? Languages.current;
    final template = _messages[locale]![key]!;
    if (_parameters.isEmpty) return template;
    return template.replaceAllMapped(_slot, (match) {
      final value = _parameters[match[1]]!;
      return switch (value) {
        CoreText text => text.render(locale),
        double number => Languages.decimal(number.toString(), locale),
        _ => value.toString(),
      };
    });
  }
}

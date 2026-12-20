// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class InterfacePreferences extends ChangeNotifier {
  InterfacePreferences({Future<SharedPreferences> Function()? loadPreferences})
    : _loadPreferences = loadPreferences ?? SharedPreferences.getInstance;

  static const languageKey = 'open_ecad.language';
  static String get systemLanguage =>
      Languages.resolve(PlatformDispatcher.instance.locale.languageCode);

  static Future<void> initializeLanguage() async {
    Languages.current = systemLanguage;
    try {
      final stored = (await SharedPreferences.getInstance()).get(languageKey);
      if (stored is String && Languages.supported.contains(stored)) {
        Languages.current = stored;
      }
    } catch (_) {
      // The editor can start without persistent preferences.
    }
  }

  static const storageKey = 'open_ecad.interface_text_scale';
  static const minScale = 1.0, maxScale = 2.0;
  final Future<SharedPreferences> Function() _loadPreferences;
  Future<void> _pending = Future<void>.value();
  String? _language;
  String? get language => _language;
  double _scale = 1;
  double? _preview;
  bool _disposed = false;

  double get scale => _scale;
  double get effectiveScale => _preview ?? _scale;

  Future<void> load() => _enqueue(() async {
    final preferences = await _loadPreferences();
    final language = preferences.get(languageKey);
    _language =
        language is String && Languages.supported.contains(language)
            ? language
            : null;
    if (!_disposed && _language != null) Languages.current = _language!;
    final stored = preferences.get(storageKey);
    _scale =
        stored is num && stored.isFinite
            ? stored.toDouble().clamp(minScale, maxScale)
            : minScale;
    if (!_disposed) notifyListeners();
  });

  Future<void> save(double scale, {String? language}) {
    if (!scale.isFinite || scale < minScale || scale > maxScale) {
      return Future<void>.error(ArgumentError.value(scale, 'scale'));
    }
    return _enqueue(() async {
      final preferences = await _loadPreferences();
      if (_disposed) return;
      if (!await preferences.setDouble(storageKey, scale)) {
        throw StateError(l10n.couldNotSaveFontSize);
      }
      if (language != null) {
        final system = language.isEmpty;
        if (!system && !Languages.supported.contains(language)) {
          throw ArgumentError.value(language);
        }
        final saved =
            system
                ? await preferences.remove(languageKey)
                : await preferences.setString(languageKey, language);
        if (!saved) throw StateError(l10n.languageSaveFailed);
        _language = system ? null : language;
        Languages.current = _language ?? systemLanguage;
      }
      _scale = scale;
      if (!_disposed) notifyListeners();
    });
  }

  void preview(double? scale) {
    if (_disposed) return;
    assert(scale == null || (scale >= minScale && scale <= maxScale));
    _preview = scale;
    notifyListeners();
  }

  Future<void> _enqueue(Future<void> Function() operation) {
    if (_disposed) return Future.error(StateError(l10n.preferencesDisposed));
    final next = _pending.then((_) async {
      if (!_disposed) await operation();
    });
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

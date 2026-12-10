import 'package:flutter/material.dart';
import 'package:menwaal/app/palette.dart';
import 'package:menwaal/core/calendar/calendar_settings.dart';

import 'startup_theme_stub.dart'
    if (dart.library.js_interop) 'startup_theme_web.dart';

/// Device appearance; unrelated to account data and safe to retain on logout.
class ThemePreferences extends ChangeNotifier {
  ThemePreferences({
    CalendarSettingsStore? store,
    ThemeMode mode = ThemeMode.system,
  }) : _store = store,
       _mode = mode;

  static const _key = 'theme_mode';
  static const _paletteKey = 'theme_palette';
  final CalendarSettingsStore? _store;
  MenvalPalette _palette = MenvalPalette.stone;
  int _paletteRevision = 0;
  ThemeMode _mode;
  bool _disposed = false;
  int _revision = 0;
  Future<void> _writes = Future.value();

  ThemeMode get mode => _mode;
  MenvalPalette get palette => _palette;

  Future<void> load() async {
    await Future.wait([_loadMode(_revision), _loadPalette(_paletteRevision)]);
  }

  Future<void> _loadMode(int revision) async {
    try {
      final saved = await _store?.read(_key);
      if (_disposed || revision != _revision) return;
      _mode =
          ThemeMode.values.where((mode) => mode.name == saved).firstOrNull ??
          _mode;
      rememberStartupTheme(_mode.name);
      notifyListeners();
    } catch (_) {
      // Unreadable storage keeps the default.
    }
  }

  Future<void> _loadPalette(int revision) async {
    try {
      final saved = await _store?.read(_paletteKey);
      if (_disposed || revision != _paletteRevision) return;
      final palette = MenvalPalette.choices
          .where((p) => p.name == saved)
          .firstOrNull;
      if (palette == null || palette == _palette) return;
      _palette = palette;
      notifyListeners();
    } catch (_) {
      // Unreadable storage keeps the default.
    }
  }

  Future<void> setPalette(MenvalPalette palette) {
    if (_disposed) return Future.value();
    _paletteRevision++;
    if (palette != _palette) {
      _palette = palette;
      notifyListeners();
    }
    return _persist(_paletteKey, palette.name);
  }

  Future<void> setMode(ThemeMode mode) async {
    if (_disposed) return;
    _revision++;
    rememberStartupTheme(mode.name);
    if (mode != _mode) {
      _mode = mode;
      notifyListeners();
    }
    await _persist(_key, mode.name);
  }

  Future<void> _persist(String key, String value) {
    return _writes = _writes.then((_) async {
      try {
        await _store?.write(key, value);
      } catch (_) {
        // The session choice remains; selecting it again retries storage.
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class ThemePreferencesScope extends InheritedNotifier<ThemePreferences> {
  const ThemePreferencesScope({
    super.key,
    required ThemePreferences preferences,
    required super.child,
  }) : super(notifier: preferences);

  static ThemePreferences? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ThemePreferencesScope>()
      ?.notifier;
}

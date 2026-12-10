import 'package:web/web.dart' as web;

/// Boot HTML can read this non-sensitive preference before Flutter starts.
void rememberStartupTheme(String mode) {
  try {
    web.window.localStorage.setItem('menval.startup-theme', mode);
  } catch (_) {
    // Browsers can disable storage. Startup then follows the platform theme.
  }
}

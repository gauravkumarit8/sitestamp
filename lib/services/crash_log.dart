import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps the LAST unhandled error on the phone (no network, nothing uploaded).
/// "Settings > Send feedback" adds it to the email the user chooses to send, so
/// a tester's report arrives with the actual error. It holds no photos and no
/// coordinates.
class CrashLog {
  static const String _key = 'last_error';
  static const int _maxChars = 1500;

  static String format(Object error, StackTrace? stack, DateTime at) {
    final text = '${at.toIso8601String()}  $error\n${stack ?? ''}';
    return text.length > _maxChars ? text.substring(0, _maxChars) : text;
  }

  static Future<void> record(Object error, StackTrace? stack) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, format(error, stack, DateTime.now()));
    } catch (_) {}
  }

  /// The last recorded error, or '' if none.
  static Future<String> last() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_key) ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }

  /// Call once at startup, after WidgetsFlutterBinding.ensureInitialized().
  static void install() {
    final previous = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails d) {
      previous?.call(d);
      record(d.exception, d.stack);
    };
    PlatformDispatcher.instance.onError = (Object e, StackTrace s) {
      record(e, s);
      return false; // still let Flutter report it normally
    };
  }
}

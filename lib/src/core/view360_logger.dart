import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

/// Central logger for the SDK.
///
/// Logging is enabled only in debug builds by default so that tokens, user IDs
/// and server responses are never written to device logs in release builds.
/// Host apps may set [enabled] explicitly (for example in a staging build).
class View360Logger {
  View360Logger._();

  /// Whether SDK logging is enabled. Defaults to [kDebugMode].
  static bool enabled = kDebugMode;

  /// Logs a plain debug message (replacement for `debugPrint`).
  static void debug(String? message) {
    if (!enabled || message == null) return;
    debugPrint(message);
  }

  /// Logs a structured message via `dart:developer`.
  static void log(
    String message, {
    required String name,
    int level = 800,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!enabled) return;
    developer.log(
      message,
      name: name,
      level: level,
      error: error,
      stackTrace: stackTrace,
    );
  }

  /// Masks a secret (token, key) leaving only a short prefix/suffix.
  static String redact(String? value) {
    if (value == null || value.isEmpty) return '<none>';
    if (value.length <= 10) return '***';
    return '${value.substring(0, 4)}…${value.substring(value.length - 4)}';
  }
}

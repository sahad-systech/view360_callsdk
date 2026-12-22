import 'package:flutter/widgets.dart';

/// Colors used by the SDK's default call screens.
///
/// Every field has a default (the built-in dark look), so hosts only override
/// what they want to change:
///
/// ```dart
/// View360DefaultCallUi(
///   navigatorKey: navigatorKey,
///   theme: const View360CallTheme(accent: Color(0xFFFF6A00)),
/// );
/// ```
///
/// Call-state chips (connecting / reconnecting / error, etc.) keep their own
/// fixed colors so state stays recognizable across brands.
@immutable
class View360CallTheme {
  const View360CallTheme({
    this.background = const Color(0xFF0B0F19),
    this.incomingBackground = const Color(0xFF0F172A),
    this.surface = const Color(0xFF1E293B),
    this.border = const Color(0xFF334155),
    this.textSecondary = const Color(0xFF94A3B8),
    this.accent = const Color(0xFF38BDF8),
    this.accept = const Color(0xFF22C55E),
    this.danger = const Color(0xFFEF4444),
    this.dangerDark = const Color(0xFFDC2626),
    this.primary = const Color(0xFF3B82F6),
    this.primaryDark = const Color(0xFF2563EB),
  });

  /// Background of the connecting and in-call screens.
  final Color background;

  /// Background of the incoming-call screen.
  final Color incomingBackground;

  /// Cards, avatars and idle buttons.
  final Color surface;

  /// Outlines on [surface] elements.
  final Color border;

  /// Captions and secondary labels.
  final Color textSecondary;

  /// Avatar ring/initial and highlights.
  final Color accent;

  /// Accept button and "online" dot.
  final Color accept;

  /// Decline / hang-up button and error highlights.
  final Color danger;

  /// Stronger danger shade (end-call fill, error snackbars).
  final Color dangerDark;

  /// Active toggle outline (for example speaker on).
  final Color primary;

  /// Active toggle fill.
  final Color primaryDark;

  /// The theme provided by the nearest [View360CallThemeScope], or the
  /// default theme when there is none.
  static View360CallTheme of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<View360CallThemeScope>()
          ?.theme ??
      const View360CallTheme();
}

/// Makes a [View360CallTheme] available to the SDK call screens below it.
class View360CallThemeScope extends InheritedWidget {
  const View360CallThemeScope({
    super.key,
    required this.theme,
    required super.child,
  });

  final View360CallTheme theme;

  @override
  bool updateShouldNotify(View360CallThemeScope old) => theme != old.theme;
}

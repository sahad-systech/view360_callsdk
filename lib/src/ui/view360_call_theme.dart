import 'package:material_ui/material_ui.dart';

/// Colors and fonts for the SDK's default call screens.
///
/// Every value has a default, so `const View360CallTheme()` gives the stock
/// dark look. Override only what your brand needs:
///
/// ```dart
/// View360DefaultCallUi(
///   theme: const View360CallTheme(
///     accent: Color(0xFF7C3AED),
///     fontFamily: 'Inter',
///   ),
/// )
/// ```
@immutable
class View360CallTheme {
  const View360CallTheme({
    this.background = const Color(0xFF0B0F19),
    this.surface = const Color(0xFF1E293B),
    this.border = const Color(0xFF334155),
    this.textPrimary = const Color(0xFFFFFFFF),
    this.textSecondary = const Color(0xFF94A3B8),
    this.labelColor = const Color(0xFFCBD5E1),
    this.accent = const Color(0xFF38BDF8),
    this.activeAccent = const Color(0xFF3B82F6),
    this.success = const Color(0xFF22C55E),
    this.warning = const Color(0xFFD97706),
    this.danger = const Color(0xFFDC2626),
    this.fontFamily,
    this.monoFontFamily,
    this.textStyleBuilder,
  });

  /// Screen background.
  final Color background;

  /// Cards, chips, avatars and inactive buttons.
  final Color surface;

  /// Outlines of [surface] elements.
  final Color border;

  /// Names, headlines and the call timer.
  final Color textPrimary;

  /// Subtitles and descriptions.
  final Color textSecondary;

  /// Labels under buttons and inside chips.
  final Color labelColor;

  /// Avatar glow while ringing or connecting.
  final Color accent;

  /// Avatar glow and speaker button during an active call.
  final Color activeAccent;

  /// Accept button and "Connected" status.
  final Color success;

  /// "Connecting", "Ringing" and "Reconnecting" status.
  final Color warning;

  /// Decline and end buttons, muted microphone and error states.
  final Color danger;

  /// Font for all text. `null` uses the app's default font.
  final String? fontFamily;

  /// Font for the call timer. `null` uses [fontFamily] with tabular figures.
  final String? monoFontFamily;

  /// Applied last to every text style, for fonts that are not a plain family
  /// name. For example, to use Google Fonts without bundling the font:
  ///
  /// ```dart
  /// View360CallTheme(textStyleBuilder: (s) => GoogleFonts.inter(textStyle: s))
  /// ```
  final TextStyle Function(TextStyle style)? textStyleBuilder;

  TextStyle _build(TextStyle style) => textStyleBuilder?.call(style) ?? style;

  /// A text style in this theme's font.
  TextStyle text({
    required double size,
    FontWeight weight = FontWeight.w400,
    Color? color,
    double? letterSpacing,
    double? height,
  }) => _build(
    TextStyle(
      fontFamily: fontFamily,
      fontSize: size,
      fontWeight: weight,
      color: color ?? textPrimary,
      letterSpacing: letterSpacing,
      height: height,
    ),
  );

  /// A text style for the call timer.
  TextStyle mono({required double size}) {
    final style = TextStyle(
      fontFamily: monoFontFamily ?? fontFamily,
      fontSize: size,
      fontWeight: FontWeight.w700,
      color: textPrimary,
      letterSpacing: 1.5,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    // An explicit mono font wins over the builder's font.
    return monoFontFamily != null ? style : _build(style);
  }

  View360CallTheme copyWith({
    Color? background,
    Color? surface,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? labelColor,
    Color? accent,
    Color? activeAccent,
    Color? success,
    Color? warning,
    Color? danger,
    String? fontFamily,
    String? monoFontFamily,
    TextStyle Function(TextStyle style)? textStyleBuilder,
  }) => View360CallTheme(
    background: background ?? this.background,
    surface: surface ?? this.surface,
    border: border ?? this.border,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    labelColor: labelColor ?? this.labelColor,
    accent: accent ?? this.accent,
    activeAccent: activeAccent ?? this.activeAccent,
    success: success ?? this.success,
    warning: warning ?? this.warning,
    danger: danger ?? this.danger,
    fontFamily: fontFamily ?? this.fontFamily,
    monoFontFamily: monoFontFamily ?? this.monoFontFamily,
    textStyleBuilder: textStyleBuilder ?? this.textStyleBuilder,
  );
}

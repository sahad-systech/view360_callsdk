import 'package:material_ui/material_ui.dart';

import '../view360_call_theme.dart';

/// First letter of [name], upper-cased, or `?` when empty.
String callInitial(String name) {
  final trimmed = name.trim();
  return trimmed.isEmpty ? '?' : trimmed[0].toUpperCase();
}

/// What the status badge shows before its label.
enum CallBadgeIndicator { none, dot, spinner, error, missed }

/// Pill showing the call status, tinted with [color].
class CallStatusBadge extends StatelessWidget {
  const CallStatusBadge({
    super.key,
    required this.theme,
    required this.color,
    required this.label,
    this.indicator = CallBadgeIndicator.none,
  });

  final View360CallTheme theme;
  final Color color;
  final String label;
  final CallBadgeIndicator indicator;

  @override
  Widget build(BuildContext context) {
    final foreground = Color.lerp(color, Colors.white, 0.4)!;
    final Widget? leading = switch (indicator) {
      CallBadgeIndicator.none => null,
      CallBadgeIndicator.dot => Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: foreground, shape: BoxShape.circle),
      ),
      CallBadgeIndicator.spinner => SizedBox(
        width: 9,
        height: 9,
        child: CircularProgressIndicator(strokeWidth: 1.8, color: foreground),
      ),
      CallBadgeIndicator.error => Icon(
        Icons.error_outline_rounded,
        size: 13,
        color: foreground,
      ),
      CallBadgeIndicator.missed => Icon(
        Icons.phone_missed_rounded,
        size: 13,
        color: foreground,
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.8)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[leading, const SizedBox(width: 7)],
          Text(
            label,
            style: theme.text(
              size: 12,
              weight: FontWeight.w600,
              color: foreground,
            ),
          ),
        ],
      ),
    );
  }
}

/// Round avatar with the remote party's initial and a soft halo in [glow].
/// Pulses while [pulse] is non-null.
class CallAvatar extends StatelessWidget {
  const CallAvatar({
    super.key,
    required this.theme,
    required this.name,
    required this.size,
    required this.glow,
    this.pulse,
  });

  final View360CallTheme theme;
  final String name;
  final double size;
  final Color glow;
  final Animation<double>? pulse;

  @override
  Widget build(BuildContext context) {
    final avatar = Container(
      width: size + 28,
      height: size + 28,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            glow.withValues(alpha: 0.24),
            glow.withValues(alpha: 0.02),
          ],
        ),
      ),
      alignment: Alignment.center,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: theme.surface,
          shape: BoxShape.circle,
          border: Border.all(color: glow.withValues(alpha: 0.75), width: 2.2),
          boxShadow: [
            BoxShadow(
              color: glow.withValues(alpha: 0.28),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        alignment: Alignment.center,
        child: Text(
          callInitial(name),
          style: theme.text(
            size: (size * 0.38).clamp(32.0, 48.0),
            weight: FontWeight.w700,
          ),
        ),
      ),
    );

    final animation = pulse;
    if (animation == null) return avatar;
    return ScaleTransition(scale: animation, child: avatar);
  }
}

/// Circular call control with a label underneath.
class CallRoundButton extends StatelessWidget {
  const CallRoundButton({
    super.key,
    required this.theme,
    required this.size,
    required this.icon,
    required this.label,
    required this.onTap,
    required this.background,
    Color? borderColor,
    this.iconColor,
    this.glow = false,
    this.enabled = true,
  }) : borderColor = borderColor ?? background;

  final View360CallTheme theme;
  final double size;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color background;
  final Color borderColor;
  final Color? iconColor;
  final bool glow;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final active = enabled && onTap != null;
    return Semantics(
      button: true,
      enabled: active,
      label: label,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: active ? onTap : null,
              customBorder: const CircleBorder(),
              child: Opacity(
                opacity: active ? 1.0 : 0.45,
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: background,
                    shape: BoxShape.circle,
                    border: Border.all(color: borderColor, width: 1.5),
                    boxShadow: [
                      BoxShadow(
                        color: glow
                            ? background.withValues(alpha: 0.45)
                            : Colors.black.withValues(alpha: 0.3),
                        blurRadius: glow ? 18 : 8,
                        offset: Offset(0, glow ? 6 : 3),
                      ),
                    ],
                  ),
                  child: Icon(
                    icon,
                    color: iconColor ?? theme.textPrimary,
                    size: size * 0.44,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          // The label is part of the button: tapping it does the same.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: active ? onTap : null,
            child: Text(
              label,
              style: theme.text(
                size: 13,
                weight: FontWeight.w500,
                color: active ? theme.labelColor : theme.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Small rounded "back" button in the top-left corner.
class CallBackButton extends StatelessWidget {
  const CallBackButton({super.key, required this.theme, required this.onTap});

  final View360CallTheme theme;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: theme.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: theme.border),
          ),
          child: Icon(
            Icons.arrow_back_ios_new_rounded,
            size: 15,
            color: theme.labelColor,
            semanticLabel: 'Back',
          ),
        ),
      ),
    );
  }
}

/// Chip with an icon and one line of text, e.g. the room name.
class CallInfoChip extends StatelessWidget {
  const CallInfoChip({
    super.key,
    required this.theme,
    required this.icon,
    required this.text,
  });

  final View360CallTheme theme;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: theme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: theme.textSecondary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.text(
                size: 13,
                weight: FontWeight.w500,
                color: theme.labelColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-width error message.
class CallErrorBanner extends StatelessWidget {
  const CallErrorBanner({
    super.key,
    required this.theme,
    required this.message,
  });

  final View360CallTheme theme;
  final String message;

  @override
  Widget build(BuildContext context) {
    final foreground = Color.lerp(theme.danger, Colors.white, 0.55)!;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.danger.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.danger.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: foreground, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.text(size: 12.5, color: foreground, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sizes shared by the connecting and in-call screens, scaled to the screen.
class CallLayoutMetrics {
  CallLayoutMetrics.of(BuildContext context)
    : this._(MediaQuery.sizeOf(context));

  CallLayoutMetrics._(Size size)
    : width = size.width,
      height = size.height,
      horizontalPadding = size.width > 600
          ? (size.width - 460) / 2
          : (size.width * 0.06).clamp(18.0, 28.0),
      avatarSize = (size.height * 0.15).clamp(90.0, 124.0),
      titleSize = (size.width * 0.062).clamp(21.0, 26.0),
      buttonSize = (size.width * 0.17).clamp(58.0, 72.0);

  final double width;
  final double height;
  final double horizontalPadding;
  final double avatarSize;
  final double titleSize;
  final double buttonSize;

  /// A gap of [fraction] of the screen height, kept between [min] and [max].
  double gap(double fraction, double min, double max) =>
      (height * fraction).clamp(min, max);
}

/// Scaffold shared by the call screens: dark background, safe area, centred
/// column that scrolls on small screens, and back/close handled by [onBack].
class CallScaffold extends StatelessWidget {
  const CallScaffold({
    super.key,
    required this.theme,
    required this.onBack,
    required this.children,
  });

  final View360CallTheme theme;

  /// Called for the system back gesture. The route never pops by itself.
  final VoidCallback onBack;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final metrics = CallLayoutMetrics.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onBack();
      },
      child: Scaffold(
        backgroundColor: theme.background,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              padding: EdgeInsets.symmetric(
                horizontal: metrics.horizontalPadding,
                vertical: 18,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 36,
                ),
                child: IntrinsicHeight(child: Column(children: children)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

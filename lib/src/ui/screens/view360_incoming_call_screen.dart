import 'package:material_ui/material_ui.dart';

import '../../manager/view360_call_manager.dart';
import '../../models/incoming_call_event.dart';
import '../view360_call_theme.dart';
import '../widgets/call_widgets.dart';

/// Ringing screen for a call that arrives while the app is in the foreground.
///
/// Accept and Decline go through [manager], which moves on to the connecting
/// screen or closes this one. Back declines the call.
class View360IncomingCallScreen extends StatefulWidget {
  const View360IncomingCallScreen({
    super.key,
    required this.manager,
    required this.event,
    this.theme = const View360CallTheme(),
    this.appName = 'View360',
  });

  final View360CallManager manager;
  final IncomingCallEvent event;
  final View360CallTheme theme;

  /// Shown under the caller's name as "`appName` Voice Call".
  final String appName;

  @override
  State<View360IncomingCallScreen> createState() =>
      _View360IncomingCallScreenState();
}

class _View360IncomingCallScreenState extends State<View360IncomingCallScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  )..repeat(reverse: true);

  late final Animation<double> _pulse = Tween<double>(begin: 0.95, end: 1.1)
      .animate(
        CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
      );

  bool _isProcessing = false;

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _run(Future<bool> Function() action) async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);
    final succeeded = await action();
    if (mounted && !succeeded) setState(() => _isProcessing = false);
  }

  void _accept() => _run(
    () async => (await widget.manager.acceptCall(widget.event)).success,
  );

  void _decline() => _run(
    () async => (await widget.manager.rejectCall(widget.event)).success,
  );

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final callerName = widget.event.callerName ?? widget.event.callerId;
    final metrics = CallLayoutMetrics.of(context);
    final buttonSize = metrics.buttonSize.clamp(64.0, 72.0);

    return CallScaffold(
      theme: theme,
      onBack: _decline,
      children: [
        const SizedBox(height: 16),
        CallStatusBadge(
          theme: theme,
          color: theme.success,
          label: 'Incoming Voice Call',
          indicator: CallBadgeIndicator.dot,
        ),
        const SizedBox(height: 24),
        Text(
          callerName,
          textAlign: TextAlign.center,
          style: theme.text(
            size: 28,
            weight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${widget.appName} Voice Call',
          textAlign: TextAlign.center,
          style: theme.text(size: 15, color: theme.textSecondary),
        ),
        const Spacer(),
        SizedBox(height: metrics.gap(0.04, 24, 40)),
        CallAvatar(
          theme: theme,
          name: callerName,
          size: (metrics.avatarSize * 1.1).clamp(100.0, 140.0),
          glow: theme.accent,
          pulse: _pulse,
        ),
        SizedBox(height: metrics.gap(0.04, 24, 40)),
        const Spacer(),
        Padding(
          padding: EdgeInsets.only(bottom: metrics.gap(0.04, 16, 40)),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              CallRoundButton(
                theme: theme,
                size: buttonSize,
                icon: Icons.call_end_rounded,
                label: 'Decline',
                background: theme.danger,
                glow: true,
                enabled: !_isProcessing,
                onTap: _decline,
              ),
              CallRoundButton(
                theme: theme,
                size: buttonSize,
                icon: Icons.call_rounded,
                label: 'Accept',
                background: theme.success,
                glow: true,
                enabled: !_isProcessing,
                onTap: _accept,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

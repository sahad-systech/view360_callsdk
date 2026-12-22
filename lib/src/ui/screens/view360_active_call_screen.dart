import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/view360_call_state.dart';
import '../../manager/view360_call_manager.dart';
import '../../view360_call.dart';
import '../view360_call_theme.dart';
import '../widgets/call_widgets.dart';

/// In-call screen: call timer, mute, speaker and hang-up.
///
/// The timer starts once the other party is in the room. When they leave, the
/// call is ended and the screen closes.
class View360ActiveCallScreen extends StatefulWidget {
  const View360ActiveCallScreen({
    super.key,
    required this.manager,
    required this.call,
    required this.remoteDisplayName,
    required this.roomName,
    this.callId,
    this.theme = const View360CallTheme(),
    this.showRoomName = false,
  });

  final View360CallManager manager;
  final View360Call call;

  /// Name of the other party, shown under the avatar.
  final String remoteDisplayName;
  final String roomName;
  final String? callId;
  final View360CallTheme theme;

  /// Shows the LiveKit room name. Useful when debugging, not for end users.
  final bool showRoomName;

  @override
  State<View360ActiveCallScreen> createState() =>
      _View360ActiveCallScreenState();
}

class _View360ActiveCallScreenState extends State<View360ActiveCallScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat(reverse: true);

  late final Animation<double> _pulse = Tween<double>(begin: 0.96, end: 1.05)
      .animate(
        CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
      );

  View360Call get _call => widget.call;

  int _seconds = 0;
  Timer? _timer;
  ChangeNotifier? _observedRoom;
  bool _hasRemoteParticipant = false;
  bool _isEnding = false;

  @override
  void initState() {
    super.initState();
    _call.controller.addListener(_onCallStateChanged);
    _observeRoom();
    if (_call.controller.state.status == View360CallStatus.connected &&
        _hasRemoteParticipant) {
      _startTimer();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pulseController.dispose();
    _observedRoom?.removeListener(_onRoomChanged);
    _call.controller.removeListener(_onCallStateChanged);
    super.dispose();
  }

  void _observeRoom() {
    final room = _call.liveKitService.room;
    if (room == null || identical(_observedRoom, room)) return;
    _observedRoom?.removeListener(_onRoomChanged);
    _observedRoom = room;
    room.addListener(_onRoomChanged);
    if (room.remoteParticipants.isNotEmpty) _hasRemoteParticipant = true;
  }

  void _onRoomChanged() {
    if (!mounted) return;
    final room = _call.liveKitService.room;
    if (room == null) return;

    if (room.remoteParticipants.isNotEmpty) {
      _hasRemoteParticipant = true;
      if (_call.controller.state.status == View360CallStatus.connected &&
          _timer == null) {
        _startTimer();
      }
      setState(() {});
    } else if (_hasRemoteParticipant &&
        _call.liveKitService.isConnected &&
        !_isEnding) {
      // The other party left the room.
      _endCall(remoteEnded: true);
    }
  }

  void _onCallStateChanged() {
    if (!mounted) return;
    _observeRoom();
    final status = _call.controller.state.status;

    if (status == View360CallStatus.connected) {
      final room = _call.liveKitService.room;
      if (room != null && room.remoteParticipants.isNotEmpty) {
        _hasRemoteParticipant = true;
      }
      if (_hasRemoteParticipant && _timer == null) _startTimer();
    } else if (status == View360CallStatus.disconnected ||
        status == View360CallStatus.failed) {
      _timer?.cancel();
      _timer = null;
    }
    setState(() {});
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _seconds++);
    });
  }

  String get _formattedDuration {
    final minutes = (_seconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (_seconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Future<void> _toggleMute() async {
    try {
      if (_call.controller.state.isMuted) {
        await _call.unmute();
      } else {
        await _call.mute();
      }
    } catch (e) {
      widget.manager.showErrorFeedback('Failed to change microphone: $e');
    }
  }

  Future<void> _toggleSpeaker() async {
    try {
      await _call.toggleSpeaker();
    } catch (e) {
      widget.manager.showErrorFeedback('Failed to change speaker: $e');
    }
  }

  Future<void> _endCall({bool remoteEnded = false}) async {
    if (_isEnding) return;
    _isEnding = true;
    if (mounted) setState(() {});
    _timer?.cancel();
    _timer = null;

    final manager = widget.manager;
    final callId = widget.callId ?? manager.activeCallId;

    if (callId != null && callId.isNotEmpty) {
      manager.suppressEndedNotification(callId);
      manager.clearActiveCallId(callId);
      try {
        final res = await _call.endCall(callId: callId);
        if (!remoteEnded && !res.success && res.message.isNotEmpty) {
          manager.showErrorFeedback(res.message);
        }
      } catch (e) {
        debugPrint('View360 end call error: $e');
        try {
          await _call.disconnect();
        } catch (_) {}
      }
    } else {
      try {
        await _call.disconnect();
      } catch (_) {}
    }

    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final state = _call.controller.state;
    final metrics = CallLayoutMetrics.of(context);
    final connected = state.status == View360CallStatus.connected;
    final inCall = connected && _hasRemoteParticipant;
    final spacing = (metrics.width * 0.05).clamp(16.0, 24.0);
    final badge = _badge(theme, state.status);

    return CallScaffold(
      theme: theme,
      onBack: _endCall,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            CallBackButton(theme: theme, onTap: _isEnding ? null : _endCall),
            CallStatusBadge(
              theme: theme,
              color: badge.$1,
              label: badge.$2,
              indicator: badge.$3,
            ),
          ],
        ),
        SizedBox(height: metrics.gap(0.04, 24, 42)),
        CallAvatar(
          theme: theme,
          name: widget.remoteDisplayName,
          size: metrics.avatarSize,
          glow: inCall ? theme.activeAccent : theme.border,
          pulse: inCall ? _pulse : null,
        ),
        const SizedBox(height: 18),
        Text(
          widget.remoteDisplayName,
          textAlign: TextAlign.center,
          style: theme.text(
            size: metrics.titleSize,
            weight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
        ),
        if (widget.showRoomName && widget.roomName.isNotEmpty) ...[
          const SizedBox(height: 8),
          CallInfoChip(
            theme: theme,
            icon: Icons.meeting_room_outlined,
            text: 'Room: ${widget.roomName}',
          ),
        ],
        SizedBox(height: metrics.gap(0.03, 20, 32)),
        Text(
          _formattedDuration,
          style: theme.mono(size: (metrics.width * 0.11).clamp(36.0, 48.0)),
        ),
        const SizedBox(height: 6),
        Text(
          _description(state.status),
          textAlign: TextAlign.center,
          style: theme.text(size: 13, color: theme.textSecondary),
        ),
        if (state.error != null ||
            state.status == View360CallStatus.failed) ...[
          const SizedBox(height: 18),
          CallErrorBanner(
            theme: theme,
            message: state.error ?? 'Connection failed.',
          ),
        ],
        const Spacer(),
        SizedBox(height: metrics.gap(0.04, 24, 40)),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CallRoundButton(
              theme: theme,
              size: metrics.buttonSize,
              icon: state.isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
              iconColor: state.isMuted
                  ? Color.lerp(theme.danger, Colors.white, 0.4)
                  : null,
              background: state.isMuted
                  ? Color.lerp(theme.danger, Colors.black, 0.45)!
                  : theme.surface,
              borderColor: state.isMuted ? theme.danger : theme.border,
              label: state.isMuted ? 'Unmute' : 'Mute',
              enabled: connected,
              onTap: _toggleMute,
            ),
            SizedBox(width: spacing),
            CallRoundButton(
              theme: theme,
              size: metrics.buttonSize,
              icon: state.isSpeakerOn
                  ? Icons.volume_up_rounded
                  : Icons.volume_down_rounded,
              background: state.isSpeakerOn
                  ? theme.activeAccent
                  : theme.surface,
              borderColor: state.isSpeakerOn
                  ? Color.lerp(theme.activeAccent, Colors.white, 0.15)
                  : theme.border,
              glow: state.isSpeakerOn,
              label: 'Speaker',
              enabled: connected,
              onTap: _toggleSpeaker,
            ),
            SizedBox(width: spacing),
            CallRoundButton(
              theme: theme,
              size: metrics.buttonSize,
              icon: Icons.call_end_rounded,
              background: theme.danger,
              borderColor: Color.lerp(theme.danger, Colors.white, 0.15),
              glow: true,
              label: _isEnding ? 'Ending...' : 'End Call',
              enabled: !_isEnding,
              onTap: _endCall,
            ),
          ],
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  (Color, String, CallBadgeIndicator) _badge(
    View360CallTheme theme,
    View360CallStatus status,
  ) => switch (status) {
    View360CallStatus.connected when !_hasRemoteParticipant => (
      theme.warning,
      'Ringing',
      CallBadgeIndicator.spinner,
    ),
    View360CallStatus.connected => (
      theme.success,
      'Connected',
      CallBadgeIndicator.dot,
    ),
    View360CallStatus.connecting => (
      theme.warning,
      'Connecting',
      CallBadgeIndicator.spinner,
    ),
    View360CallStatus.reconnecting => (
      theme.warning,
      'Reconnecting',
      CallBadgeIndicator.spinner,
    ),
    View360CallStatus.disconnecting => (
      theme.textSecondary,
      'Disconnecting',
      CallBadgeIndicator.none,
    ),
    View360CallStatus.failed => (
      theme.danger,
      'Connection Failed',
      CallBadgeIndicator.error,
    ),
    View360CallStatus.disconnected => (
      theme.textSecondary,
      'Disconnected',
      CallBadgeIndicator.dot,
    ),
  };

  String _description(View360CallStatus status) => switch (status) {
    View360CallStatus.connected =>
      _hasRemoteParticipant
          ? 'Voice call active'
          : 'Waiting for participant to join...',
    View360CallStatus.connecting => 'Connecting to voice room...',
    View360CallStatus.reconnecting => 'Reconnecting voice stream...',
    View360CallStatus.disconnecting => 'Disconnecting from call...',
    View360CallStatus.failed => 'Call failed to establish',
    View360CallStatus.disconnected => 'Call ended',
  };
}

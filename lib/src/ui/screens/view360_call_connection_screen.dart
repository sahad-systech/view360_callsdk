import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/view360_call_state.dart';
import '../../manager/view360_call_manager.dart';
import '../../view360_call.dart';
import '../view360_call_theme.dart';
import '../widgets/call_widgets.dart';

enum _CallerPhase { initiating, connecting, ringing, timedOut, failed, ended }

/// Screen shown while a call is being set up.
///
/// - **Receiver** ([isCaller] false): shown after accepting, until the manager
///   has joined the room and replaces it with the in-call screen.
/// - **Caller** ([isCaller] true): starts the call, joins the room, waits for
///   the receiver to join, then asks [manager] for the in-call screen. If
///   nobody answers within [ringTimeout] the call is cancelled.
class View360CallConnectionScreen extends StatefulWidget {
  const View360CallConnectionScreen({
    super.key,
    required this.manager,
    required this.call,
    required this.isCaller,
    required this.participantName,
    required this.remoteDisplayName,
    this.targetUserId,
    this.callId,
    this.roomName,
    this.theme = const View360CallTheme(),
    this.showRoomName = false,
    this.ringTimeout = const Duration(seconds: 45),
  });

  final View360CallManager manager;
  final View360Call call;
  final bool isCaller;
  final String participantName;
  final String remoteDisplayName;
  final String? targetUserId;
  final String? callId;
  final String? roomName;
  final View360CallTheme theme;

  /// Shows the LiveKit room name. Useful when debugging, not for end users.
  final bool showRoomName;

  /// How long the caller waits for an answer before cancelling.
  final Duration ringTimeout;

  @override
  State<View360CallConnectionScreen> createState() =>
      _View360CallConnectionScreenState();
}

class _View360CallConnectionScreenState
    extends State<View360CallConnectionScreen>
    with SingleTickerProviderStateMixin {
  static const _noAnswer = 'No answer. The receiver did not accept the call.';
  static const _endedBeforeAnswer =
      'Call disconnected before receiver accepted';

  late final AnimationController _pulseController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat(reverse: true);

  late final Animation<double> _pulse = Tween<double>(begin: 0.95, end: 1.07)
      .animate(
        CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
      );

  View360CallManager get _manager => widget.manager;
  View360Call get _call => widget.call;

  _CallerPhase _phase = _CallerPhase.initiating;
  String? _callId;
  String? _roomName;
  String? _errorMessage;

  bool _isCancelled = false;
  bool _hasTransitioned = false;
  bool _isProcessing = false;

  Timer? _ringTimer;
  VoidCallback? _removeWaitListeners;

  @override
  void initState() {
    super.initState();
    _callId = widget.callId;
    _roomName = widget.roomName;
    _call.controller.addListener(_onControllerChanged);
    if (widget.isCaller) _startOutgoingCall();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _stopWaiting();
    _call.controller.removeListener(_onControllerChanged);

    // Leaving mid-setup (e.g. the route was removed) must not leave the
    // receiver ringing or the caller sitting in an empty room.
    if (widget.isCaller &&
        !_hasTransitioned &&
        !_isCancelled &&
        !_isTerminal) {
      _isCancelled = true;
      unawaited(_cleanupCallerCall());
    }
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  bool get _hasRemoteParticipant {
    final room = _call.liveKitService.room;
    return room != null && room.remoteParticipants.isNotEmpty;
  }

  bool get _isTerminal {
    if (widget.isCaller) {
      return _phase == _CallerPhase.failed ||
          _phase == _CallerPhase.timedOut ||
          _phase == _CallerPhase.ended;
    }
    final status = _call.controller.state.status;
    return status == View360CallStatus.failed ||
        status == View360CallStatus.disconnected;
  }

  void _stopWaiting() {
    _ringTimer?.cancel();
    _ringTimer = null;
    _removeWaitListeners?.call();
    _removeWaitListeners = null;
  }

  /// Cancels the call on the server and leaves the room. Without [force] the
  /// cancel is sent only while the call is still the manager's active call.
  /// Returns the server's error message, if the cancel failed with one.
  Future<String?> _cleanupCallerCall({bool force = false}) async {
    final callId = _callId;
    _callId = null;
    String? cancelError;
    if (callId != null && callId.isNotEmpty) {
      final shouldCancel = force || _manager.activeCallId == callId;
      _manager.clearActiveCallId(callId);
      if (shouldCancel) {
        try {
          final res = await _call.cancelCall(callId);
          if (!res.success && res.message.isNotEmpty) cancelError = res.message;
        } catch (_) {}
      }
    }
    try {
      await _call.disconnect();
    } catch (_) {}
    return cancelError;
  }

  void _setPhase(_CallerPhase phase, [String? error]) {
    if (!mounted) return;
    setState(() {
      _phase = phase;
      if (error != null) _errorMessage = error;
    });
  }

  Future<void> _startOutgoingCall() async {
    final targetUserId = (widget.targetUserId ?? widget.remoteDisplayName)
        .trim();

    try {
      final res = await _call.initiateCall(receiverId: targetUserId);
      final initiated = res.data;

      if (_isCancelled || !mounted) {
        if (res.success && initiated != null && initiated.callId.isNotEmpty) {
          try {
            await _call.cancelCall(initiated.callId);
          } catch (_) {}
        }
        try {
          await _call.disconnect();
        } catch (_) {}
        return;
      }

      if (!res.success || initiated == null) {
        throw Exception(
          res.message.isNotEmpty ? res.message : 'Failed to initiate call',
        );
      }

      final roomName = initiated.roomName.trim();
      if (roomName.isEmpty) {
        throw Exception('Call initiated without a valid room name');
      }

      _callId = initiated.callId;
      _roomName = roomName;
      _manager.setActiveCallId(initiated.callId);
      _setPhase(_CallerPhase.connecting);

      await _call.connect(
        roomName: roomName,
        participantName: widget.participantName,
      );

      if (_isCancelled || !mounted) {
        await _cleanupCallerCall();
        return;
      }

      if (_call.controller.state.status != View360CallStatus.connected) {
        throw Exception(_call.controller.state.error ?? 'Connection failed');
      }

      if (_hasRemoteParticipant) {
        _goToActiveCall();
        return;
      }

      _setPhase(_CallerPhase.ringing);
      _waitForAnswer();
    } catch (e) {
      _stopWaiting();
      await _cleanupCallerCall();
      if (_isCancelled || !mounted) return;
      _setPhase(_CallerPhase.failed, _formatError(e));
    }
  }

  void _waitForAnswer() {
    final room = _call.liveKitService.room;
    if (room == null) {
      unawaited(_cleanupCallerCall());
      _setPhase(
        _CallerPhase.failed,
        _call.controller.state.error ?? _endedBeforeAnswer,
      );
      return;
    }

    void onChanged() {
      if (!mounted || _isCancelled || _hasTransitioned) return;
      final status = _call.controller.state.status;

      if (status == View360CallStatus.connected && _hasRemoteParticipant) {
        _goToActiveCall();
        return;
      }

      if (_call.liveKitService.room == null ||
          status == View360CallStatus.disconnected ||
          status == View360CallStatus.failed) {
        _stopWaiting();
        unawaited(_cleanupCallerCall());
        _setPhase(
          status == View360CallStatus.failed
              ? _CallerPhase.failed
              : _CallerPhase.ended,
          _call.controller.state.error ?? _endedBeforeAnswer,
        );
      }
    }

    room.addListener(onChanged);
    _call.controller.addListener(onChanged);
    _removeWaitListeners = () {
      room.removeListener(onChanged);
      _call.controller.removeListener(onChanged);
    };

    _ringTimer = Timer(widget.ringTimeout, () async {
      if (!mounted || _isCancelled || _hasTransitioned) return;
      _stopWaiting();
      final cancelError = await _cleanupCallerCall(force: true);
      _setPhase(_CallerPhase.timedOut, cancelError ?? _noAnswer);
    });
  }

  void _goToActiveCall() {
    if (_hasTransitioned || _isCancelled || !mounted) return;
    final roomName = (_roomName ?? '').trim();
    final callId = (_callId ?? _manager.activeCallId ?? '').trim();
    if (roomName.isEmpty || callId.isEmpty) return;

    _hasTransitioned = true;
    _stopWaiting();
    _manager.transitionConnectionToActiveCall(
      callId: callId,
      participantName: widget.participantName,
      roomName: roomName,
    );
  }

  String _formatError(Object error) {
    final message = error
        .toString()
        .replaceFirst('Exception: ', '')
        .replaceFirst('View360CallException: ', '')
        .trim();
    return message.isNotEmpty ? message : 'Connection failed.';
  }

  Future<void> _cancelOrClose() async {
    if (_isProcessing) return;

    if (_isTerminal) {
      if (!widget.isCaller) {
        await _manager.endCall(callId: _callId, dismissScreens: false);
      }
      if (mounted) Navigator.of(context).pop();
      return;
    }

    setState(() {
      _isProcessing = true;
      _isCancelled = true;
    });
    _stopWaiting();

    if (widget.isCaller) {
      await _cleanupCallerCall();
    } else {
      await _manager.endCall(callId: _callId, dismissScreens: false);
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final callState = _call.controller.state;
    final metrics = CallLayoutMetrics.of(context);
    final view = widget.isCaller
        ? _callerView(theme, callState.status)
        : _receiverView(theme, callState.status);
    final name = widget.remoteDisplayName;

    final bool isError = widget.isCaller
        ? (_phase == _CallerPhase.failed || _phase == _CallerPhase.timedOut)
        : callState.status == View360CallStatus.failed;
    final bool showError =
        isError || (!widget.isCaller && callState.error != null);
    final errorText =
        _errorMessage ??
        callState.error ??
        (_phase == _CallerPhase.timedOut ? _noAnswer : 'Connection failed.');

    final String actionLabel = _isProcessing
        ? (widget.isCaller ? 'Cancelling...' : 'Ending...')
        : _isTerminal
        ? 'Close'
        : (widget.isCaller ? 'Cancel Call' : 'End Call');

    return CallScaffold(
      theme: theme,
      onBack: _cancelOrClose,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            CallBackButton(
              theme: theme,
              onTap: _isProcessing ? null : _cancelOrClose,
            ),
            CallStatusBadge(
              theme: theme,
              color: view.color,
              label: view.badge,
              indicator: view.indicator,
            ),
          ],
        ),
        SizedBox(height: metrics.gap(0.035, 16, 40)),
        CallAvatar(
          theme: theme,
          name: name,
          size: metrics.avatarSize,
          glow: isError ? theme.danger : theme.accent,
          pulse: _isTerminal ? null : _pulse,
        ),
        const SizedBox(height: 16),
        Text(
          name,
          textAlign: TextAlign.center,
          style: theme.text(
            size: metrics.titleSize,
            weight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
        ),
        if (widget.showRoomName && (_roomName ?? '').isNotEmpty) ...[
          const SizedBox(height: 10),
          CallInfoChip(
            theme: theme,
            icon: Icons.meeting_room_outlined,
            text: 'Room: $_roomName',
          ),
        ],
        SizedBox(height: metrics.gap(0.025, 14, 28)),
        Text(
          view.headline,
          textAlign: TextAlign.center,
          style: theme.text(size: 20, weight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          view.subtitle,
          textAlign: TextAlign.center,
          style: theme.text(
            size: 13.5,
            color: theme.textSecondary,
            height: 1.4,
          ),
        ),
        if (showError) ...[
          const SizedBox(height: 20),
          CallErrorBanner(theme: theme, message: errorText),
        ],
        const Spacer(),
        SizedBox(height: metrics.gap(0.025, 16, 32)),
        CallRoundButton(
          theme: theme,
          size: metrics.buttonSize,
          icon: _isTerminal ? Icons.close_rounded : Icons.call_end_rounded,
          label: actionLabel,
          background: _isTerminal ? theme.surface : theme.danger,
          borderColor: _isTerminal
              ? theme.border
              : Color.lerp(theme.danger, Colors.white, 0.15),
          glow: !_isTerminal,
          enabled: !_isProcessing,
          onTap: _cancelOrClose,
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  _StatusView _callerView(View360CallTheme theme, View360CallStatus status) {
    final name = widget.remoteDisplayName;
    final reconnecting = status == View360CallStatus.reconnecting;
    return switch (_phase) {
      _CallerPhase.initiating => _StatusView(
        theme.activeAccent,
        'Calling',
        CallBadgeIndicator.spinner,
        'Calling...',
        'Sending call invitation to $name...',
      ),
      _CallerPhase.connecting => _StatusView(
        theme.warning,
        'Connecting',
        CallBadgeIndicator.spinner,
        'Connecting...',
        'Joining voice room...',
      ),
      _CallerPhase.ringing => _StatusView(
        theme.warning,
        reconnecting ? 'Reconnecting' : 'Ringing',
        CallBadgeIndicator.spinner,
        reconnecting ? 'Reconnecting...' : 'Ringing...',
        'Waiting for $name to accept and connect...',
      ),
      _CallerPhase.timedOut => _StatusView(
        theme.danger,
        'No Answer',
        CallBadgeIndicator.missed,
        'No Answer',
        '$name did not answer the call.',
      ),
      _CallerPhase.failed => _StatusView(
        theme.danger,
        'Connection Failed',
        CallBadgeIndicator.error,
        'Connection Failed',
        'Unable to connect the voice call.',
      ),
      _CallerPhase.ended => _StatusView(
        theme.textSecondary,
        'Disconnected',
        CallBadgeIndicator.dot,
        'Call Ended',
        'Call ended before receiver connected.',
      ),
    };
  }

  _StatusView _receiverView(View360CallTheme theme, View360CallStatus status) {
    return switch (status) {
      View360CallStatus.connected => _StatusView(
        theme.success,
        'Connected',
        CallBadgeIndicator.dot,
        'Connected',
        'Connected! Opening active call...',
      ),
      View360CallStatus.connecting => _StatusView(
        theme.warning,
        'Connecting',
        CallBadgeIndicator.spinner,
        'Connecting...',
        'Connecting you to the voice call...',
      ),
      View360CallStatus.reconnecting => _StatusView(
        theme.warning,
        'Reconnecting',
        CallBadgeIndicator.spinner,
        'Reconnecting...',
        'Reconnecting to voice room...',
      ),
      View360CallStatus.disconnecting => _StatusView(
        theme.textSecondary,
        'Disconnecting',
        CallBadgeIndicator.none,
        'Disconnecting...',
        'Ending call connection...',
      ),
      View360CallStatus.failed => _StatusView(
        theme.danger,
        'Connection Failed',
        CallBadgeIndicator.error,
        'Connection Failed',
        'Call failed to connect.',
      ),
      View360CallStatus.disconnected => _StatusView(
        theme.textSecondary,
        'Disconnected',
        CallBadgeIndicator.dot,
        'Disconnected',
        'Disconnected from call.',
      ),
    };
  }
}

/// Badge, headline and subtitle for one call status.
class _StatusView {
  const _StatusView(
    this.color,
    this.badge,
    this.indicator,
    this.headline,
    this.subtitle,
  );

  final Color color;
  final String badge;
  final CallBadgeIndicator indicator;
  final String headline;
  final String subtitle;
}

// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:flutter/material.dart';
import 'view360_call_theme.dart';

import '../manager/view360_call_manager.dart';
import '../core/view360_call_state.dart';
import '../view360_call.dart';

enum _CallerConnectionPhase {
  initiating,
  connecting,
  ringing,
  timedOut,
  failed,
  disconnected,
}

/// Intermediate screen displayed while a voice call is connecting.
///
/// - For the **receiver** (`isCaller == false`), this screen is shown after
///   accepting an incoming call and remains visible until the LiveKit room
///   connection succeeds, then transitions to `View360ActiveCallScreen`.
/// - For the **caller** (`isCaller == true`), this screen initiates the call,
///   connects to the room, waits for the receiver to accept and join the room,
///   and only then transitions to `View360ActiveCallScreen`; otherwise it remains on
///   this screen showing the current status or error.
class View360ConnectionScreen extends StatefulWidget {
  final View360CallManager manager;
  final View360Call call;
  final bool isCaller;
  final String participantName;
  final String remoteDisplayName;
  final String? targetUserId;
  final String? callId;
  final String? roomName;
  final Duration ringTimeout;
  final Listenable? remoteParticipantListenable;
  final bool Function()? hasRemoteParticipantOverride;

  const View360ConnectionScreen({
    super.key,
    required this.manager,
    required this.call,
    required this.isCaller,
    required this.participantName,
    required this.remoteDisplayName,
    this.targetUserId,
    this.callId,
    this.roomName,
    this.ringTimeout = const Duration(seconds: 45),
    this.remoteParticipantListenable,
    this.hasRemoteParticipantOverride,
  });

  @override
  State<View360ConnectionScreen> createState() => _CallConnectionScreenState();
}

class _CallConnectionScreenState extends State<View360ConnectionScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;

  _CallerConnectionPhase _callerPhase = _CallerConnectionPhase.initiating;
  String? _callId;
  String? _roomName;
  String? _errorMessage;

  bool _isCancelled = false;
  bool _hasTransitioned = false;
  bool _isActionProcessing = false;

  Timer? _ringTimeoutTimer;
  VoidCallback? _callerWaitCleanup;

  @override
  void initState() {
    super.initState();
    _callId = widget.callId;
    _roomName = widget.roomName;

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.95, end: 1.07).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    widget.call.controller.addListener(_onControllerChanged);

    if (widget.isCaller) {
      _startOutgoingCall();
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {});
  }

  bool _hasRemoteParticipant() {
    if (widget.hasRemoteParticipantOverride != null) {
      return widget.hasRemoteParticipantOverride!();
    }
    final room = widget.call.liveKitService.room;
    return room != null && room.remoteParticipants.isNotEmpty;
  }

  void _cleanupWaitListeners() {
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = null;
    _callerWaitCleanup?.call();
    _callerWaitCleanup = null;
  }

  Future<void> _cleanupCallerCall({bool cancelOnServer = true}) async {
    final callId = _callId;
    _callId = null;
    if (callId != null && callId.isNotEmpty) {
      final shouldCancel =
          cancelOnServer && widget.manager.activeCallId == callId;
      widget.manager.clearActiveCallId(callId);
      if (shouldCancel) {
        try {
          await widget.call.cancelCall(callId);
        } catch (_) {}
      }
    }
    try {
      await widget.call.disconnect();
    } catch (_) {}
  }

  Future<void> _startOutgoingCall() async {
    final targetUserId =
        (widget.targetUserId ?? widget.remoteDisplayName).trim();

    try {
      final res = await widget.call.initiateCall(receiverId: targetUserId);
      if (_isCancelled || !mounted) {
        if (res.success && res.data != null && res.data!.callId.isNotEmpty) {
          try {
            await widget.call.cancelCall(res.data!.callId);
          } catch (_) {}
        }
        try {
          await widget.call.disconnect();
        } catch (_) {}
        return;
      }

      if (!res.success || res.data == null) {
        final errorMsg = res.message.isNotEmpty
            ? res.message
            : 'Failed to initiate call';
        throw Exception(errorMsg);
      }

      final initiated = res.data!;
      final roomName = initiated.roomName.trim();
      if (roomName.isEmpty) {
        throw Exception('Call initiated without a valid room name');
      }

      _callId = initiated.callId;
      _roomName = roomName;
      widget.manager.setActiveCallId(initiated.callId);

      if (mounted) {
        setState(() {
          _callerPhase = _CallerConnectionPhase.connecting;
        });
      }

      await widget.call.connect(
        roomName: roomName,
        participantName: widget.participantName,
      );

      if (_isCancelled || !mounted) {
        await _cleanupCallerCall();
        return;
      }

      if (widget.call.controller.state.status != View360CallStatus.connected) {
        throw Exception(
          widget.call.controller.state.error ?? 'Connection failed',
        );
      }

      if (_hasRemoteParticipant()) {
        _transitionCallerToActiveCall();
        return;
      }

      if (mounted) {
        setState(() {
          _callerPhase = _CallerConnectionPhase.ringing;
        });
      }

      _attachCallerWaitListeners();
    } catch (e) {
      _cleanupWaitListeners();
      await _cleanupCallerCall();
      if (_isCancelled || !mounted) return;

      setState(() {
        _callerPhase = _CallerConnectionPhase.failed;
        _errorMessage = _formatError(e);
      });
    }
  }

  void _attachCallerWaitListeners() {
    final Listenable? roomListenable =
        widget.remoteParticipantListenable ?? widget.call.liveKitService.room;
    if (roomListenable == null) {
      unawaited(_cleanupCallerCall());
      setState(() {
        _callerPhase = _CallerConnectionPhase.failed;
        _errorMessage =
            widget.call.controller.state.error ??
            'Call disconnected before receiver accepted';
      });
      return;
    }

    if (widget.call.controller.state.status == View360CallStatus.connected &&
        _hasRemoteParticipant()) {
      _transitionCallerToActiveCall();
      return;
    }

    void onRoomOrControllerChanged() {
      if (!mounted || _isCancelled || _hasTransitioned) return;
      final currentRoom =
          widget.remoteParticipantListenable ?? widget.call.liveKitService.room;
      final status = widget.call.controller.state.status;

      if (status == View360CallStatus.connected && _hasRemoteParticipant()) {
        _transitionCallerToActiveCall();
        return;
      }

      if (currentRoom == null ||
          status == View360CallStatus.disconnected ||
          status == View360CallStatus.failed) {
        _cleanupWaitListeners();
        unawaited(_cleanupCallerCall());
        setState(() {
          _callerPhase = status == View360CallStatus.failed
              ? _CallerConnectionPhase.failed
              : _CallerConnectionPhase.disconnected;
          _errorMessage =
              widget.call.controller.state.error ??
              'Call disconnected before receiver accepted';
        });
      }
    }

    roomListenable.addListener(onRoomOrControllerChanged);
    widget.call.controller.addListener(onRoomOrControllerChanged);
    _callerWaitCleanup = () {
      roomListenable.removeListener(onRoomOrControllerChanged);
      widget.call.controller.removeListener(onRoomOrControllerChanged);
    };

    _ringTimeoutTimer = Timer(widget.ringTimeout, () async {
      if (!mounted || _isCancelled || _hasTransitioned) return;
      _cleanupWaitListeners();

      String timeoutMessage =
          'No answer. The receiver did not accept the call.';
      final callId = _callId;
      _callId = null;
      widget.manager.clearActiveCallId(callId);

      if (callId != null && callId.isNotEmpty) {
        try {
          final cancelRes = await widget.call.cancelCall(callId);
          if (!cancelRes.success && cancelRes.message.isNotEmpty) {
            timeoutMessage = cancelRes.message;
          }
        } catch (_) {}
      }

      try {
        await widget.call.disconnect();
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _callerPhase = _CallerConnectionPhase.timedOut;
        _errorMessage = timeoutMessage;
      });
    });
  }

  void _transitionCallerToActiveCall() {
    if (_hasTransitioned || _isCancelled || !mounted) return;
    final roomName = (_roomName ?? '').trim();
    final callId = (_callId ?? widget.manager.activeCallId ?? '').trim();
    if (roomName.isEmpty || callId.isEmpty) return;

    _hasTransitioned = true;
    _cleanupWaitListeners();

    widget.manager.transitionConnectionToActiveCall(
      callId: callId,
      participantName: widget.participantName,
      roomName: roomName,
    );
  }

  String _formatError(Object error) {
    var message = error.toString().replaceFirst('Exception: ', '');
    if (message.startsWith('View360CallException: ')) {
      message = message.replaceFirst('View360CallException: ', '');
    }
    return message.trim().isNotEmpty ? message.trim() : 'Connection failed.';
  }

  bool get _isTerminalState {
    if (widget.isCaller) {
      return _callerPhase == _CallerConnectionPhase.failed ||
          _callerPhase == _CallerConnectionPhase.timedOut ||
          _callerPhase == _CallerConnectionPhase.disconnected;
    }
    final status = widget.call.controller.state.status;
    return status == View360CallStatus.failed ||
        status == View360CallStatus.disconnected;
  }

  Future<void> _handleCancelOrEnd() async {
    if (_isActionProcessing) return;

    if (_isTerminalState) {
      if (!widget.isCaller) {
        await widget.manager.endCall(
          callId: _callId,
          dismissScreens: false,
        );
      }
      if (mounted) {
        Navigator.of(context).pop();
      }
      return;
    }

    setState(() {
      _isActionProcessing = true;
      _isCancelled = true;
    });
    _cleanupWaitListeners();

    if (widget.isCaller) {
      await _cleanupCallerCall();
    } else {
      await widget.manager.endCall(
        callId: _callId,
        dismissScreens: false,
      );
    }

    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _cleanupWaitListeners();
    widget.call.controller.removeListener(_onControllerChanged);

    if (widget.isCaller &&
        !_hasTransitioned &&
        !_isCancelled &&
        (_callerPhase == _CallerConnectionPhase.initiating ||
            _callerPhase == _CallerConnectionPhase.connecting ||
            _callerPhase == _CallerConnectionPhase.ringing)) {
      _isCancelled = true;
      final callId = _callId;
      _callId = null;
      final shouldCancel =
          callId != null &&
          callId.isNotEmpty &&
          widget.manager.activeCallId == callId;
      widget.manager.clearActiveCallId(callId);
      if (shouldCancel) {
        widget.call.cancelCall(callId).then<void>((_) {}, onError: (_) {});
      }
      widget.call.disconnect().catchError((_) {});
    }

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final callState = widget.call.controller.state;
    final mediaQuery = MediaQuery.of(context);
    final screenWidth = mediaQuery.size.width;
    final screenHeight = mediaQuery.size.height;

    final double horizontalPadding = screenWidth > 600
        ? (screenWidth - 460) / 2
        : (screenWidth * 0.06).clamp(18.0, 28.0);
    final double avatarSize = (screenHeight * 0.14).clamp(84.0, 116.0);
    final double avatarFontSize = (avatarSize * 0.38).clamp(32.0, 44.0);
    final double titleFontSize = (screenWidth * 0.06).clamp(21.0, 25.0);
    final double controlButtonSize = (screenWidth * 0.16).clamp(58.0, 70.0);

    final String displayError =
        _errorMessage ??
        callState.error ??
        (_callerPhase == _CallerConnectionPhase.timedOut
            ? 'No answer. The receiver did not accept the call.'
            : 'Connection failed.');

    final bool showErrorBanner = widget.isCaller
        ? (_callerPhase == _CallerConnectionPhase.failed ||
            _callerPhase == _CallerConnectionPhase.timedOut)
        : (callState.status == View360CallStatus.failed ||
            callState.error != null);

    final bool isErrorAccent = widget.isCaller
        ? (_callerPhase == _CallerConnectionPhase.failed ||
            _callerPhase == _CallerConnectionPhase.timedOut)
        : (callState.status == View360CallStatus.failed);

    final String actionLabel = _isActionProcessing
        ? (widget.isCaller ? 'Cancelling...' : 'Ending...')
        : (_isTerminalState
            ? 'Close'
            : (widget.isCaller ? 'Cancel Call' : 'End Call'));

    final IconData actionIcon =
        _isTerminalState ? Icons.close_rounded : Icons.call_end_rounded;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleCancelOrEnd();
        }
      },
      child: Scaffold(
        backgroundColor: View360CallTheme.of(context).background,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                padding: EdgeInsets.symmetric(
                  horizontal: horizontalPadding,
                  vertical: 18.0,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: constraints.maxHeight - 36,
                  ),
                  child: IntrinsicHeight(
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            InkWell(
                              onTap:
                                  _isActionProcessing ? null : _handleCancelOrEnd,
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                padding: const EdgeInsets.all(9),
                                decoration: BoxDecoration(
                                  color: View360CallTheme.of(context).surface,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: View360CallTheme.of(context).border,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.arrow_back_ios_new_rounded,
                                  size: 15,
                                  color: Color(0xFFE2E8F0),
                                ),
                              ),
                            ),
                            _buildStatusBadge(callState.status),
                          ],
                        ),

                        SizedBox(
                          height: (screenHeight * 0.035).clamp(16.0, 40.0),
                        ),

                        Center(
                          child: AnimatedBuilder(
                            animation: _pulseAnimation,
                            builder: (context, child) {
                              final shouldPulse = !_isTerminalState;
                              final accentColor = isErrorAccent
                                  ? View360CallTheme.of(context).danger
                                  : View360CallTheme.of(context).accent;
                              return Transform.scale(
                                scale: shouldPulse ? _pulseAnimation.value : 1.0,
                                child: Container(
                                  width: avatarSize + 28,
                                  height: avatarSize + 28,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: RadialGradient(
                                      colors: [
                                        accentColor.withValues(alpha: 0.24),
                                        accentColor.withValues(alpha: 0.02),
                                      ],
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Container(
                                    width: avatarSize,
                                    height: avatarSize,
                                    decoration: BoxDecoration(
                                      color: View360CallTheme.of(context).surface,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: accentColor.withValues(
                                          alpha: 0.75,
                                        ),
                                        width: 2.2,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: accentColor.withValues(
                                            alpha: 0.28,
                                          ),
                                          blurRadius: 22,
                                          offset: const Offset(0, 8),
                                        ),
                                      ],
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      widget.remoteDisplayName.isNotEmpty
                                          ? widget.remoteDisplayName[0]
                                              .toUpperCase()
                                          : '?',
                                      style: TextStyle(
                                        fontSize: avatarFontSize,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 16),

                        Text(
                          widget.remoteDisplayName,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: titleFontSize,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 10),

                        if ((_roomName ?? '').isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: View360CallTheme.of(context).surface,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: View360CallTheme.of(context).border,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.meeting_room_outlined,
                                  size: 14,
                                  color: View360CallTheme.of(context).textSecondary,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    'Room: $_roomName',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                      color: Color(0xFFCBD5E1),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                        SizedBox(
                          height: (screenHeight * 0.025).clamp(14.0, 28.0),
                        ),

                        Text(
                          _getHeadlineText(callState.status),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 8),

                        Text(
                          _getSubtitleText(callState.status),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w400,
                            color: View360CallTheme.of(context).textSecondary,
                            height: 1.4,
                          ),
                        ),

                        if (showErrorBanner) ...[
                          const SizedBox(height: 20),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFF450A0A,
                              ).withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: Color(0xFF991B1B),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  color: Color(0xFFF87171),
                                  size: 20,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    displayError,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: Color(0xFFFCA5A5),
                                      height: 1.3,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        const Spacer(),
                        SizedBox(
                          height: (screenHeight * 0.025).clamp(16.0, 32.0),
                        ),

                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: _isActionProcessing
                                    ? null
                                    : _handleCancelOrEnd,
                                borderRadius: BorderRadius.circular(
                                  controlButtonSize / 2,
                                ),
                                child: Opacity(
                                  opacity: _isActionProcessing ? 0.5 : 1.0,
                                  child: Container(
                                    width: controlButtonSize,
                                    height: controlButtonSize,
                                    decoration: BoxDecoration(
                                      color: _isTerminalState
                                          ? View360CallTheme.of(context).surface
                                          : View360CallTheme.of(context).dangerDark,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: _isTerminalState
                                            ? Color(0xFF475569)
                                            : View360CallTheme.of(context).danger,
                                        width: 1.5,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: (_isTerminalState
                                                  ? Colors.black
                                                  : View360CallTheme.of(context).dangerDark)
                                              .withValues(alpha: 0.4),
                                          blurRadius: 18,
                                          offset: const Offset(0, 6),
                                        ),
                                      ],
                                    ),
                                    child: Icon(
                                      actionIcon,
                                      color: Colors.white,
                                      size: controlButtonSize * 0.44,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            GestureDetector(
                              onTap: _isActionProcessing
                                  ? null
                                  : _handleCancelOrEnd,
                              child: Text(
                                actionLabel,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: Color(0xFFCBD5E1),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBadge(View360CallStatus status) {
    final Color bg;
    final Color border;
    final Color textColor;
    final String label;
    Widget? leading;

    if (widget.isCaller) {
      switch (_callerPhase) {
        case _CallerConnectionPhase.initiating:
          bg = Color(0xFF1E3A8A).withValues(alpha: 0.45);
          border = View360CallTheme.of(context).primary;
          textColor = Color(0xFF93C5FD);
          label = 'Calling';
          leading = const SizedBox(
            width: 9,
            height: 9,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: Color(0xFF93C5FD),
            ),
          );
          break;
        case _CallerConnectionPhase.connecting:
          bg = Color(0xFF451A03);
          border = Color(0xFFD97706);
          textColor = Color(0xFFFBBF24);
          label = 'Connecting';
          leading = const SizedBox(
            width: 9,
            height: 9,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: Color(0xFFFBBF24),
            ),
          );
          break;
        case _CallerConnectionPhase.ringing:
          bg = Color(0xFF451A03);
          border = Color(0xFFD97706);
          textColor = Color(0xFFFBBF24);
          label = status == View360CallStatus.reconnecting
              ? 'Reconnecting'
              : 'Ringing';
          leading = const SizedBox(
            width: 9,
            height: 9,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: Color(0xFFFBBF24),
            ),
          );
          break;
        case _CallerConnectionPhase.timedOut:
          bg = Color(0xFF450A0A);
          border = View360CallTheme.of(context).dangerDark;
          textColor = Color(0xFFF87171);
          label = 'No Answer';
          leading = const Icon(
            Icons.phone_missed_rounded,
            size: 13,
            color: Color(0xFFF87171),
          );
          break;
        case _CallerConnectionPhase.failed:
          bg = Color(0xFF450A0A);
          border = View360CallTheme.of(context).dangerDark;
          textColor = Color(0xFFF87171);
          label = 'Connection Failed';
          leading = const Icon(
            Icons.error_outline_rounded,
            size: 13,
            color: Color(0xFFF87171),
          );
          break;
        case _CallerConnectionPhase.disconnected:
          bg = View360CallTheme.of(context).surface;
          border = View360CallTheme.of(context).border;
          textColor = View360CallTheme.of(context).textSecondary;
          label = 'Disconnected';
          leading = Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(
              color: Color(0xFF64748B),
              shape: BoxShape.circle,
            ),
          );
          break;
      }
    } else {
      switch (status) {
        case View360CallStatus.connected:
          bg = Color(0xFF064E3B);
          border = Color(0xFF059669);
          textColor = Color(0xFF34D399);
          label = 'Connected';
          leading = Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(
              color: Color(0xFF34D399),
              shape: BoxShape.circle,
            ),
          );
          break;
        case View360CallStatus.connecting:
          bg = Color(0xFF451A03);
          border = Color(0xFFD97706);
          textColor = Color(0xFFFBBF24);
          label = 'Connecting';
          leading = const SizedBox(
            width: 9,
            height: 9,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: Color(0xFFFBBF24),
            ),
          );
          break;
        case View360CallStatus.reconnecting:
          bg = Color(0xFF451A03);
          border = Color(0xFFEA580C);
          textColor = Color(0xFFFB923C);
          label = 'Reconnecting';
          leading = const SizedBox(
            width: 9,
            height: 9,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: Color(0xFFFB923C),
            ),
          );
          break;
        case View360CallStatus.disconnecting:
          bg = View360CallTheme.of(context).surface;
          border = Color(0xFF475569);
          textColor = View360CallTheme.of(context).textSecondary;
          label = 'Disconnecting';
          break;
        case View360CallStatus.failed:
          bg = Color(0xFF450A0A);
          border = View360CallTheme.of(context).dangerDark;
          textColor = Color(0xFFF87171);
          label = 'Connection Failed';
          leading = const Icon(
            Icons.error_outline_rounded,
            size: 13,
            color: Color(0xFFF87171),
          );
          break;
        case View360CallStatus.disconnected:
          bg = View360CallTheme.of(context).surface;
          border = View360CallTheme.of(context).border;
          textColor = View360CallTheme.of(context).textSecondary;
          label = 'Disconnected';
          leading = Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(
              color: Color(0xFF64748B),
              shape: BoxShape.circle,
            ),
          );
          break;
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[leading, const SizedBox(width: 7)],
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }

  String _getHeadlineText(View360CallStatus status) {
    if (widget.isCaller) {
      switch (_callerPhase) {
        case _CallerConnectionPhase.initiating:
          return 'Calling...';
        case _CallerConnectionPhase.connecting:
          return 'Connecting...';
        case _CallerConnectionPhase.ringing:
          return status == View360CallStatus.reconnecting
              ? 'Reconnecting...'
              : 'Ringing...';
        case _CallerConnectionPhase.timedOut:
          return 'No Answer';
        case _CallerConnectionPhase.failed:
          return 'Connection Failed';
        case _CallerConnectionPhase.disconnected:
          return 'Call Ended';
      }
    }

    switch (status) {
      case View360CallStatus.connected:
        return 'Connected';
      case View360CallStatus.connecting:
        return 'Connecting...';
      case View360CallStatus.reconnecting:
        return 'Reconnecting...';
      case View360CallStatus.disconnecting:
        return 'Disconnecting...';
      case View360CallStatus.failed:
        return 'Connection Failed';
      case View360CallStatus.disconnected:
        return 'Disconnected';
    }
  }

  String _getSubtitleText(View360CallStatus status) {
    if (widget.isCaller) {
      switch (_callerPhase) {
        case _CallerConnectionPhase.initiating:
          return 'Sending call invitation to ${widget.remoteDisplayName}...';
        case _CallerConnectionPhase.connecting:
          return 'Joining voice room...';
        case _CallerConnectionPhase.ringing:
          return 'Waiting for ${widget.remoteDisplayName} to accept and connect...';
        case _CallerConnectionPhase.timedOut:
          return '${widget.remoteDisplayName} did not answer the call.';
        case _CallerConnectionPhase.failed:
          return 'Unable to connect the voice call.';
        case _CallerConnectionPhase.disconnected:
          return 'Call ended before receiver connected.';
      }
    }

    switch (status) {
      case View360CallStatus.connected:
        return 'Connected! Opening active call...';
      case View360CallStatus.connecting:
        return 'Connecting you to the voice call...';
      case View360CallStatus.reconnecting:
        return 'Reconnecting to voice room...';
      case View360CallStatus.disconnecting:
        return 'Ending call connection...';
      case View360CallStatus.failed:
        return 'Call failed to connect.';
      case View360CallStatus.disconnected:
        return 'Disconnected from call.';
    }
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/call_action_event.dart';
import '../models/incoming_call_event.dart';

/// Handler interface for displaying and controlling incoming-call notifications.
typedef CallNotificationHandler = Future<void> Function(CallKitParams params);

/// Service responsible for presenting native incoming-call notifications,
/// managing full-screen intent displays, and routing Accept/Reject actions.
class CallNotificationService {
  static final Map<String, DateTime> _recentlyHandledCalls = {};
  static const Duration _deduplicationWindow = Duration(seconds: 15);
  static final Map<String, DateTime> _suppressedDismissalCalls = {};
  static DateTime? _suppressedEndAllAt;
  static const Duration _dismissalSuppressionWindow = Duration(seconds: 3);

  static StreamSubscription<CallEvent?>? _callEventSubscription;
  static final StreamController<CallActionEvent> _actionController =
      StreamController<CallActionEvent>.broadcast();

  /// Stream of user and system call actions (accept, decline, timeout, ended).
  static Stream<CallActionEvent> get actionStream => _actionController.stream;

  /// Custom handler override (primarily for unit testing and headless isolates).
  static CallNotificationHandler? customShowHandler;

  /// Checks if a call with [callId] was already handled recently.
  static bool isDuplicate(String callId) {
    _cleanExpiredCalls();
    return _recentlyHandledCalls.containsKey(callId);
  }

  /// Records a call ID to prevent duplicate notification triggers.
  static void markHandled(String callId) {
    _cleanExpiredCalls();
    _recentlyHandledCalls[callId] = DateTime.now();
  }

  static void _cleanExpiredCalls() {
    final now = DateTime.now();
    _recentlyHandledCalls.removeWhere(
      (_, time) => now.difference(time) > _deduplicationWindow,
    );
  }

  /// Displays the native incoming-call notification and full-screen UI.
  ///
  /// Works in foreground, background, and terminated states.
  static Future<bool> showIncomingCall(
    IncomingCallEvent event, {
    String appName = 'View360Call',
    String? avatar,
    int duration = 30000,
    bool isVideo = false,
  }) async {
    if (isDuplicate(event.callId)) {
      return false;
    }
    markHandled(event.callId);

    final params = CallKitParams(
      id: event.callId,
      nameCaller: event.callerName ?? event.callerId,
      appName: appName,
      avatar: avatar,
      handle: event.callerId,
      type: isVideo ? 1 : 0,
      duration: duration,
      textAccept: 'Accept',
      textDecline: 'Decline',
      extra: <String, dynamic>{
        'callId': event.callId,
        'callerId': event.callerId,
        'receiverId': event.receiverId,
        'roomName': event.roomName,
        if (event.callerName != null) 'callerName': event.callerName,
        'timestamp': event.timestamp.toIso8601String(),
      },
      headers: <String, dynamic>{},
      android: const AndroidParams(
        isCustomNotification: false,
        isShowLogo: false,
        ringtonePath: 'system_ringtone',
        backgroundColor: '#0955fa',
        actionColor: '#4CAF50',
        textColor: '#ffffff',
        incomingCallNotificationChannelName: 'Incoming Calls',
        missedCallNotificationChannelName: 'Missed Calls',
        isShowFullLockedScreen: true,
      ),
      ios: const IOSParams(
        iconName: 'CallKitLogo',
        handleType: 'generic',
        supportsVideo: true,
        maximumCallGroups: 2,
        maximumCallsPerCallGroup: 1,
        audioSessionMode: 'default',
        audioSessionActive: true,
        audioSessionPreferredSampleRate: 44100.0,
        audioSessionPreferredIOBufferDuration: 0.005,
        supportsDTMF: true,
        supportsHolding: true,
        supportsGrouping: false,
        supportsUngrouping: false,
        ringtonePath: 'system_ringtone',
      ),
    );

    try {
      if (customShowHandler != null) {
        await customShowHandler!(params);
      } else {
        await FlutterCallkitIncoming.showCallkitIncoming(params);
      }
      return true;
    } catch (e, stackTrace) {
      debugPrint(
        'View360Call CallNotificationService: Failed to display incoming call UI: $e\n$stackTrace',
      );
      return false;
    }
  }

  /// Dismisses an active call notification by its [callId].
  ///
  /// Suppresses synthetic `decline` / `ended` CallKit callbacks triggered by
  /// programmatically ending an unanswered or active notification.
  static Future<void> endCall(String callId) async {
    final trimmed = callId.trim();
    if (trimmed.isNotEmpty) {
      _cleanExpiredDismissalSuppressions();
      _suppressedDismissalCalls[trimmed] = DateTime.now();
    }
    try {
      await FlutterCallkitIncoming.endCall(callId);
    } catch (e) {
      debugPrint(
        'View360Call CallNotificationService: Failed to end call $callId: $e',
      );
    }
  }

  /// Dismisses all active call notifications.
  static Future<void> endAllCalls() async {
    _suppressedEndAllAt = DateTime.now();
    try {
      await FlutterCallkitIncoming.endAllCalls();
    } catch (e) {
      debugPrint(
        'View360Call CallNotificationService: Failed to end all calls: $e',
      );
    }
  }

  static void _cleanExpiredDismissalSuppressions() {
    final now = DateTime.now();
    _suppressedDismissalCalls.removeWhere(
      (_, time) => now.difference(time) > _dismissalSuppressionWindow,
    );
    if (_suppressedEndAllAt != null &&
        now.difference(_suppressedEndAllAt!) > _dismissalSuppressionWindow) {
      _suppressedEndAllAt = null;
    }
  }

  static bool _shouldSuppressAction(CallActionEvent action) {
    if (action.actionType != CallActionType.decline &&
        action.actionType != CallActionType.ended) {
      return false;
    }
    _cleanExpiredDismissalSuppressions();
    if (_suppressedEndAllAt != null) {
      return true;
    }
    return _suppressedDismissalCalls.containsKey(action.callId.trim());
  }

  /// Initializes the listener for CallKit user actions (Accept, Decline, Timeout, Ended).
  static void initializeActionListeners({
    void Function(CallActionEvent action)? onAction,
  }) {
    if (_callEventSubscription != null) return;

    try {
      _callEventSubscription = FlutterCallkitIncoming.onEvent.listen((
        CallEvent? callEvent,
      ) {
        if (callEvent == null) return;
        final action = _mapCallEvent(callEvent);
        if (action != null) {
          if (_shouldSuppressAction(action)) {
            return;
          }
          if (!_actionController.isClosed) {
            _actionController.add(action);
          }
          if (onAction != null) {
            onAction(action);
          }
        }
      });
    } catch (e) {
      debugPrint(
        'View360Call CallNotificationService: onEvent listener setup error: $e',
      );
    }
  }

  static CallActionEvent? _mapCallEvent(CallEvent callEvent) {
    final body = callEvent.body is Map
        ? Map<String, dynamic>.from(callEvent.body as Map)
        : <String, dynamic>{};

    final callId =
        body['id']?.toString() ??
        (body['extra'] is Map
            ? (body['extra'] as Map)['callId']?.toString()
            : null) ??
        '';

    if (callId.isEmpty) return null;

    final callerName = body['nameCaller']?.toString();
    final extra = body['extra'] is Map
        ? Map<String, dynamic>.from(body['extra'] as Map)
        : <String, dynamic>{};

    CallActionType actionType;
    switch (callEvent.event) {
      case Event.actionCallAccept:
        actionType = CallActionType.accept;
        break;
      case Event.actionCallDecline:
        actionType = CallActionType.decline;
        break;
      case Event.actionCallTimeout:
        actionType = CallActionType.timeout;
        break;
      case Event.actionCallEnded:
        actionType = CallActionType.ended;
        break;
      default:
        actionType = CallActionType.custom;
    }

    return CallActionEvent(
      callId: callId,
      actionType: actionType,
      callerName: callerName,
      extra: extra,
      rawBody: body,
    );
  }

  /// Requests required notification and microphone permissions.
  ///
  /// On Android 13+ (API 33+), requests `POST_NOTIFICATIONS`.
  static Future<bool> requestPermissions({
    bool includeMicrophone = true,
  }) async {
    try {
      final notifStatus = await Permission.notification.request();

      if (includeMicrophone) {
        await Permission.microphone.request();
      }

      return notifStatus.isGranted;
    } catch (e) {
      debugPrint(
        'View360Call CallNotificationService: Error requesting permissions: $e',
      );
      return false;
    }
  }

  /// Resets resources and listeners.
  static void dispose() {
    _callEventSubscription?.cancel();
    _callEventSubscription = null;
    _recentlyHandledCalls.clear();
    _suppressedDismissalCalls.clear();
    _suppressedEndAllAt = null;
  }
}

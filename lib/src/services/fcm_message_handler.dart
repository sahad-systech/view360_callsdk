import 'dart:async';
import 'dart:developer';

import 'package:firebase_messaging/firebase_messaging.dart';

import '../models/incoming_call_event.dart';
import 'call_notification_service.dart';
import 'incoming_call_parser.dart';

/// Dedicated service responsible for FCM message listening and incoming-call event distribution.
///
/// Handles:
/// - Foreground messages (`FirebaseMessaging.onMessage`)
/// - Background notification taps (`FirebaseMessaging.onMessageOpenedApp`)
/// - Terminated app launch notification taps (`FirebaseMessaging.getInitialMessage`)
/// - Deduplication of initial launch messages and duplicate listener prevention.
/// - Call cancellation events (`type: 'cancel_call'`).
class FCMMessageHandlerService {
  final Stream<RemoteMessage>? _customOnMessageStream;
  final Stream<RemoteMessage>? _customOnMessageOpenedAppStream;
  final Future<RemoteMessage?> Function()? _customGetInitialMessage;

  StreamSubscription<RemoteMessage>? _onMessageSubscription;
  StreamSubscription<RemoteMessage>? _onMessageOpenedAppSubscription;

  final StreamController<IncomingCallEvent> _incomingCallController =
      StreamController<IncomingCallEvent>.broadcast();

  final StreamController<String> _cancelCallController =
      StreamController<String>.broadcast();

  final List<IncomingCallEvent> _pendingEvents = [];
  void Function(IncomingCallEvent event)? _onIncomingCallCallback;
  void Function(String callId)? _onCallCancelledCallback;

  bool _isInitialized = false;
  bool _initialMessageHandled = false;
  String? _handledInitialMessageId;

  FCMMessageHandlerService({
    Stream<RemoteMessage>? onMessageStream,
    Stream<RemoteMessage>? onMessageOpenedAppStream,
    Future<RemoteMessage?> Function()? getInitialMessageFn,
  })  : _customOnMessageStream = onMessageStream,
        _customOnMessageOpenedAppStream = onMessageOpenedAppStream,
        _customGetInitialMessage = getInitialMessageFn;

  /// Whether message listeners have been registered.
  bool get isInitialized => _isInitialized;

  /// Whether the initial message from a terminated state has already been processed.
  bool get initialMessageHandled => _initialMessageHandled;

  /// Broadcast stream of incoming-call events.
  Stream<IncomingCallEvent> get incomingCallStream => _incomingCallController.stream;

  /// Broadcast stream of call cancellation IDs.
  Stream<String> get cancelCallStream => _cancelCallController.stream;

  /// Sets or updates the active incoming-call callback.
  ///
  /// Flushes any pending events that arrived before the callback was registered.
  void setCallback(void Function(IncomingCallEvent event)? callback) {
    _onIncomingCallCallback = callback;
    if (callback != null) {
      flushPendingEvents(callback);
    }
  }

  /// Sets or updates the active call cancellation callback.
  void setCancelCallback(void Function(String callId)? callback) {
    _onCallCancelledCallback = callback;
  }

  /// Flushes any queued incoming-call events that arrived before callback registration.
  void flushPendingEvents(void Function(IncomingCallEvent event) callback) {
    if (_pendingEvents.isEmpty) return;
    final buffered = List<IncomingCallEvent>.from(_pendingEvents);
    _pendingEvents.clear();
    for (final event in buffered) {
      callback(event);
    }
  }

  /// Initializes message listeners and checks for terminated app launch messages.
  ///
  /// Prevents registering duplicate listeners if called multiple times.
  Future<void> initialize({
    void Function(IncomingCallEvent event)? onIncomingCall,
    void Function(String callId)? onCallCancelled,
  }) async {
    if (onIncomingCall != null) {
      _onIncomingCallCallback = onIncomingCall;
    }
    if (onCallCancelled != null) {
      _onCallCancelledCallback = onCallCancelled;
    }

    if (_isInitialized) {
      log('View360Call: FCMMessageHandlerService already initialized, skipping duplicate listener registration.');
      return;
    }
    _isInitialized = true;

    // 1. Foreground message listener
    final onMessageStream =
        _customOnMessageStream ?? FirebaseMessaging.onMessage;
    _onMessageSubscription = onMessageStream.listen(
      _handleRemoteMessage,
      onError: (error, stackTrace) {
        log('View360Call: FCM onMessage error: $error', error: error, stackTrace: stackTrace);
      },
    );

    // 2. Background notification tap listener (app was in background)
    final onMessageOpenedAppStream =
        _customOnMessageOpenedAppStream ?? FirebaseMessaging.onMessageOpenedApp;
    _onMessageOpenedAppSubscription = onMessageOpenedAppStream.listen(
      _handleRemoteMessage,
      onError: (error, stackTrace) {
        log('View360Call: FCM onMessageOpenedApp error: $error', error: error, stackTrace: stackTrace);
      },
    );

    // 3. Terminated app launch handling (app opened by tapping notification)
    await _checkInitialMessage();
  }

  Future<void> _checkInitialMessage() async {
    if (_initialMessageHandled) return;

    try {
      final getInitial = _customGetInitialMessage ??
          FirebaseMessaging.instance.getInitialMessage;
      final initialMessage = await getInitial();

      if (initialMessage != null) {
        // Prevent processing the exact same initial message multiple times
        final messageId = initialMessage.messageId;
        if (_initialMessageHandled ||
            (messageId != null && messageId == _handledInitialMessageId)) {
          log('View360Call: Initial message already processed ($messageId)');
          return;
        }

        _initialMessageHandled = true;
        _handledInitialMessageId = messageId;
        _handleRemoteMessage(initialMessage);
      }
    } catch (error, stackTrace) {
      log(
        'View360Call: Error checking getInitialMessage: $error',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Processes an incoming [RemoteMessage].
  ///
  /// Validates whether it is an incoming-call or call cancellation notification.
  /// Unrelated messages are ignored.
  void _handleRemoteMessage(RemoteMessage message) {
    final data = message.data;

    // 1. Handle call cancellation
    if (IncomingCallParser.isCancelCall(data)) {
      final callId = IncomingCallParser.parseCancelCallId(data);
      if (callId != null) {
        log('View360Call: Remote call cancellation received for $callId');
        CallNotificationService.endCall(callId);
        _deliverCancelEvent(callId);
      }
      return;
    }

    // 2. Validate incoming call
    if (!IncomingCallParser.isIncomingCall(data)) {
      // Ignore unrelated notifications
      return;
    }

    try {
      final event = IncomingCallParser.parse(data);
      // Trigger notification if not already displayed
      CallNotificationService.showIncomingCall(event);
      _deliverEvent(event);
    } catch (error, stackTrace) {
      log(
        'View360Call: Failed to parse incoming-call payload: $error',
        error: error,
        stackTrace: stackTrace,
      );
      if (!_incomingCallController.isClosed) {
        _incomingCallController.addError(error, stackTrace);
      }
    }
  }

  void _deliverEvent(IncomingCallEvent event) {
    if (!_incomingCallController.isClosed) {
      _incomingCallController.add(event);
    }

    if (_onIncomingCallCallback != null) {
      _onIncomingCallCallback!(event);
    } else {
      _pendingEvents.add(event);
    }
  }

  void _deliverCancelEvent(String callId) {
    if (!_cancelCallController.isClosed) {
      _cancelCallController.add(callId);
    }

    if (_onCallCancelledCallback != null) {
      _onCallCancelledCallback!(callId);
    }
  }

  /// Disposes message subscriptions and streams.
  void dispose() {
    _onMessageSubscription?.cancel();
    _onMessageSubscription = null;
    _onMessageOpenedAppSubscription?.cancel();
    _onMessageOpenedAppSubscription = null;
    _incomingCallController.close();
    _cancelCallController.close();
    _pendingEvents.clear();
    _onIncomingCallCallback = null;
    _onCallCancelledCallback = null;
    _isInitialized = false;
  }
}

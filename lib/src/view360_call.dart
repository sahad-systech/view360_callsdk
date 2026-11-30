import 'dart:developer';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'controllers/view360_call_controller.dart';
import 'core/view360_call_config.dart';
import 'models/call_action_event.dart';
import 'models/incoming_call_event.dart';
import 'services/call_notification_service.dart';
import 'services/fcm_message_handler.dart';
import 'services/fcm_service.dart';
import 'services/incoming_call_parser.dart';

@pragma('vm:entry-point')
class View360Call {
  late final View360CallController controller;
  final FCMService _fcmService;
  final FCMMessageHandlerService _fcmMessageHandler;
  final View360CallConfig config;
  bool _isInitialized = false;

  void Function(IncomingCallEvent event)? _onIncomingCall;

  /// Callback when a user accepts an incoming call notification.
  void Function(CallActionEvent action)? onCallAccepted;

  /// Callback when a user declines/rejects an incoming call notification.
  void Function(CallActionEvent action)? onCallRejected;

  /// Callback when an incoming call notification times out without an answer.
  void Function(CallActionEvent action)? onCallTimeout;

  /// Callback when an incoming call notification ends.
  void Function(CallActionEvent action)? onCallEnded;

  /// Callback when a remote cancellation message is received.
  void Function(String callId)? onCallCancelled;

  /// Callback for any user interaction with the CallKit notification.
  void Function(CallActionEvent action)? onCallAction;

  /// Optional static callback invoked in the background isolate when an incoming-call arrives.
  ///
  /// Since background isolates do not share memory with the main isolate, this callback
  /// can be registered by the host application in `main()` before `runApp`.
  static Future<void> Function(IncomingCallEvent event)? onBackgroundIncomingCall;

  View360Call({
    required this.config,
    FCMService? fcmService,
    FCMMessageHandlerService? fcmMessageHandler,
  })  : _fcmService = fcmService ??
            FCMService(
              baseUrl: config.apiBaseUrl ?? _deriveHttpBaseUrl(config.serverUrl),
              userId: config.userId,
              deviceId: config.deviceId,
              deviceType: config.deviceType,
            ),
        _fcmMessageHandler = fcmMessageHandler ?? FCMMessageHandlerService() {
    controller = View360CallController(config: config);
  }

  /// The underlying FCM service used for token retrieval and backend registration.
  FCMService get fcmService => _fcmService;

  /// The cached FCM device token, available after [initialize] is called.
  String? get fcmToken => _fcmService.fcmToken;

  /// Whether the SDK instance has completed initialization.
  bool get isInitialized => _isInitialized;

  /// Callback for incoming-call events.
  void Function(IncomingCallEvent event)? get onIncomingCall => _onIncomingCall;

  set onIncomingCall(void Function(IncomingCallEvent event)? callback) {
    _onIncomingCall = callback;
    _fcmMessageHandler.setCallback(callback);
  }

  /// Stream of incoming-call events.
  Stream<IncomingCallEvent> get incomingCallStream =>
      _fcmMessageHandler.incomingCallStream;

  /// Alias stream of incoming-call events following SDK naming conventions.
  Stream<IncomingCallEvent> get onIncomingCallStream => incomingCallStream;

  /// Stream of call cancellation IDs.
  Stream<String> get cancelCallStream => _fcmMessageHandler.cancelCallStream;

  /// Stream of user and system call actions (accept, decline, timeout, ended).
  Stream<CallActionEvent> get callActionStream =>
      CallNotificationService.actionStream;

  /// Requests required notification and microphone permissions.
  ///
  /// On Android 13+ (API 33+), requests `POST_NOTIFICATIONS`.
  Future<bool> requestPermissions({bool includeMicrophone = true}) {
    return CallNotificationService.requestPermissions(
      includeMicrophone: includeMicrophone,
    );
  }

  /// Initializes the SDK instance.
  ///
  /// - Requests required notification and microphone permissions.
  /// - Retrieves the FCM device token.
  /// - Registers the FCM token with the backend server via `POST /api/users/fcm-token`
  ///   if `userId` and `baseUrl` (or `config.apiBaseUrl`) are provided.
  /// - Sets up foreground FCM message listeners (`FirebaseMessaging.onMessage`).
  /// - Sets up background notification tap listeners (`FirebaseMessaging.onMessageOpenedApp`).
  /// - Checks for terminated app launch messages (`FirebaseMessaging.getInitialMessage`).
  /// - Subscribes to native incoming-call notification actions (Accept, Decline, Timeout).
  ///
  /// The host application MUST initialize Firebase before calling this method.
  Future<void> initialize({
    String? vapidKey,
    String? userId,
    String? baseUrl,
    String? deviceId,
    String? deviceType,
    bool requestPermissionsOnInit = true,
  }) async {
    if (_isInitialized) return;

    if (requestPermissionsOnInit) {
      await requestPermissions();
    }

    try {
      final effectiveUserId = userId ?? config.userId;
      final effectiveBaseUrl =
          baseUrl ?? config.apiBaseUrl ?? _deriveHttpBaseUrl(config.serverUrl);

      await _fcmService.initialize(
        vapidKey: vapidKey,
        userId: effectiveUserId,
        baseUrl: effectiveBaseUrl,
        deviceId: deviceId ?? config.deviceId,
        deviceType: deviceType ?? config.deviceType,
      );
    } catch (e, stackTrace) {
      log(
        'View360Call FCM token retrieval failed: $e',
        error: e,
        stackTrace: stackTrace,
      );
    }

    _fcmMessageHandler.setCancelCallback((callId) {
      onCallCancelled?.call(callId);
    });

    await _fcmMessageHandler.initialize(
      onIncomingCall: _onIncomingCall,
      onCallCancelled: onCallCancelled,
    );

    // Initialize native CallKit / notification action listeners
    CallNotificationService.initializeActionListeners(
      onAction: (CallActionEvent action) async {
        log('View360Call CallAction received: ${action.actionType} for call ${action.callId}');
        onCallAction?.call(action);

        switch (action.actionType) {
          case CallActionType.accept:
            onCallAccepted?.call(action);
            if (config.autoConnectOnAccept && action.roomName != null) {
              await connect(
                roomName: action.roomName!,
                participantName: config.userId ?? 'Guest',
              );
            }
            break;
          case CallActionType.decline:
            onCallRejected?.call(action);
            break;
          case CallActionType.timeout:
            onCallTimeout?.call(action);
            break;
          case CallActionType.ended:
            onCallEnded?.call(action);
            break;
          case CallActionType.custom:
            break;
        }
      },
    );

    _isInitialized = true;
  }

  /// Helper to derive an HTTP base URL from a LiveKit WebSocket server URL.
  static String? _deriveHttpBaseUrl(String serverUrl) {
    var url = serverUrl.trim();
    if (url.isEmpty) return null;
    if (url.startsWith('wss://')) {
      url = 'https://${url.substring(6)}';
    } else if (url.startsWith('ws://')) {
      url = 'http://${url.substring(5)}';
    }
    return url.replaceAll(RegExp(r'/+$'), '');
  }

  /// Convenience helper to register the background message handler in the host app's `main()`:
  ///
  /// ```dart
  /// void main() async {
  ///   WidgetsFlutterBinding.ensureInitialized();
  ///   await Firebase.initializeApp();
  ///   await View360Call.initializeBackgroundHandler();
  ///   runApp(const MyApp());
  /// }
  /// ```
  static Future<void> initializeBackgroundHandler() async {
    FirebaseMessaging.onBackgroundMessage(View360Call.backgroundMessageHandler);
  }

  /// Public top-level static background message handler for FlutterFire.
  ///
  /// Requirements & Behavior:
  /// - Annotated with `@pragma('vm:entry-point')` for Flutter background execution.
  /// - Initializes Firebase in the background isolate if not already initialized.
  /// - Handles remote call cancellation (`type == 'cancel_call'`).
  /// - Displays full-screen incoming-call notifications on Android / CallKit on iOS.
  /// - Keeps background work short, efficient, and reliable.
  @pragma('vm:entry-point')
  static Future<void> backgroundMessageHandler(RemoteMessage message) async {
    // 1. Initialize Firebase in the background isolate if necessary.
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
    } catch (e) {
      log('View360Call backgroundMessageHandler: Firebase initialization: $e');
    }

    // 2. Handle call cancellation
    if (IncomingCallParser.isCancelCall(message.data)) {
      final callId = IncomingCallParser.parseCancelCallId(message.data);
      if (callId != null) {
        log('View360Call backgroundMessageHandler: call cancelled for $callId');
        await CallNotificationService.endCall(callId);
      }
      return;
    }

    // 3. Filter unrelated notifications
    if (!IncomingCallParser.isIncomingCall(message.data)) {
      log('View360Call backgroundMessageHandler: ignoring non-incoming-call message');
      return;
    }

    // 4. Parse and validate incoming-call payload
    try {
      final event = IncomingCallParser.parse(message.data);
      log('View360Call background incoming call received: ${event.callId} for room ${event.roomName}');

      // 5. Display native incoming-call notification and full-screen UI
      await CallNotificationService.showIncomingCall(event);

      if (onBackgroundIncomingCall != null) {
        await onBackgroundIncomingCall!(event);
      }
    } catch (e, stackTrace) {
      log(
        'View360Call backgroundMessageHandler: Failed to parse incoming call payload: $e',
        error: e,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// Accepts an incoming call: dismisses the call notification and connects to LiveKit.
  Future<void> acceptCall(IncomingCallEvent event) async {
    await CallNotificationService.endCall(event.callId);
    await connect(
      roomName: event.roomName,
      participantName: config.userId ?? 'Guest',
    );
  }

  /// Rejects/declines an incoming call and dismisses the notification.
  Future<void> rejectCall(IncomingCallEvent event) async {
    await CallNotificationService.endCall(event.callId);
  }

  /// Cancels an active call notification by [callId].
  Future<void> cancelCall(String callId) async {
    await CallNotificationService.endCall(callId);
  }

  /// Connects to a LiveKit call room.
  Future<void> connect({
    required String roomName,
    required String participantName,
  }) {
    return controller.connect(
      roomName: roomName,
      participantName: participantName,
    );
  }

  Future<void> mute() => controller.mute();

  Future<void> unmute() => controller.unmute();

  Future<void> setSpeakerOn(bool enabled) => controller.setSpeakerOn(enabled);

  Future<void> toggleSpeaker() => controller.toggleSpeaker();

  Future<void> disconnect() => controller.disconnect();

  void dispose() {
    _fcmService.dispose();
    _fcmMessageHandler.dispose();
    controller.dispose();
    CallNotificationService.dispose();
  }
}

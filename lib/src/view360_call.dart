import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';

import 'controllers/view360_call_controller.dart';
import 'core/view360_call_config.dart';
import 'models/call_action_event.dart';
import 'models/call_initiation_response.dart';
import 'models/incoming_call_event.dart';
import 'models/livekit_token_response.dart';
import 'models/user_registration_response.dart';
import 'services/call_notification_service.dart';
import 'services/call_service.dart';
import 'services/fcm_message_handler.dart';
import 'services/fcm_service.dart';
import 'services/incoming_call_parser.dart';
import 'services/livekit_service.dart';
import 'services/user_service.dart';
import 'services/user_storage.dart';

@pragma('vm:entry-point')
class View360Call {
  late final View360CallController controller;
  final FCMService _fcmService;
  final FCMMessageHandlerService _fcmMessageHandler;
  final UserService _userService;
  final LiveKitService _liveKitService;
  late final CallService _callService;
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
  static Future<void> Function(IncomingCallEvent event)?
  onBackgroundIncomingCall;

  View360Call({
    required this.config,
    FCMService? fcmService,
    FCMMessageHandlerService? fcmMessageHandler,
    UserService? userService,
    UserStorage? userStorage,
    LiveKitService? liveKitService,
    CallService? callService,
  }) : _fcmMessageHandler = fcmMessageHandler ?? FCMMessageHandlerService(),
       _userService =
           userService ??
           UserService(
             storage: userStorage,
             baseUrl:
                 config.apiBaseUrl ??
                 LiveKitService.deriveHttpBaseUrl(config.serverUrl),
             initialUserId: config.userId,
           ),
       _fcmService =
           fcmService ??
           FCMService(
             userStorage: userStorage ?? userService?.storage,
             baseUrl:
                 config.apiBaseUrl ??
                 LiveKitService.deriveHttpBaseUrl(config.serverUrl),
             userId: config.userId,
             deviceId: config.deviceId,
             deviceType: config.deviceType,
           ),
       _liveKitService =
           liveKitService ??
           LiveKitService(
             baseUrl:
                 config.apiBaseUrl ??
                 LiveKitService.deriveHttpBaseUrl(config.serverUrl),
           ) {
    _callService =
        callService ??
        CallService(
          liveKitService: _liveKitService,
          baseUrl:
              config.apiBaseUrl ??
              LiveKitService.deriveHttpBaseUrl(config.serverUrl),
        );
    controller = View360CallController(
      config: config,
      liveKitService: _liveKitService,
    );
  }

  /// The underlying user service used for user registration and user ID storage.
  UserService get userService => _userService;

  /// The active or stored user identifier.
  String? get userId =>
      _userService.userId ?? _fcmService.userId ?? config.userId;

  /// The underlying FCM service used for token retrieval and backend registration.
  FCMService get fcmService => _fcmService;

  /// The underlying LiveKit service used for token generation and room calling.
  LiveKitService get liveKitService => _liveKitService;

  /// The underlying call service used for initiating calls via `POST /api/calls/initiate`.
  CallService get callService => _callService;

  /// The most recent LiveKit token response generated via [genLiveKitToken] or [initialize].
  LiveKitTokenResponse? get liveKitTokenResponse =>
      _liveKitService.lastTokenResponse;

  /// The cached LiveKit JWT token, if generated.
  String? get liveKitToken => _liveKitService.cachedToken;

  /// The active LiveKit WebSocket server URL from [liveKitTokenResponse] or [config].
  String? get liveKitServerUrl =>
      _liveKitService.cachedServerUrl ??
      (config.serverUrl.isNotEmpty ? config.serverUrl : null);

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
  /// - Automatically registers the user via `POST /api/users/register` and stores
  ///   the returned user ID if user registration details are provided via parameters
  ///   or [config].
  /// - Retrieves the FCM device token.
  /// - Registers the FCM token with the backend server via `POST /api/users/fcm-token`
  ///   using the stored or configured user ID.
  /// - Automatically generates a LiveKit token via `POST /token` if [roomName]
  ///   (or `config.roomName`) and participant details are provided.
  /// - Sets up foreground FCM message listeners (`FirebaseMessaging.onMessage`).
  /// - Sets up background notification tap listeners (`FirebaseMessaging.onMessageOpenedApp`).
  /// - Checks for terminated app launch messages (`FirebaseMessaging.getInitialMessage`).
  /// - Subscribes to native incoming-call notification actions (Accept, Decline, Timeout).
  ///
  /// The host application MUST initialize Firebase before calling this method.
  Future<void> initialize({
    String? vapidKey,
    String? userId,
    String? userName,
    String? name,
    String? userEmail,
    String? email,
    String? baseUrl,
    String? deviceId,
    String? deviceType,
    String? roomName,
    String? participantName,
    bool registerUserOnInit = true,
    bool generateTokenOnInit = true,
    bool requestPermissionsOnInit = true,
  }) async {
    if (_isInitialized) return;

    if (requestPermissionsOnInit) {
      await requestPermissions();
    }

    final effectiveBaseUrl =
        baseUrl ??
        config.apiBaseUrl ??
        LiveKitService.deriveHttpBaseUrl(config.serverUrl);
    final effectiveName = userName ?? name ?? config.userName;
    final effectiveEmail = userEmail ?? email ?? config.userEmail;
    String? effectiveUserId = userId ?? _userService.userId ?? config.userId;

    try {
      // 1. If name & email are provided, call user registration API and store ID
      if (registerUserOnInit &&
          effectiveName != null &&
          effectiveName.isNotEmpty &&
          effectiveEmail != null &&
          effectiveEmail.isNotEmpty &&
          effectiveBaseUrl != null) {
        try {
          final regResponse = await _userService.registerUser(
            name: effectiveName,
            email: effectiveEmail,
            baseUrl: effectiveBaseUrl,
            storeUserId: true,
          );
          if (regResponse.hasUsableUser) {
            debugPrint(
              'View360Call init: User resolved successfully (${regResponse.isAlreadyRegistered ? "existing" : "new"}). Stored ID: ${regResponse.data!.id}',
            );
          }
        } catch (e, stackTrace) {
          debugPrint(
            'View360Call init: User registration failed: $e\n$stackTrace',
          );
        }
      }

      // 2. Resolve effective user ID (from parameter, registered user, config, or stored ID)
      effectiveUserId =
          userId ??
          _userService.userId ??
          config.userId ??
          await _userService.loadStoredUserId();

      if (effectiveUserId != null) {
        _userService.setConfig(userId: effectiveUserId);
        _fcmService.setConfig(userId: effectiveUserId);
      }

      // 3. Initialize FCM and register token with backend server
      await _fcmService.initialize(
        vapidKey: vapidKey,
        userId: effectiveUserId,
        baseUrl: effectiveBaseUrl,
        deviceId: deviceId ?? config.deviceId,
        deviceType: deviceType ?? config.deviceType,
      );
    } catch (e, stackTrace) {
      debugPrint(
        'View360Call FCM token retrieval failed: $e\n$stackTrace',
      );
    }

    // 4. Generate LiveKit token via POST /token if room & participant are provided
    if (effectiveBaseUrl != null && effectiveBaseUrl.isNotEmpty) {
      _liveKitService.setConfig(baseUrl: effectiveBaseUrl);
      _callService.setConfig(baseUrl: effectiveBaseUrl);
    }

    final effectiveRoomName = roomName ?? config.roomName;
    final effectiveParticipantName =
        participantName ??
        config.participantName ??
        effectiveName ??
        effectiveUserId;

    if (generateTokenOnInit &&
        config.generateTokenOnInit &&
        effectiveRoomName != null &&
        effectiveRoomName.isNotEmpty &&
        effectiveParticipantName != null &&
        effectiveParticipantName.isNotEmpty &&
        effectiveBaseUrl != null &&
        effectiveBaseUrl.isNotEmpty) {
      try {
        final tokenResponse = await _liveKitService.genLiveKitToken(
          roomName: effectiveRoomName,
          participantName: effectiveParticipantName,
          baseUrl: effectiveBaseUrl,
        );
        debugPrint(
          'View360Call init: LiveKit token generated for room "${tokenResponse.roomName}" and participant "${tokenResponse.participantName}".',
        );
      } catch (e, stackTrace) {
        debugPrint(
          'View360Call init: LiveKit token generation failed: $e\n$stackTrace',
        );
      }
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
        debugPrint(
          'View360Call CallAction received: ${action.actionType} for call ${action.callId}',
        );
        onCallAction?.call(action);

        switch (action.actionType) {
          case CallActionType.accept:
            onCallAccepted?.call(action);
            if (config.autoConnectOnAccept && action.roomName != null) {
              await connect(
                roomName: action.roomName!,
                participantName:
                    config.participantName ??
                    config.userName ??
                    this.userId ??
                    'Guest',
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
      debugPrint(
        'View360Call backgroundMessageHandler: Firebase initialization: $e',
      );
    }

    // 2. Handle call cancellation
    if (IncomingCallParser.isCancelCall(message.data)) {
      final callId = IncomingCallParser.parseCancelCallId(message.data);
      if (callId != null) {
        debugPrint(
          'View360Call backgroundMessageHandler: call cancelled for $callId',
        );
        await CallNotificationService.endCall(callId);
      }
      return;
    }

    // 3. Filter unrelated notifications
    if (!IncomingCallParser.isIncomingCall(message.data)) {
      debugPrint(
        'View360Call backgroundMessageHandler: ignoring non-incoming-call message',
      );
      return;
    }

    // 4. Parse and validate incoming-call payload
    try {
      final event = IncomingCallParser.parse(message.data);
      debugPrint(
        'View360Call background incoming call received: ${event.callId} for room ${event.roomName}',
      );

      // 5. Display native incoming-call notification and full-screen UI
      await CallNotificationService.showIncomingCall(event);

      if (onBackgroundIncomingCall != null) {
        await onBackgroundIncomingCall!(event);
      }
    } catch (e, stackTrace) {
      debugPrint(
        'View360Call backgroundMessageHandler: Failed to parse incoming call payload: $e\n$stackTrace',
      );
      rethrow;
    }
  }

  /// Accepts an incoming call: dismisses the call notification and connects to LiveKit.
  Future<void> acceptCall(IncomingCallEvent event) async {
    await CallNotificationService.endCall(event.callId);
    await connect(
      roomName: event.roomName,
      participantName:
          config.participantName ?? config.userName ?? userId ?? 'Guest',
    );
  }

  /// Rejects/declines an incoming call and dismisses the notification.
  Future<void> rejectCall(IncomingCallEvent event) async {
    await CallNotificationService.endCall(event.callId);
  }

  /// Generates a LiveKit room token via `POST /token`.
  Future<LiveKitTokenResponse> genLiveKitToken({
    required String roomName,
    required String participantName,
    String? baseUrl,
  }) {
    final effectiveBaseUrl =
        baseUrl ??
        config.apiBaseUrl ??
        LiveKitService.deriveHttpBaseUrl(config.serverUrl);

    return _liveKitService.genLiveKitToken(
      roomName: roomName,
      participantName: participantName,
      baseUrl: effectiveBaseUrl,
    );
  }

  /// Registers a user via `POST /api/users/register`, stores the returned user ID,
  /// and updates the active SDK user session.
  ///
  /// If [autoRegisterFCMToken] is true and an FCM device token is available,
  /// the token is automatically registered to `/api/users/fcm-token` for this user ID.
  Future<UserRegistrationResponse> registerUser({
    required String name,
    required String email,
    String? baseUrl,
    bool storeUserId = true,
    bool autoRegisterFCMToken = true,
    bool throwOnError = false,
  }) async {
    final effectiveBaseUrl =
        baseUrl ??
        config.apiBaseUrl ??
        LiveKitService.deriveHttpBaseUrl(config.serverUrl);

    final response = await _userService.registerUser(
      name: name,
      email: email,
      baseUrl: effectiveBaseUrl,
      storeUserId: storeUserId,
      throwOnError: throwOnError,
    );

    if (response.hasUsableUser) {
      final newUserId = response.data!.id.trim();
      _fcmService.setConfig(userId: newUserId);

      if (autoRegisterFCMToken &&
          fcmToken != null &&
          effectiveBaseUrl != null) {
        await _fcmService.registerTokenToServer(
          fcmToken: fcmToken!,
          baseUrl: effectiveBaseUrl,
        );
      }
    }

    return response;
  }

  /// Initiates an outgoing call to [receiverId] via `POST /api/calls/initiate`.
  ///
  /// Uses [bearerToken] if supplied, otherwise reuses [liveKitToken] or generates
  /// a new LiveKit token via `POST /token` (`LiveKitService.buildTokenUri`).
  Future<CallInitiationResponse> initiateCall({
    required String receiverId,
    String? bearerToken,
    String? baseUrl,
    String? roomName,
    String? participantName,
    bool forceRefreshToken = false,
    bool throwOnError = false,
  }) {
    final effectiveBaseUrl =
        baseUrl ??
        config.apiBaseUrl ??
        LiveKitService.deriveHttpBaseUrl(config.serverUrl);
    final effectiveRoomName = roomName ?? config.roomName;
    final effectiveParticipantName =
        participantName ??
        config.participantName ??
        userId ??
        config.userName;

    return _callService.initiateCall(
      receiverId: receiverId,
      bearerToken: bearerToken,
      baseUrl: effectiveBaseUrl,
      roomName: effectiveRoomName,
      participantName: effectiveParticipantName,
      forceRefreshToken: forceRefreshToken,
      throwOnError: throwOnError,
    );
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
    _userService.dispose();
    _fcmService.dispose();
    _fcmMessageHandler.dispose();
    _callService.dispose();
    _liveKitService.dispose();
    controller.dispose();
    CallNotificationService.dispose();
  }
}

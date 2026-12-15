import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'controllers/view360_call_controller.dart';
import 'core/view360_call_config.dart';
import 'core/view360_call_state.dart';
import 'core/view360_logger.dart';
import 'models/call_accept_response.dart';
import 'models/call_action_event.dart';
import 'models/call_end_response.dart';
import 'models/call_initiation_response.dart';
import 'models/call_status_response.dart';
import 'models/incoming_call_event.dart';
import 'models/initiated_call.dart';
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
  Future<void>? _initFuture;

  /// In-flight accept requests by call ID, so the native-UI auto-accept and a
  /// host-initiated [acceptCall] for the same call share one request/connect.
  final Map<String, Future<CallAcceptResponse>> _pendingAccepts = {};

  /// Call IDs already accepted through this instance (prevents a replayed
  /// cold-start accept from hitting `/api/calls/accept` twice).
  final Set<String> _acceptedCallIds = {};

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
    required View360CallConfig config,
    FCMService? fcmService,
    FCMMessageHandlerService? fcmMessageHandler,
    UserService? userService,
    UserStorage? userStorage,
    LiveKitService? liveKitService,
    CallService? callService,
  }) : this._(
         config: config,
         // One storage instance shared by every service, so the user ID cannot
         // diverge between them (e.g. after logout).
         storage:
             userStorage ??
             userService?.storage ??
             fcmService?.userStorage ??
             UserStorage(initialUserId: config.userId),
         baseUrl:
             config.apiBaseUrl ??
             LiveKitService.deriveHttpBaseUrl(config.serverUrl),
         fcmService: fcmService,
         fcmMessageHandler: fcmMessageHandler,
         userService: userService,
         liveKitService: liveKitService,
         callService: callService,
       );

  View360Call._({
    required this.config,
    required UserStorage storage,
    required String? baseUrl,
    FCMService? fcmService,
    FCMMessageHandlerService? fcmMessageHandler,
    UserService? userService,
    LiveKitService? liveKitService,
    CallService? callService,
  }) : _fcmMessageHandler = fcmMessageHandler ?? FCMMessageHandlerService(),
       _userService =
           userService ??
           UserService(
             storage: storage,
             baseUrl: baseUrl,
             initialUserId: config.userId,
           ),
       _fcmService =
           fcmService ??
           FCMService(
             userStorage: storage,
             baseUrl: baseUrl,
             userId: config.userId,
             deviceId: config.deviceId,
             deviceType: config.deviceType,
           ),
       _liveKitService = liveKitService ?? LiveKitService(baseUrl: baseUrl) {
    _callService =
        callService ??
        CallService(
          liveKitService: _liveKitService,
          userStorage: storage,
          baseUrl: baseUrl,
          userId: config.userId,
          authTokenProvider: config.authTokenProvider,
        );
    if (_callService.userId == null && config.userId != null) {
      _callService.setConfig(userId: config.userId);
    }
    if (config.authTokenProvider != null) {
      _callService.setConfig(authTokenProvider: config.authTokenProvider);
    }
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

  /// The underlying call service used for call lifecycle APIs (`/api/calls/*`).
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
  /// - Replays calls already accepted on the native UI before the app started
  ///   (app launched from a terminated state by tapping Accept).
  ///
  /// Safe to call more than once: concurrent and repeated calls share one run.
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
  }) {
    if (_isInitialized) return Future.value();
    return _initFuture ??=
        _initialize(
          vapidKey: vapidKey,
          userId: userId,
          userName: userName,
          name: name,
          userEmail: userEmail,
          email: email,
          baseUrl: baseUrl,
          deviceId: deviceId,
          deviceType: deviceType,
          roomName: roomName,
          participantName: participantName,
          registerUserOnInit: registerUserOnInit,
          generateTokenOnInit: generateTokenOnInit,
          requestPermissionsOnInit: requestPermissionsOnInit,
        ).catchError((Object error, StackTrace stackTrace) {
          // Allow a retry after an unexpected failure.
          _initFuture = null;
          return Future<void>.error(error, stackTrace);
        });
  }

  Future<void> _initialize({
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
    required bool registerUserOnInit,
    required bool generateTokenOnInit,
    required bool requestPermissionsOnInit,
  }) async {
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

    if (effectiveBaseUrl != null && effectiveBaseUrl.isNotEmpty) {
      _userService.setConfig(baseUrl: effectiveBaseUrl);
      _liveKitService.setConfig(baseUrl: effectiveBaseUrl);
      _callService.setConfig(baseUrl: effectiveBaseUrl);
    }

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
            View360Logger.debug(
              'View360Call init: User resolved successfully (${regResponse.isAlreadyRegistered ? "existing" : "new"}). Stored ID: ${regResponse.data!.id}',
            );
          }
        } catch (e, stackTrace) {
          View360Logger.debug(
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
        _callService.setConfig(userId: effectiveUserId);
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
      View360Logger.debug(
        'View360Call FCM token retrieval failed: $e\n$stackTrace',
      );
    }

    // 4. Generate LiveKit token via POST /token if room & participant are provided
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
        View360Logger.debug(
          'View360Call init: LiveKit token generated for room "${tokenResponse.roomName}" and participant "${tokenResponse.participantName}".',
        );
      } catch (e, stackTrace) {
        View360Logger.debug(
          'View360Call init: LiveKit token generation failed: $e\n$stackTrace',
        );
      }
    }

    _fcmMessageHandler.setCancelCallback((callId) {
      _acceptedCallIds.remove(callId);
      onCallCancelled?.call(callId);
    });

    await _fcmMessageHandler.initialize(onIncomingCall: _onIncomingCall);

    // Initialize native CallKit / notification action listeners
    CallNotificationService.initializeActionListeners(
      onAction: _handleCallAction,
    );

    _isInitialized = true;

    // 5. Replay accepts that happened on the native UI before any Dart
    // listener existed (app launched from a terminated state via Accept).
    final acceptedBeforeLaunch =
        await CallNotificationService.getAcceptedActiveCalls();
    for (final action in acceptedBeforeLaunch) {
      View360Logger.debug(
        'View360Call init: replaying accept for call ${action.callId} accepted before launch',
      );
      await _handleCallAction(action);
    }
  }

  Future<void> _handleCallAction(CallActionEvent action) async {
    View360Logger.debug(
      'View360Call CallAction received: ${action.actionType} for call ${action.callId}',
    );
    onCallAction?.call(action);

    try {
      switch (action.actionType) {
        case CallActionType.accept:
          onCallAccepted?.call(action);
          if (config.autoConnectOnAccept &&
              !_acceptedCallIds.contains(action.callId)) {
            await acceptCallById(
              callId: action.callId,
              fallbackRoomName: action.roomName,
              connectToRoom: true,
            );
          }
          break;
        case CallActionType.decline:
          onCallRejected?.call(action);
          if (config.autoRejectOnDecline) {
            await rejectCallById(
              callId: action.callId,
              dismissNotification: false,
            );
          }
          break;
        case CallActionType.timeout:
          onCallTimeout?.call(action);
          break;
        case CallActionType.ended:
          // Programmatic dismissals are suppressed upstream, so an `ended`
          // event for an accepted call is a hang-up from the native UI
          // (e.g. the CallKit end button): end it on the server and leave the room.
          final wasAccepted = _acceptedCallIds.remove(action.callId);
          onCallEnded?.call(action);
          if (wasAccepted) {
            await endCall(callId: action.callId, dismissNotification: false);
          }
          break;
        case CallActionType.custom:
          break;
      }
    } catch (e, stackTrace) {
      View360Logger.debug(
        'View360Call: automatic handling of ${action.actionType} for ${action.callId} failed: $e\n$stackTrace',
      );
    }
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
      View360Logger.debug(
        'View360Call backgroundMessageHandler: Firebase initialization: $e',
      );
    }

    // 2. Handle call cancellation
    if (IncomingCallParser.isCancelCall(message.data)) {
      final callId = IncomingCallParser.parseCancelCallId(message.data);
      if (callId != null) {
        View360Logger.debug(
          'View360Call backgroundMessageHandler: call cancelled for $callId',
        );
        await CallNotificationService.endCall(callId);
      }
      return;
    }

    // 3. Filter unrelated notifications
    if (!IncomingCallParser.isIncomingCall(message.data)) {
      View360Logger.debug(
        'View360Call backgroundMessageHandler: ignoring non-incoming-call message',
      );
      return;
    }

    // 4. Parse and validate incoming-call payload
    try {
      final event = IncomingCallParser.parse(message.data);
      View360Logger.debug(
        'View360Call background incoming call received: ${event.callId} for room ${event.roomName}',
      );

      // 5. Display native incoming-call notification and full-screen UI
      await CallNotificationService.showIncomingCall(event);

      if (onBackgroundIncomingCall != null) {
        await onBackgroundIncomingCall!(event);
      }
    } catch (e, stackTrace) {
      View360Logger.debug(
        'View360Call backgroundMessageHandler: Failed to parse incoming call payload: $e\n$stackTrace',
      );
      rethrow;
    }
  }

  /// Accepts an incoming call via `POST /api/calls/accept`, updates the native
  /// call UI, and optionally connects to the returned LiveKit room.
  Future<CallAcceptResponse> acceptCall(
    IncomingCallEvent event, {
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool connectToRoom = true,
    bool dismissNotification = true,
    bool throwOnError = false,
  }) {
    return acceptCallById(
      callId: event.callId,
      fallbackRoomName: event.roomName,
      bearerToken: bearerToken,
      userId: userId,
      baseUrl: baseUrl,
      connectToRoom: connectToRoom,
      dismissNotification: dismissNotification,
      throwOnError: throwOnError,
    );
  }

  /// Accepts a ringing call by [callId] via `POST /api/calls/accept`.
  ///
  /// If the call was answered on the native UI, the native call is marked
  /// connected (keeping the iOS CallKit audio session alive); otherwise the
  /// ringing UI is dismissed. Concurrent calls for the same [callId] share one
  /// request.
  ///
  /// [fallbackRoomName] is used when the server response has no room name, and
  /// to connect locally when no API base URL is configured.
  Future<CallAcceptResponse> acceptCallById({
    required String callId,
    String? fallbackRoomName,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool connectToRoom = false,
    bool dismissNotification = true,
    bool throwOnError = false,
  }) {
    final key = callId.trim();
    final pending = _pendingAccepts[key];
    if (pending != null) return pending;

    final future = _acceptCallById(
      callId: key,
      fallbackRoomName: fallbackRoomName,
      bearerToken: bearerToken,
      userId: userId,
      baseUrl: baseUrl,
      connectToRoom: connectToRoom,
      dismissNotification: dismissNotification,
      throwOnError: throwOnError,
    );
    _pendingAccepts[key] = future;
    return future.whenComplete(() => _pendingAccepts.remove(key));
  }

  Future<CallAcceptResponse> _acceptCallById({
    required String callId,
    String? fallbackRoomName,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    required bool connectToRoom,
    required bool dismissNotification,
    required bool throwOnError,
  }) async {
    if (dismissNotification) {
      await _updateNativeUiForAccept(callId);
    }

    final effectiveBaseUrl = _resolveEffectiveBaseUrl(baseUrl);
    if ((effectiveBaseUrl == null || effectiveBaseUrl.trim().isEmpty) &&
        fallbackRoomName != null &&
        fallbackRoomName.isNotEmpty) {
      _acceptedCallIds.add(callId);
      if (connectToRoom) {
        await connect(
          roomName: fallbackRoomName,
          participantName: _defaultParticipantName,
        );
      }
      return CallAcceptResponse(
        success: true,
        message: 'Call accepted locally',
        data: AcceptedCall(
          callId: callId,
          roomName: fallbackRoomName,
          serverUrl: config.serverUrl,
          status: 'accepted',
        ),
      );
    }

    final response = await _callService.acceptCall(
      callId: callId,
      bearerToken: bearerToken,
      userId: userId,
      baseUrl: effectiveBaseUrl,
      throwOnError: throwOnError,
    );

    if (response.success) _acceptedCallIds.add(callId);

    if (connectToRoom && response.success && response.data != null) {
      await connectToAcceptedCall(
        response.data!,
        fallbackRoomName: fallbackRoomName,
      );
    }

    return response;
  }

  Future<void> _updateNativeUiForAccept(String callId) {
    if (CallNotificationService.wasAcceptedFromNativeUi(callId)) {
      return CallNotificationService.markCallConnected(callId);
    }
    return CallNotificationService.endCall(callId);
  }

  /// Rejects/declines an incoming call via `POST /api/calls/reject` and dismisses the notification.
  Future<CallRejectResponse> rejectCall(
    IncomingCallEvent event, {
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool dismissNotification = true,
    bool throwOnError = false,
  }) {
    return rejectCallById(
      callId: event.callId,
      bearerToken: bearerToken,
      userId: userId,
      baseUrl: baseUrl,
      dismissNotification: dismissNotification,
      throwOnError: throwOnError,
    );
  }

  /// Rejects a ringing call by [callId] via `POST /api/calls/reject`.
  Future<CallRejectResponse> rejectCallById({
    required String callId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool dismissNotification = true,
    bool throwOnError = false,
  }) async {
    if (dismissNotification) {
      await CallNotificationService.endCall(callId);
    }

    return _callService.rejectCall(
      callId: callId,
      bearerToken: bearerToken,
      userId: userId,
      baseUrl: _resolveEffectiveBaseUrl(baseUrl),
      throwOnError: throwOnError,
    );
  }

  /// Generates a LiveKit room token via `POST /token`.
  Future<LiveKitTokenResponse> genLiveKitToken({
    required String roomName,
    required String participantName,
    String? baseUrl,
  }) {
    return _liveKitService.genLiveKitToken(
      roomName: roomName,
      participantName: participantName,
      baseUrl: _resolveEffectiveBaseUrl(baseUrl),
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
    final effectiveBaseUrl = _resolveEffectiveBaseUrl(baseUrl);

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
      _callService.setConfig(userId: newUserId);

      if (autoRegisterFCMToken &&
          fcmToken != null &&
          effectiveBaseUrl != null) {
        await _fcmService.registerTokenToServer(
          fcmToken: fcmToken!,
          userId: newUserId,
          baseUrl: effectiveBaseUrl,
        );
      }
    }

    return response;
  }

  /// Logs the current user out of the SDK session.
  ///
  /// Disconnects any active room, dismisses native call UI, and clears the
  /// stored user ID and cached LiveKit token so neither is reused for the next
  /// user. The backend has no FCM-token unregister endpoint, so the device
  /// token stays associated with the previous user until the next user
  /// registers it again.
  Future<void> logout({bool disconnectRoom = true}) async {
    if (disconnectRoom) {
      try {
        await disconnect();
      } catch (e) {
        View360Logger.debug('View360Call logout: disconnect failed: $e');
      }
    }
    await CallNotificationService.endAllCalls();
    _pendingAccepts.clear();
    _acceptedCallIds.clear();
    await _userService.clearStoredUserId();
    await _fcmService.clearStoredUserId();
    _callService.clearUserId();
    _liveKitService.clearCachedToken();
  }

  /// Initiates an outgoing call to [receiverId] via `POST /api/calls/initiate`.
  ///
  /// Uses [bearerToken] if supplied, then [userId] (`x-user-id`), then
  /// `config.authTokenProvider`, then a cached or newly generated LiveKit token.
  ///
  /// When [connectToRoom] is true and the call was created, the caller joins
  /// the returned room (see [connectToInitiatedCall]).
  Future<CallInitiationResponse> initiateCall({
    required String receiverId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    String? roomName,
    String? participantName,
    bool forceRefreshToken = false,
    bool connectToRoom = false,
    bool throwOnError = false,
  }) async {
    final effectiveRoomName = roomName ?? config.roomName;
    final effectiveParticipantName =
        participantName ??
        config.participantName ??
        this.userId ??
        config.userName;

    final response = await _callService.initiateCall(
      receiverId: receiverId,
      bearerToken: bearerToken,
      userId: userId,
      baseUrl: _resolveEffectiveBaseUrl(baseUrl),
      roomName: effectiveRoomName,
      participantName: effectiveParticipantName,
      forceRefreshToken: forceRefreshToken,
      throwOnError: throwOnError,
    );

    if (connectToRoom && response.success && response.data != null) {
      await connectToInitiatedCall(
        response.data!,
        participantName: effectiveParticipantName,
      );
    }

    return response;
  }

  /// Connects the caller to the LiveKit room of an [InitiatedCall].
  ///
  /// The initiate response carries no room token, so one is obtained through
  /// `config.tokenProvider` or `POST /token`.
  Future<void> connectToInitiatedCall(
    InitiatedCall call, {
    String? participantName,
  }) async {
    if (call.roomName.isEmpty) return;
    final participant = participantName?.trim();
    await connect(
      roomName: call.roomName,
      participantName: (participant != null && participant.isNotEmpty)
          ? participant
          : _defaultParticipantName,
    );
  }

  /// Ends an active (accepted) call via `POST /api/calls/end`, optionally
  /// dismissing the call notification and disconnecting from the LiveKit room.
  Future<CallEndResponse> endCall({
    required String callId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool disconnectRoom = true,
    bool dismissNotification = true,
    bool throwOnError = false,
  }) async {
    final response = await _callService.endCall(
      callId: callId,
      bearerToken: bearerToken,
      userId: userId,
      baseUrl: _resolveEffectiveBaseUrl(baseUrl),
      throwOnError: throwOnError,
    );

    _acceptedCallIds.remove(callId.trim());

    if (dismissNotification) {
      await CallNotificationService.endCall(callId);
    }

    if (disconnectRoom &&
        controller.state.status != View360CallStatus.disconnected) {
      await disconnect();
    }

    return response;
  }

  /// Cancels an unanswered (ringing) call via `POST /api/calls/cancel` and
  /// optionally dismisses the active call notification by [callId].
  Future<CallCancelResponse> cancelCall(
    String callId, {
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool dismissNotification = true,
    bool disconnectRoom = true,
    bool throwOnError = false,
  }) async {
    if (dismissNotification) {
      await CallNotificationService.endCall(callId);
    }

    final response = await _callService.cancelCall(
      callId: callId,
      bearerToken: bearerToken,
      userId: userId,
      baseUrl: _resolveEffectiveBaseUrl(baseUrl),
      throwOnError: throwOnError,
    );

    // A caller who joined the room while ringing leaves it on cancel.
    if (disconnectRoom &&
        controller.state.status != View360CallStatus.disconnected) {
      await disconnect();
    }

    return response;
  }

  /// Connects to a LiveKit call room.
  Future<void> connect({
    required String roomName,
    required String participantName,
    String? serverUrl,
    String? token,
  }) {
    return controller.connect(
      roomName: roomName,
      participantName: participantName,
      serverUrl: serverUrl,
      token: token,
    );
  }

  String get _defaultParticipantName =>
      config.participantName ?? config.userName ?? userId ?? 'Guest';

  String? _resolveEffectiveBaseUrl(String? baseUrl) =>
      baseUrl ??
      _callService.baseUrl ??
      config.apiBaseUrl ??
      LiveKitService.deriveHttpBaseUrl(config.serverUrl);

  /// Connects to the LiveKit room using credentials from an [AcceptedCall].
  Future<void> connectToAcceptedCall(
    AcceptedCall accepted, {
    String? fallbackRoomName,
  }) async {
    final effectiveRoomName = accepted.roomName.isNotEmpty
        ? accepted.roomName
        : (fallbackRoomName ?? '');
    if (effectiveRoomName.isEmpty) return;

    final receiverToken = accepted.receiver?.token.trim();
    final participant =
        accepted.receiver?.participantName.trim().isNotEmpty == true
        ? accepted.receiver!.participantName.trim()
        : _defaultParticipantName;

    await connect(
      roomName: effectiveRoomName,
      participantName: participant,
      serverUrl: accepted.serverUrl.isNotEmpty ? accepted.serverUrl : null,
      token: (receiverToken != null && receiverToken.isNotEmpty)
          ? receiverToken
          : null,
    );
  }

  Future<void> mute() => controller.mute();

  Future<void> unmute() => controller.unmute();

  Future<void> setSpeakerOn(bool enabled) => controller.setSpeakerOn(enabled);

  Future<void> toggleSpeaker() => controller.toggleSpeaker();

  Future<void> disconnect() => controller.disconnect();

  void dispose() {
    controller.dispose();
    _userService.dispose();
    _fcmService.dispose();
    _fcmMessageHandler.dispose();
    _callService.dispose();
    _liveKitService.dispose();
    CallNotificationService.dispose();
    _pendingAccepts.clear();
    _acceptedCallIds.clear();
  }
}

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/view360_call_config.dart';
import '../core/view360_call_state.dart';
import '../models/call_accept_response.dart';
import '../models/call_end_response.dart';
import '../models/call_status_response.dart';
import '../models/incoming_call_event.dart';
import '../services/call_notification_service.dart';
import '../services/push_notification_service.dart';
import '../services/user_storage.dart';
import '../view360_call.dart';
import 'view360_call_ui.dart';
import '../ui/view360_default_call_ui.dart';

/// Owns the full call lifecycle on top of [View360Call]: initialization,
/// incoming/outgoing flow, accept/reject/end orchestration, duplicate and
/// stale-event suppression, and screen sequencing through a [View360CallUi].
///
/// Hosts create one instance, call [initialize], and listen for changes.
class View360CallManager extends ChangeNotifier {
  View360CallManager({
    required this.ui,
    this.serverUrl,
    this.apiBaseUrl,
    this.autoConnectOnAccept = false,
    String fallbackUserId = '',
  }) : _currentUserId = fallbackUserId {
    final defaultUi = ui;
    if (defaultUi is View360DefaultCallUi) defaultUi.manager = this;
  }

  /// Presentation layer used for every call screen and error message.
  View360CallUi ui;

  /// LiveKit server URL passed to [View360CallConfig.serverUrl].
  final String? serverUrl;

  /// Backend base URL passed to [View360CallConfig.apiBaseUrl].
  final String? apiBaseUrl;

  /// Forwarded to [View360CallConfig.autoConnectOnAccept].
  final bool autoConnectOnAccept;

  View360Call? _call;
  IncomingCallEvent? _currentIncomingCall;
  String? _activeCallId;
  String _currentUserId;

  bool _isIncomingScreenOpen = false;
  bool _isConnectionScreenOpen = false;
  bool _isActiveScreenOpen = false;
  bool _isInitializing = false;
  int _connectionRouteToken = 0;
  final Set<String> _suppressedEndedCallIds = {};
  final Set<String> _inFlightAcceptCallIds = {};
  Future<void>? _initFuture;
  StreamSubscription<IncomingCallEvent>? _incomingCallStreamSub;

  /// The active SDK instance.
  View360Call? get call => _call;

  /// The currently ringing incoming call, if any.
  IncomingCallEvent? get currentIncomingCall => _currentIncomingCall;

  /// The active call ID for the ongoing or ringing call, if any.
  String? get activeCallId => _activeCallId;

  /// The current user ID registered for calling.
  String get currentUserId => _currentUserId;

  /// Current LiveKit calling state.
  View360CallState get state =>
      _call?.controller.state ?? const View360CallState();

  bool get isInitialized => _call?.isInitialized ?? false;
  bool get isInitializing => _isInitializing;
  bool get isConnectionScreenOpen => _isConnectionScreenOpen;
  bool get isActiveScreenOpen => _isActiveScreenOpen;

  /// The registered user ID from the active SDK instance, if available.
  String? get registeredUserId =>
      (_call?.isInitialized ?? false) ? _call?.userId : null;

  // --- Active call id bookkeeping (also used by host screens) ---

  void setActiveCallId(String? callId) {
    final trimmed = callId?.trim();
    _activeCallId = (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  /// Clears the active call id if it matches [callId] (or always if omitted).
  void clearActiveCallId([String? callId]) {
    if (callId == null || _activeCallId == callId.trim()) {
      _activeCallId = null;
    }
  }

  /// Temporarily suppresses duplicate CallKit `ended` callbacks triggered when
  /// dismissing a call notification programmatically.
  void suppressEndedNotification(String callId) {
    final trimmed = callId.trim();
    if (trimmed.isEmpty) return;
    _suppressedEndedCallIds.add(trimmed);
    Future<void>.delayed(const Duration(seconds: 2), () {
      _suppressedEndedCallIds.remove(trimmed);
    });
  }

  /// Tells the user the microphone is denied. The default UI adds a button
  /// that opens system settings; a custom [View360CallUi] gets the plain
  /// message (which already says where to enable it).
  void _showMicrophoneDenied() {
    const message =
        'Microphone access is needed to place calls. Enable it in Settings.';
    final currentUi = ui;
    if (currentUi is View360DefaultCallUi) {
      currentUi.showErrorWithAction(
        message,
        actionLabel: 'Settings',
        onAction: CallNotificationService.openSettings,
      );
    } else {
      showErrorFeedback(message);
    }
  }

  void showErrorFeedback(String message) {
    final trimmed = message.trim();
    if (trimmed.isEmpty) return;
    ui.showError(trimmed);
  }

  /// Attaches a [View360Call] and registers lifecycle callbacks (for tests).
  @visibleForTesting
  void attachCallForTesting(View360Call? call, {String? activeCallId}) {
    _incomingCallStreamSub?.cancel();
    _incomingCallStreamSub = null;
    _call?.controller.removeListener(notifyListeners);
    _call = call;
    _activeCallId = activeCallId;
    _currentIncomingCall = null;
    _isIncomingScreenOpen = false;
    _isConnectionScreenOpen = false;
    _isActiveScreenOpen = false;
    _connectionRouteToken++;
    _inFlightAcceptCallIds.clear();
    _suppressedEndedCallIds.clear();
    if (call != null) {
      _registerCallbacks(call);
      call.controller.addListener(notifyListeners);
    }
  }

  // --- Initialization ---

  bool _started = false;

  /// One-call startup for `main()`. Call it right after `runApp`, once
  /// `Firebase.initializeApp` has completed. It:
  ///
  /// 1. registers the SDK's FCM background handler,
  /// 2. gives [navigatorKey] to the default call UI (pass the same key as
  ///    `MaterialApp.navigatorKey`; ignored for a custom [View360CallUi],
  ///    which owns its own navigation), and
  /// 3. if a user was registered on an earlier run, initializes the SDK after
  ///    the first frame. That attaches the CallKit listeners and replays a call
  ///    accepted from the lock screen while the app was terminated, which
  ///    navigates to the call screen.
  ///
  /// With no stored user it does nothing more; call [initialize] after sign-in.
  /// Safe to call more than once.
  Future<void> start({GlobalKey<NavigatorState>? navigatorKey}) async {
    final defaultUi = ui;
    if (navigatorKey != null && defaultUi is View360DefaultCallUi) {
      defaultUi.navigatorKey = navigatorKey;
    }
    if (_started) return;
    _started = true;

    await View360Call.initializeBackgroundHandler();

    final storedUserId = await UserStorage().getUserId();
    if (storedUserId == null || storedUserId.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      initialize(
        userId: storedUserId,
        registerUserOnInit: false,
        requestPermissionsOnInit: false,
      );
    });
  }

  /// Initializes the SDK: registers the user (when name and email are given),
  /// registers the FCM token and requests permissions. Safe to call repeatedly.
  Future<void> initialize({
    String? userId,
    String? userName,
    String? userEmail,
    bool registerUserOnInit = true,
    bool requestPermissionsOnInit = true,
    bool setupPush = true,
  }) async {
    final id = userId?.trim();
    final name = userName?.trim();
    final email = userEmail?.trim();
    final shouldRegisterUser =
        registerUserOnInit &&
        name != null &&
        name.isNotEmpty &&
        email != null &&
        email.isNotEmpty;

    if (_initFuture != null) {
      await _initFuture;
      if (!shouldRegisterUser && (id == null || id.isEmpty) && isInitialized) {
        return;
      }
    }

    final future = _performInitialize(
      userId: id,
      userName: name,
      userEmail: email,
      registerUserOnInit: registerUserOnInit,
      requestPermissionsOnInit: requestPermissionsOnInit,
      setupPush: setupPush,
    );
    _initFuture = future;
    try {
      await future;
    } finally {
      if (identical(_initFuture, future)) _initFuture = null;
    }
  }

  Future<void> _performInitialize({
    required String? userId,
    required String? userName,
    required String? userEmail,
    required bool registerUserOnInit,
    required bool requestPermissionsOnInit,
    required bool setupPush,
  }) async {
    _isInitializing = true;
    notifyListeners();

    final explicitUserId = (userId != null && userId.isNotEmpty)
        ? userId
        : null;
    if (explicitUserId != null) _currentUserId = explicitUserId;

    try {
      if (setupPush) await View360Push.instance.initialize();

      final config = View360CallConfig(
        serverUrl: serverUrl ?? '',
        apiBaseUrl: apiBaseUrl,
        userId: explicitUserId,
        userName: userName,
        userEmail: userEmail,
        autoConnectOnAccept: autoConnectOnAccept,
      );

      await _incomingCallStreamSub?.cancel();
      _incomingCallStreamSub = null;
      if (_call != null) {
        _call!.controller.removeListener(notifyListeners);
        _call!.dispose();
      }

      final call = _call = View360Call(config: config);
      _registerCallbacks(call);

      await call.initialize(
        userId: explicitUserId,
        userName: userName,
        userEmail: userEmail,
        baseUrl: apiBaseUrl,
        registerUserOnInit: registerUserOnInit,
        requestPermissionsOnInit: requestPermissionsOnInit,
      );

      final resolved = call.userId;
      if (resolved != null && resolved.isNotEmpty) _currentUserId = resolved;

      call.controller.addListener(notifyListeners);
    } catch (_) {
    } finally {
      _isInitializing = false;
      notifyListeners();
    }
  }

  /// Requests notification and (optionally) microphone permission. The SDK
  /// already asks at the right moments (notifications on [initialize],
  /// microphone before an outgoing call and when joining a room), so hosts
  /// rarely need to call this.
  Future<bool> requestPermissions({bool includeMicrophone = true}) =>
      CallNotificationService.requestPermissions(
        includeMicrophone: includeMicrophone,
      );

  // --- Lifecycle callbacks ---

  static String _messageOf(Object e) =>
      e.toString().replaceFirst('Exception: ', '');

  void _registerCallbacks(View360Call call) {
    _incomingCallStreamSub = call.incomingCallStream.listen(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );

    call.onIncomingCall = (event) {
      _currentIncomingCall = event;
      notifyListeners();
      _showIncoming(event);
    };

    call.onCallAccepted = (action) async {
      if (_inFlightAcceptCallIds.contains(action.callId) ||
          (_activeCallId == action.callId &&
              (_isActiveScreenOpen || _isConnectionScreenOpen))) {
        return;
      }

      _inFlightAcceptCallIds.add(action.callId);
      suppressEndedNotification(action.callId);
      _currentIncomingCall = null;

      try {
        final res = await call.acceptCallById(
          callId: action.callId,
          connectToRoom: false,
        );

        if (!res.success || res.data == null) {
          _failAccept(action.callId, res.message);
          return;
        }

        await _handleAcceptedCallConnection(
          call: call,
          accepted: res.data!,
          fallbackCallId: action.callId,
          fallbackRoomName:
              action.roomName ?? action.extra['roomName']?.toString() ?? '',
          callerName:
              action.callerName ??
              action.extra['callerName']?.toString() ??
              action.callerId,
        );
      } catch (e) {
        _failAccept(action.callId, _messageOf(e));
      } finally {
        _inFlightAcceptCallIds.remove(action.callId);
      }
    };

    call.onCallRejected = (action) async {
      final callId = action.callId.trim();
      if (_inFlightAcceptCallIds.contains(action.callId) ||
          _inFlightAcceptCallIds.contains(callId) ||
          _activeCallId == callId ||
          _suppressedEndedCallIds.contains(callId)) {
        return;
      }
      suppressEndedNotification(action.callId);
      _currentIncomingCall = null;
      clearActiveCallId(action.callId);
      _dismissIncoming();

      try {
        final res = await call.rejectCallById(callId: action.callId);
        if (!res.success && res.message.isNotEmpty) {
          showErrorFeedback(res.message);
        }
      } catch (e) {
        showErrorFeedback(_messageOf(e));
      }
      notifyListeners();
    };

    call.onCallCancelled = (callId) {
      if (_currentIncomingCall?.callId == callId || _activeCallId == callId) {
        _currentIncomingCall = null;
        clearActiveCallId(callId);
        _dismissIncoming();
        _dismissConnection();
        notifyListeners();
      }
    };

    call.onCallTimeout = (action) {
      _currentIncomingCall = null;
      clearActiveCallId(action.callId);
      _dismissIncoming();
      _dismissConnection();
      notifyListeners();
    };

    call.onCallEnded = (action) async {
      if (_suppressedEndedCallIds.remove(action.callId)) return;
      final wasActiveCall = _activeCallId == action.callId;
      _currentIncomingCall = null;
      clearActiveCallId(action.callId);
      _dismissIncoming();
      _dismissConnection();
      _dismissActive();
      try {
        if (wasActiveCall) {
          suppressEndedNotification(action.callId);
          await call.endCall(callId: action.callId);
        } else {
          await call.disconnect();
        }
      } catch (_) {}
      notifyListeners();
    };
  }

  void _failAccept(String callId, String message) {
    _suppressedEndedCallIds.remove(callId);
    _currentIncomingCall = null;
    clearActiveCallId(callId);
    _dismissIncoming();
    showErrorFeedback(message.isNotEmpty ? message : 'Failed to accept call');
    notifyListeners();
  }

  // --- Screen sequencing ---

  void _showIncoming(IncomingCallEvent event) {
    if (_isIncomingScreenOpen ||
        _isConnectionScreenOpen ||
        _isActiveScreenOpen) {
      return;
    }
    final closed = ui.showIncoming(event);
    if (closed == null) return;
    _isIncomingScreenOpen = true;
    closed.whenComplete(() => _isIncomingScreenOpen = false);
  }

  void _dismissIncoming() {
    if (_isIncomingScreenOpen) {
      ui.dismissIncoming();
      _isIncomingScreenOpen = false;
    }
  }

  void _dismissConnection() {
    if (_isConnectionScreenOpen) {
      ui.dismissConnection();
      _connectionRouteToken++;
      _isConnectionScreenOpen = false;
    }
  }

  void _dismissActive() {
    if (_isActiveScreenOpen) {
      ui.dismissActive();
      _isActiveScreenOpen = false;
    }
  }

  void _showIncomingConnection({
    required String callId,
    required String roomName,
    String? callerName,
  }) {
    if (_isConnectionScreenOpen || _isActiveScreenOpen) return;
    final displayName = (callerName != null && callerName.trim().isNotEmpty)
        ? callerName.trim()
        : 'Caller';
    final token = ++_connectionRouteToken;
    final closed = ui.showConnection(
      call: _call!,
      isCaller: false,
      callId: callId,
      participantName: _currentUserId,
      remoteDisplayName: displayName,
      roomName: roomName,
    );
    if (closed == null) return;
    _isConnectionScreenOpen = true;
    closed.whenComplete(() {
      if (_connectionRouteToken == token) _isConnectionScreenOpen = false;
    });
  }

  /// Presents the outgoing connection screen and completes when it closes or
  /// transitions to the in-call screen.
  Future<void> openOutgoingConnection({
    required String targetUserId,
    required String participantName,
  }) async {
    final call = _call;
    if (call == null || _isConnectionScreenOpen || _isActiveScreenOpen) return;

    // Ask for the microphone before the callee's phone rings, not after.
    if (!await CallNotificationService.ensureMicrophonePermission()) {
      _showMicrophoneDenied();
      return;
    }
    if (_isConnectionScreenOpen || _isActiveScreenOpen) return;

    final token = ++_connectionRouteToken;
    final closed = ui.showConnection(
      call: call,
      isCaller: true,
      participantName: participantName,
      remoteDisplayName: targetUserId,
      targetUserId: targetUserId,
    );
    if (closed == null) return;
    _isConnectionScreenOpen = true;
    try {
      await closed;
    } finally {
      if (_connectionRouteToken == token) _isConnectionScreenOpen = false;
    }
  }

  /// Replaces the connecting screen with the in-call screen once connected.
  void transitionConnectionToActiveCall({
    required String callId,
    required String participantName,
    required String roomName,
  }) {
    final call = _call;
    if (call == null || _isActiveScreenOpen) return;
    final closed = ui.showActive(
      call: call,
      callId: callId,
      participantName: participantName,
      roomName: roomName,
    );
    if (closed == null) return;
    _connectionRouteToken++;
    _isConnectionScreenOpen = false;
    _isActiveScreenOpen = true;
    closed.whenComplete(() => _isActiveScreenOpen = false);
  }

  Future<void> _handleAcceptedCallConnection({
    required View360Call call,
    required AcceptedCall accepted,
    required String fallbackCallId,
    required String fallbackRoomName,
    String? callerName,
  }) async {
    final callId = accepted.callId.isNotEmpty
        ? accepted.callId
        : fallbackCallId;
    _activeCallId = callId;
    _dismissIncoming();

    final roomName = accepted.roomName.isNotEmpty
        ? accepted.roomName
        : fallbackRoomName;

    if (roomName.isNotEmpty) {
      _showIncomingConnection(
        callId: callId,
        roomName: roomName,
        callerName: callerName,
      );
    }
    notifyListeners();

    try {
      await call.connectToAcceptedCall(accepted, fallbackRoomName: roomName);

      if (_activeCallId == callId &&
          _isConnectionScreenOpen &&
          call.controller.state.status == View360CallStatus.connected &&
          roomName.isNotEmpty) {
        transitionConnectionToActiveCall(
          callId: callId,
          participantName: _currentUserId,
          roomName: roomName,
        );
      }
    } catch (e) {
      if (_activeCallId == callId && !_isConnectionScreenOpen) {
        showErrorFeedback(_messageOf(e));
      }
    }
    notifyListeners();
  }

  // --- Public call actions ---

  /// Accepts an incoming call from in-app UI.
  Future<CallAcceptResponse> acceptCall(IncomingCallEvent event) async {
    final call = _call;
    if (call == null) {
      _dismissIncoming();
      _currentIncomingCall = null;
      const err = CallAcceptResponse(
        success: false,
        message: 'Call service is not initialized.',
      );
      showErrorFeedback(err.message);
      notifyListeners();
      return err;
    }

    if (_inFlightAcceptCallIds.contains(event.callId)) {
      return const CallAcceptResponse(
        success: false,
        message: 'Call accept already in progress.',
      );
    }

    _inFlightAcceptCallIds.add(event.callId);
    suppressEndedNotification(event.callId);

    try {
      final res = await call.acceptCall(event, connectToRoom: false);
      _currentIncomingCall = null;

      if (res.success && res.data != null) {
        await _handleAcceptedCallConnection(
          call: call,
          accepted: res.data!,
          fallbackCallId: event.callId,
          fallbackRoomName: event.roomName,
          callerName: event.callerName ?? event.callerId,
        );
        return res;
      }

      _failAccept(event.callId, res.message);
      return res;
    } catch (e) {
      final message = _messageOf(e);
      _failAccept(event.callId, message);
      return CallAcceptResponse(success: false, message: message);
    } finally {
      _inFlightAcceptCallIds.remove(event.callId);
    }
  }

  /// Rejects an incoming call from in-app UI.
  Future<CallRejectResponse> rejectCall(IncomingCallEvent event) async {
    _currentIncomingCall = null;
    clearActiveCallId(event.callId);
    _dismissIncoming();

    final call = _call;
    if (call == null) {
      notifyListeners();
      return const CallRejectResponse(
        success: false,
        message: 'Call service is not initialized.',
      );
    }

    suppressEndedNotification(event.callId);

    try {
      final res = await call.rejectCall(event);
      if (!res.success && res.message.isNotEmpty) {
        showErrorFeedback(res.message);
      }
      notifyListeners();
      return res;
    } catch (e) {
      final message = _messageOf(e);
      showErrorFeedback(message);
      notifyListeners();
      return CallRejectResponse(success: false, message: message);
    }
  }

  /// Ends the active call and disconnects from LiveKit.
  Future<CallEndResponse?> endCall({
    String? callId,
    bool dismissScreens = true,
  }) async {
    final effectiveCallId = (callId != null && callId.trim().isNotEmpty)
        ? callId.trim()
        : _activeCallId;
    _activeCallId = null;
    if (dismissScreens) {
      _dismissConnection();
      _dismissActive();
    }

    CallEndResponse? res;
    final call = _call;
    if (call != null) {
      if (effectiveCallId != null && effectiveCallId.isNotEmpty) {
        suppressEndedNotification(effectiveCallId);
        try {
          res = await call.endCall(callId: effectiveCallId);
          if (!(res.success && res.data != null) && res.message.isNotEmpty) {
            showErrorFeedback(res.message);
          }
        } catch (e) {
          showErrorFeedback(_messageOf(e));
        }
      } else {
        try {
          await call.disconnect();
        } catch (_) {}
      }
    }
    notifyListeners();
    return res;
  }

  @override
  void dispose() {
    _incomingCallStreamSub?.cancel();
    _call?.controller.removeListener(notifyListeners);
    _call?.dispose();
    super.dispose();
  }
}

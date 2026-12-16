import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:http/http.dart' as http;

import '../core/api_uri.dart';
import '../core/view360_call_exception.dart';
import '../core/view360_logger.dart';
import '../models/user_registration_response.dart';
import 'user_service.dart';
import 'user_storage.dart';

/// Service responsible for FCM device token retrieval, caching,
/// backend server registration via `/api/users/fcm-token`, and user registration via `/api/users/register`.
class FCMService {
  final FirebaseMessaging? _messaging;
  final http.Client? _httpClient;
  http.Client? _internalClient;
  final UserStorage _userStorage;
  StreamSubscription<String>? _tokenRefreshSubscription;

  String? _baseUrl;
  String? _userId;
  String? _deviceId;
  String? _deviceType;
  String? _fcmToken;
  final String _apnsEnv;
  final Future<String?> Function()? _voipTokenProvider;

  FCMService({
    FirebaseMessaging? messaging,
    http.Client? httpClient,
    UserStorage? userStorage,
    String? baseUrl,
    String? userId,
    String? deviceId,
    String? deviceType,
    String? apnsEnv,
    Future<String?> Function()? voipTokenProvider,
  }) : _apnsEnv = apnsEnv ?? (kReleaseMode ? 'production' : 'sandbox'),
       _voipTokenProvider = voipTokenProvider,
       _messaging = messaging,
       _httpClient = httpClient,
       _userStorage = userStorage ?? UserStorage(initialUserId: userId),
       _baseUrl = baseUrl,
       _userId = userId,
       _deviceId = deviceId,
       _deviceType = deviceType;

  /// The cached FCM token retrieved from [getToken] or [initialize].
  String? get fcmToken => _fcmToken;

  /// The configured API base URL for token registration.
  String? get baseUrl => _baseUrl;

  /// The configured user identifier (or stored registered user ID).
  String? get userId => _userId ?? _userStorage.cachedUserId;

  /// Storage helper for persisting and retrieving user ID.
  UserStorage get userStorage => _userStorage;

  /// The configured device identifier.
  String? get deviceId => _deviceId;

  /// The configured device type.
  String? get deviceType => _deviceType;

  FirebaseMessaging get _instance => _messaging ?? FirebaseMessaging.instance;

  http.Client get _client {
    if (_httpClient != null) return _httpClient;
    return _internalClient ??= http.Client();
  }

  /// Sets or updates the service's backend registration configuration.
  void setConfig({
    String? baseUrl,
    String? userId,
    String? deviceId,
    String? deviceType,
  }) {
    if (baseUrl != null) _baseUrl = baseUrl;
    if (userId != null) {
      _userId = userId;
      _userStorage.saveUserId(userId);
    }
    if (deviceId != null) _deviceId = deviceId;
    if (deviceType != null) _deviceType = deviceType;
  }

  /// Direct instance method to fetch the FCM device token from Firebase Messaging.
  ///
  /// Updates [fcmToken], optionally registers the token with the backend server if
  /// [userId] and [baseUrl] are provided (or configured), and returns the retrieved token,
  /// or `null` on failure.
  Future<String?> getToken({
    String? vapidKey,
    String? userId,
    String? baseUrl,
    String? deviceId,
    String? deviceType,
    bool registerToServer = true,
  }) async {
    try {
      // ignore: deprecated_member_use
      final token = await _instance.getToken(vapidKey: vapidKey);
      _fcmToken = token;
      if (token != null && registerToServer) {
        final targetBaseUrl = baseUrl ?? _baseUrl;

        if (targetBaseUrl != null) {
          await registerTokenToServer(
            fcmToken: token,
            userId: userId,
            baseUrl: targetBaseUrl,
            deviceId: deviceId ?? _deviceId,
            deviceType: deviceType ?? _deviceType,
          );
        }
      }

      return token;
    } catch (e) {
      _fcmToken = null;
      return null;
    }
  }

  /// The iOS PushKit (VoIP) token held by the CallKit plugin, or `null` on
  /// other platforms and before the host `AppDelegate` has supplied one.
  Future<String?> _readVoipToken() async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return null;
    try {
      final provider = _voipTokenProvider;
      final token = provider != null
          ? await provider()
          : (await FlutterCallkitIncoming.getDevicePushTokenVoIP())?.toString();
      return token == null || token.isEmpty ? null : token;
    } catch (e) {
      return null;
    }
  }

  /// Registers the FCM device token with the backend server via `POST /api/users/fcm-token`.
  ///
  /// The [userId] is optional; if omitted, the configured user ID is used, then
  /// the one stored in [UserStorage].
  ///
  /// Request format:
  /// ```json
  /// {
  ///   "userId": "YOUR_USER_ID_OR_NAME_OR_EMAIL",
  ///   "fcmToken": "PASTE_DEVICE_FCM_TOKEN",
  ///   "deviceType": "android",
  ///   "deviceId": "optional-device-id"
  /// }
  /// ```
  ///
  /// On iOS, `voipToken` and `apnsEnv` are added once a PushKit token exists.
  Future<bool> registerTokenToServer({
    required String fcmToken,
    String? userId,
    String? baseUrl,
    String? deviceType,
    String? deviceId,
    bool throwOnError = false,
  }) async {
    final explicitUserId = userId?.trim();
    final effectiveUserId =
        (explicitUserId != null && explicitUserId.isNotEmpty)
        ? explicitUserId
        : (_userId ?? await _userStorage.getUserId());
    if (effectiveUserId == null || effectiveUserId.trim().isEmpty) {
      const msg =
          'Cannot register FCM token: userId is null or empty. Ensure user is registered or provide a userId.';
      if (throwOnError) throw const View360CallException(msg);
      return false;
    }

    final effectiveBaseUrl = baseUrl ?? _baseUrl;
    if (effectiveBaseUrl == null || effectiveBaseUrl.trim().isEmpty) {
      const msg = 'Cannot register FCM token: baseUrl is null or empty.';
      if (throwOnError) throw const View360CallException(msg);
      return false;
    }

    try {
      final uri = buildTokenRegistrationUri(effectiveBaseUrl);
      final effectiveDeviceType =
          deviceType ?? _deviceType ?? getDefaultDeviceType();
      final effectiveDeviceId = (deviceId ?? _deviceId)?.trim();

      final voipToken = effectiveDeviceType.trim().toLowerCase() == 'ios'
          ? await _readVoipToken()
          : null;

      final body = <String, dynamic>{
        'userId': effectiveUserId,
        'fcmToken': fcmToken,
        'deviceType': effectiveDeviceType,
        if (effectiveDeviceId != null && effectiveDeviceId.isNotEmpty)
          'deviceId': effectiveDeviceId,
        if (voipToken != null) ...{'voipToken': voipToken, 'apnsEnv': _apnsEnv},
      };

      final response = await _client.post(
        uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );
      View360Logger.log(
        'POST /api/users/fcm-token -> ${response.statusCode}: ${response.body}',
        name: 'View360Call.FCMService',
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return true;
      } else {
        final errorMsg =
            'Failed to register FCM token. HTTP ${response.statusCode}: ${response.body}';
        if (throwOnError) {
          throw View360CallException(errorMsg);
        }
        return false;
      }
    } catch (e, stackTrace) {
      View360Logger.log(
        'POST /api/users/fcm-token failed: $e',
        name: 'View360Call.FCMService',
        level: 1000,
        error: e,
        stackTrace: stackTrace,
      );
      if (throwOnError) {
        if (e is View360CallException) rethrow;
        throw View360CallException('Error registering FCM token: $e', cause: e);
      }
      return false;
    }
  }

  /// Direct static helper to retrieve the FCM device token in a single call from the host app:
  ///
  /// ```dart
  /// final token = await FCMService.getDeviceToken();
  /// ```
  static Future<String?> getDeviceToken({String? vapidKey}) async {
    try {
      // ignore: deprecated_member_use
      final token = await FirebaseMessaging.instance.getToken(
        vapidKey: vapidKey,
      );
      return token;
    } catch (e) {
      return null;
    }
  }

  /// Direct static helper to register an FCM device token with the backend server in a single call.
  /// If [userId] is omitted, it will be automatically fetched from [userStorage].
  static Future<bool> sendTokenToServer({
    required String fcmToken,
    String? userId,
    required String baseUrl,
    String? deviceType,
    String? deviceId,
    UserStorage? userStorage,
    http.Client? client,
    bool throwOnError = false,
  }) async {
    final service = FCMService(
      httpClient: client,
      userStorage: userStorage,
      baseUrl: baseUrl,
      userId: userId,
      deviceId: deviceId,
      deviceType: deviceType,
    );
    try {
      return await service.registerTokenToServer(
        fcmToken: fcmToken,
        userId: userId,
        baseUrl: baseUrl,
        deviceType: deviceType,
        deviceId: deviceId,
        throwOnError: throwOnError,
      );
    } finally {
      service.dispose();
    }
  }

  /// Registers a user via `POST /api/users/register` and stores the returned user ID.
  ///
  /// Request body:
  /// ```json
  /// {
  ///   "name": "userb",
  ///   "email": "userb@example.com"
  /// }
  /// ```
  ///
  /// Response:
  /// ```json
  /// {
  ///   "success": true,
  ///   "message": "User registered successfully",
  ///   "data": {
  ///     "id": "8963643c-b29b-4f48-be2d-90f6c82fac76",
  ///     "name": "userb",
  ///     "email": "userc@example.com",
  ///     "createdAt": "2026-11-30T07:08:03.629Z"
  ///   }
  /// }
  /// ```
  Future<UserRegistrationResponse> registerUser({
    required String name,
    required String email,
    String? baseUrl,
    bool storeUserId = true,
    bool autoRegisterToken = true,
    bool throwOnError = false,
  }) async {
    final effectiveBaseUrl = baseUrl ?? _baseUrl;
    if (effectiveBaseUrl == null || effectiveBaseUrl.trim().isEmpty) {
      const msg = 'Cannot register user: baseUrl is null or empty.';
      if (throwOnError) throw const View360CallException(msg);
      return const UserRegistrationResponse(success: false, message: msg);
    }

    final userService = UserService(
      httpClient: _client,
      storage: _userStorage,
      baseUrl: effectiveBaseUrl,
      initialUserId: _userId,
    );

    try {
      final parsedResponse = await userService.registerUser(
        name: name,
        email: email,
        baseUrl: effectiveBaseUrl,
        storeUserId: storeUserId,
        throwOnError: throwOnError,
      );

      final registeredId = parsedResponse.data?.id.trim();
      final isSuccess =
          parsedResponse.statusCode != null &&
          parsedResponse.statusCode! >= 200 &&
          parsedResponse.statusCode! < 300;
      final isExistingUserConflict =
          parsedResponse.statusCode == 409 &&
          registeredId != null &&
          registeredId.isNotEmpty;

      if ((isSuccess || isExistingUserConflict) &&
          registeredId != null &&
          registeredId.isNotEmpty) {
        if (storeUserId) {
          _userId = registeredId;
        }

        if (autoRegisterToken && _fcmToken != null && _userId != null) {
          await registerTokenToServer(
            fcmToken: _fcmToken!,
            baseUrl: effectiveBaseUrl,
          );
        }
      }

      return parsedResponse;
    } finally {
      userService.dispose();
    }
  }

  /// Direct static helper to register a user via `POST /api/users/register` in a single call.
  static Future<UserRegistrationResponse> registerUserStatic({
    required String baseUrl,
    required String name,
    required String email,
    http.Client? client,
    bool storeUserId = true,
    bool throwOnError = false,
  }) async {
    final service = FCMService(httpClient: client, baseUrl: baseUrl);
    try {
      return await service.registerUser(
        name: name,
        email: email,
        baseUrl: baseUrl,
        storeUserId: storeUserId,
        autoRegisterToken: false,
        throwOnError: throwOnError,
      );
    } finally {
      service.dispose();
    }
  }

  /// Loads the stored user ID from persistent storage into memory.
  Future<String?> loadStoredUserId() async {
    final id = await _userStorage.getUserId();
    if (id != null && id.isNotEmpty) {
      _userId = id;
    }
    return _userId;
  }

  /// Clears the stored user ID from persistent storage and memory.
  Future<void> clearStoredUserId() async {
    _userId = null;
    await _userStorage.clear();
  }

  /// Initializes the service, optionally registers user via `POST /api/users/register`,
  /// caches the token in [fcmToken], and registers it with the backend server.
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
    bool registerUserOnInit = true,
    bool registerToServer = true,
  }) async {
    if (baseUrl != null) _baseUrl = baseUrl;
    final effectiveBaseUrl = baseUrl ?? _baseUrl;
    final effectiveName = userName ?? name;
    final effectiveEmail = userEmail ?? email;

    if (registerUserOnInit &&
        effectiveName != null &&
        effectiveName.isNotEmpty &&
        effectiveEmail != null &&
        effectiveEmail.isNotEmpty &&
        effectiveBaseUrl != null) {
      try {
        await registerUser(
          name: effectiveName,
          email: effectiveEmail,
          baseUrl: effectiveBaseUrl,
          storeUserId: true,
          autoRegisterToken: false,
        );
      } catch (_) {}
    }

    if (userId != null) {
      _userId = userId;
      await _userStorage.saveUserId(userId);
    }
    if (deviceId != null) _deviceId = deviceId;
    if (deviceType != null) _deviceType = deviceType;

    final effectiveUserId = userId ?? _userId ?? await _userStorage.getUserId();
    if (effectiveUserId != null && _userId == null) {
      _userId = effectiveUserId;
    }

    await getToken(
      vapidKey: vapidKey,
      userId: effectiveUserId,
      baseUrl: effectiveBaseUrl,
      deviceId: deviceId ?? _deviceId,
      deviceType: deviceType ?? _deviceType,
      registerToServer: registerToServer,
    );

    _tokenRefreshSubscription?.cancel();
    try {
      // ignore: deprecated_member_use
      _tokenRefreshSubscription = _instance.onTokenRefresh.listen((newToken) {
        _fcmToken = newToken;
        final targetBaseUrl = _baseUrl;
        if (registerToServer && targetBaseUrl != null) {
          // Resolve the user at refresh time (not at init time) so a token
          // rotated after logout / user switch is not registered to the old user.
          registerTokenToServer(
            fcmToken: newToken,
            baseUrl: targetBaseUrl,
            deviceId: _deviceId,
            deviceType: _deviceType,
          );
        }
      });
    } catch (_) {}
  }

  /// Disposes resources used by the service.
  void dispose() {
    _tokenRefreshSubscription?.cancel();
    _tokenRefreshSubscription = null;
    _fcmToken = null;
    _internalClient?.close();
    _internalClient = null;
  }

  /// Constructs the full URI for the `/api/users/fcm-token` endpoint.
  static Uri buildTokenRegistrationUri(String baseUrl) =>
      buildApiUri(baseUrl, '/users/fcm-token');

  /// Constructs the full URI for the `/api/users/register` endpoint.
  static Uri buildUserRegistrationUri(String baseUrl) =>
      UserService.buildUserRegistrationUri(baseUrl);

  /// Detects the default device type based on the current Flutter platform.
  static String getDefaultDeviceType() {
    if (kIsWeb) return 'web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'android';
      case TargetPlatform.iOS:
        return 'ios';
      case TargetPlatform.macOS:
        return 'macos';
      case TargetPlatform.windows:
        return 'windows';
      case TargetPlatform.linux:
        return 'linux';
      case TargetPlatform.fuchsia:
        return 'fuchsia';
    }
  }
}

/// Backwards-compatible alias for [FCMService].
typedef View360FCMService = FCMService;

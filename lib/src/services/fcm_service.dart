import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/view360_call_exception.dart';
import '../models/user_registration_response.dart';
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

  FCMService({
    FirebaseMessaging? messaging,
    http.Client? httpClient,
    UserStorage? userStorage,
    String? baseUrl,
    String? userId,
    String? deviceId,
    String? deviceType,
  }) : _messaging = messaging,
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
            baseUrl: targetBaseUrl,
            deviceId: deviceId ?? _deviceId,
            deviceType: deviceType ?? _deviceType,
          );
        }
      }

      return token;
    } catch (e) {
      debugPrint('View360 FCM token error: $e');
      _fcmToken = null;
      return null;
    }
  }

  /// Registers the FCM device token with the backend server via `POST /api/users/fcm-token`.
  ///
  /// The [userId] is optional; if omitted, it is automatically retrieved from [UserStorage]
  /// (`await _userStorage.getUserId()`) or the cached session.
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
  Future<bool> registerTokenToServer({
    required String fcmToken,
    String? baseUrl,
    String? deviceType,
    String? deviceId,
    bool throwOnError = false,
  }) async {
    final effectiveUserId = await _userStorage.getUserId();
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
      // final effectiveDeviceId = deviceId ?? _deviceId;

      final body = <String, dynamic>{
        'userId': effectiveUserId,
        'fcmToken': fcmToken,
        'deviceType': effectiveDeviceType,
        // if (effectiveDeviceId != null && effectiveDeviceId.isNotEmpty)
        //   'deviceId': effectiveDeviceId,
      };

      final response = await _client.post(
        uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode(body),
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
      debugPrint('View360 FCM token registration exception: $e\n$stackTrace');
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
      debugPrint('View360 FCM token error: $e');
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

    try {
      final uri = buildUserRegistrationUri(effectiveBaseUrl);
      final body = <String, dynamic>{
        'name': name.trim(),
        'email': email.trim(),
      };

      final response = await _client.post(
        uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );

      Map<String, dynamic> jsonResponse = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          jsonResponse = decoded;
        }
      } catch (_) {}

      final parsedResponse = UserRegistrationResponse.fromJson(
        jsonResponse,
        statusCode: response.statusCode,
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final registeredId = parsedResponse.data?.id;
        if (registeredId != null && registeredId.isNotEmpty && storeUserId) {
          _userId = registeredId;
          await _userStorage.saveUserId(registeredId);
        }

        if (autoRegisterToken && _fcmToken != null && _userId != null) {
          await registerTokenToServer(
            fcmToken: _fcmToken!,
            baseUrl: effectiveBaseUrl,
          );
        }

        return parsedResponse;
      } else {
        final errorMsg = parsedResponse.message.isNotEmpty
            ? parsedResponse.message
            : 'Failed to register user. HTTP ${response.statusCode}: ${response.body}';
        if (throwOnError) {
          throw View360CallException(errorMsg);
        }
        return parsedResponse;
      }
    } catch (e, stackTrace) {
      debugPrint('View360 FCM user registration exception: $e\n$stackTrace');
      if (throwOnError) {
        if (e is View360CallException) rethrow;
        throw View360CallException('Error registering user: $e', cause: e);
      }
      return UserRegistrationResponse(
        success: false,
        message: 'Error registering user: $e',
      );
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
      } catch (e) {
        debugPrint('View360 FCM initialization user registration error: $e');
      }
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
        if (registerToServer) {
          final targetUserId = effectiveUserId ?? _userId;
          final targetBaseUrl = baseUrl ?? _baseUrl;
          if (targetUserId != null && targetBaseUrl != null) {
            registerTokenToServer(
              fcmToken: newToken,
              baseUrl: targetBaseUrl,
              deviceId: deviceId ?? _deviceId,
              deviceType: deviceType ?? _deviceType,
            );
          }
        }
      });
    } catch (e) {
      debugPrint('View360 FCM onTokenRefresh subscription skipped/error: $e');
    }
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
  static Uri buildTokenRegistrationUri(String baseUrl) {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/api')) {
      return Uri.parse('$base/users/fcm-token');
    }
    return Uri.parse('$base/api/users/fcm-token');
  }

  /// Constructs the full URI for the `/api/users/register` endpoint.
  static Uri buildUserRegistrationUri(String baseUrl) {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/api')) {
      return Uri.parse('$base/users/register');
    }
    return Uri.parse('$base/api/users/register');
  }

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

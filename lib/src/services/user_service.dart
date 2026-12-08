import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/view360_call_exception.dart';
import '../models/user_registration_response.dart';
import 'user_storage.dart';

/// Service responsible for user registration (`POST /api/users/register`)
/// and persisting the registered user ID.
class UserService {
  final http.Client? _httpClient;
  http.Client? _internalClient;
  final UserStorage _storage;

  String? _baseUrl;
  String? _userId;

  UserService({
    http.Client? httpClient,
    UserStorage? storage,
    String? baseUrl,
    String? initialUserId,
  }) : _httpClient = httpClient,
       _storage = storage ?? UserStorage(initialUserId: initialUserId),
       _baseUrl = baseUrl,
       _userId = initialUserId;

  /// The currently cached or stored user ID.
  String? get userId => _storage.cachedUserId ?? _userId;

  /// The underlying [UserStorage] instance.
  UserStorage get storage => _storage;

  /// The configured API base URL.
  String? get baseUrl => _baseUrl;

  http.Client get _client {
    if (_httpClient != null) return _httpClient;
    return _internalClient ??= http.Client();
  }

  /// Sets or updates the service's base URL and user ID.
  void setConfig({String? baseUrl, String? userId}) {
    if (baseUrl != null) _baseUrl = baseUrl;
    if (userId != null) {
      _userId = userId;
      _storage.saveUserId(userId);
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

      final registeredId = parsedResponse.data?.id.trim();
      final isSuccess = response.statusCode >= 200 && response.statusCode < 300;
      final isExistingUserConflict =
          response.statusCode == 409 &&
          registeredId != null &&
          registeredId.isNotEmpty;

      if (isSuccess || isExistingUserConflict) {
        if (registeredId != null && registeredId.isNotEmpty && storeUserId) {
          _userId = registeredId;
          await _storage.saveUserId(registeredId);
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
      debugPrint('View360 user registration exception: $e\n$stackTrace');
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

  /// Static helper to register a user and optionally store the user ID in a single call.
  static Future<UserRegistrationResponse> register({
    required String baseUrl,
    required String name,
    required String email,
    http.Client? client,
    UserStorage? storage,
    bool storeUserId = true,
    bool throwOnError = false,
  }) async {
    final service = UserService(
      httpClient: client,
      storage: storage,
      baseUrl: baseUrl,
    );
    try {
      return await service.registerUser(
        name: name,
        email: email,
        baseUrl: baseUrl,
        storeUserId: storeUserId,
        throwOnError: throwOnError,
      );
    } finally {
      service.dispose();
    }
  }

  /// Loads the stored user ID from persistent storage into memory.
  Future<String?> loadStoredUserId() async {
    final id = await _storage.getUserId();
    if (id != null && id.isNotEmpty) {
      _userId = id;
    }
    return _userId;
  }

  /// Clears stored user ID from persistent storage and in-memory cache.
  Future<void> clearStoredUserId() async {
    _userId = null;
    await _storage.clear();
  }

  /// Disposes internal resources.
  void dispose() {
    _internalClient?.close();
    _internalClient = null;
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
}

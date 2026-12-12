import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/view360_call_exception.dart';
import '../models/call_accept_response.dart';
import '../models/call_end_response.dart';
import '../models/call_initiation_response.dart';
import '../models/call_model_utils.dart';
import '../models/call_status_response.dart';
import 'livekit_service.dart';
import 'user_storage.dart';

/// Service responsible for call lifecycle HTTP APIs:
/// - `POST /api/calls/initiate`
/// - `POST /api/calls/accept`
/// - `POST /api/calls/reject`
/// - `POST /api/calls/end`
/// - `POST /api/calls/cancel`
class CallService {
  final http.Client? _httpClient;
  final LiveKitService? _liveKitService;
  final UserStorage? _userStorage;
  http.Client? _internalClient;
  LiveKitService? _internalLiveKitService;
  String? _baseUrl;
  String? _userId;

  CallService({
    http.Client? httpClient,
    LiveKitService? liveKitService,
    UserStorage? userStorage,
    String? baseUrl,
    String? userId,
  }) : _httpClient = httpClient,
       _liveKitService = liveKitService,
       _userStorage = userStorage,
       _baseUrl = baseUrl,
       _userId = userId;

  /// The configured API base URL for call endpoints.
  String? get baseUrl => _baseUrl;

  /// The configured or cached user ID used for `x-user-id` authentication fallback.
  String? get userId => _userId ?? _userStorage?.cachedUserId;

  http.Client get _client {
    if (_httpClient != null) return _httpClient;
    return _internalClient ??= http.Client();
  }

  LiveKitService get _effectiveLiveKitService {
    if (_liveKitService != null) return _liveKitService;
    return _internalLiveKitService ??= LiveKitService(
      httpClient: _client,
      baseUrl: _baseUrl,
    );
  }

  /// Updates the configured backend API base URL and/or user ID.
  void setConfig({String? baseUrl, String? userId}) {
    if (baseUrl != null) {
      _baseUrl = baseUrl;
      _internalLiveKitService?.setConfig(baseUrl: baseUrl);
    }
    if (userId != null && userId.trim().isNotEmpty) {
      _userId = userId.trim();
    }
  }

  /// Initiates a call to [receiverId] via `POST /api/calls/initiate`.
  ///
  /// Uses [bearerToken] if provided, otherwise falls back to [userId] (via `x-user-id`)
  /// or the cached LiveKit token from [LiveKitService], or generates a new token via
  /// `POST /token` (`LiveKitService.buildTokenUri`) when [participantName] is available.
  ///
  /// Request body:
  /// ```json
  /// {
  ///   "receiverId": "9587"
  /// }
  /// ```
  Future<CallInitiationResponse> initiateCall({
    required String receiverId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    String? roomName,
    String? participantName,
    bool forceRefreshToken = false,
    bool throwOnError = false,
  }) async {
    final trimmedReceiverId = receiverId.trim();
    if (trimmedReceiverId.isEmpty) {
      const msg = 'Cannot initiate call: receiverId is empty.';
      _logApiStatus('initiate call', msg, level: 900);
      if (throwOnError) throw const View360CallException(msg);
      return const CallInitiationResponse(success: false, message: msg);
    }

    final effectiveBaseUrl =
        baseUrl ?? _baseUrl ?? _effectiveLiveKitService.baseUrl;
    if (effectiveBaseUrl == null || effectiveBaseUrl.trim().isEmpty) {
      const msg = 'Cannot initiate call: baseUrl is null or empty.';
      _logApiStatus('initiate call', msg, level: 900);
      if (throwOnError) throw const View360CallException(msg);
      return const CallInitiationResponse(success: false, message: msg);
    }

    try {
      final headers = await _resolveInitiateAuthHeaders(
        explicitToken: bearerToken,
        explicitUserId: userId,
        baseUrl: effectiveBaseUrl,
        receiverId: trimmedReceiverId,
        roomName: roomName,
        participantName: participantName,
        forceRefreshToken: forceRefreshToken,
      );

      final uri = buildInitiateCallUri(effectiveBaseUrl);
      _logApiStatus(
        'initiate call',
        'POST $uri | receiverId=$trimmedReceiverId | auth=${_describeAuthHeader(headers)}',
      );
      final response = await _client.post(
        uri,
        headers: headers,
        body: jsonEncode({'receiverId': trimmedReceiverId}),
      );

      final jsonResponse = decodeJsonMap(response.body);
      final parsedResponse = CallInitiationResponse.fromJson(
        jsonResponse,
        statusCode: response.statusCode,
      );

      final isSuccess = response.statusCode >= 200 && response.statusCode < 300;
      _logApiStatus(
        'initiate call',
        'POST $uri -> HTTP ${response.statusCode} | success=${parsedResponse.success} | message=${parsedResponse.message}${parsedResponse.data != null ? ' | callId=${parsedResponse.data!.callId} | status=${parsedResponse.data!.status} | roomName=${parsedResponse.data!.roomName}' : ''}',
        level: isSuccess ? 800 : 900,
      );

      if (isSuccess) {
        return parsedResponse;
      } else {
        final errorMsg = parsedResponse.message.isNotEmpty
            ? parsedResponse.message
            : 'Failed to initiate call. HTTP ${response.statusCode}: ${response.body}';
        if (throwOnError) {
          throw View360CallException(errorMsg, statusCode: response.statusCode);
        }
        return parsedResponse;
      }
    } catch (e, stackTrace) {
      _logApiStatus(
        'initiate call',
        'Exception: $e',
        level: 1000,
        error: e,
        stackTrace: stackTrace,
      );
      debugPrint('View360 call initiation exception: $e\n$stackTrace');
      if (throwOnError) {
        if (e is View360CallException) rethrow;
        throw View360CallException('Error initiating call: $e', cause: e);
      }
      return CallInitiationResponse(
        success: false,
        message: e is View360CallException
            ? e.message
            : 'Error initiating call: $e',
        statusCode: e is View360CallException ? e.statusCode : null,
      );
    }
  }

  /// Accepts a ringing call on behalf of the receiver via `POST /api/calls/accept`.
  ///
  /// Authenticates via [bearerToken] (`Authorization: Bearer <token|userId>`),
  /// [userId] (`x-user-id`), cached LiveKit token, or stored user ID.
  Future<CallAcceptResponse> acceptCall({
    required String callId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool throwOnError = false,
  }) {
    return _postCallAction<CallAcceptResponse>(
      callId: callId,
      endpointPath: '/calls/accept',
      actionName: 'accept call',
      bearerToken: bearerToken,
      userId: userId,
      baseUrl: baseUrl,
      throwOnError: throwOnError,
      parseResponse: (json, statusCode) =>
          CallAcceptResponse.fromJson(json, statusCode: statusCode),
      describeResponse: (res) =>
          'success=${res.success} | message=${res.message}${res.data != null ? ' | callId=${res.data!.callId} | status=${res.data!.status} | roomName=${res.data!.roomName}' : ''}',
      errorFactory: (message, statusCode) => CallAcceptResponse(
        success: false,
        message: message,
        statusCode: statusCode,
      ),
    );
  }

  /// Rejects a ringing call on behalf of the receiver via `POST /api/calls/reject`.
  ///
  /// Authenticates via [bearerToken] (`Authorization: Bearer <token|userId>`),
  /// [userId] (`x-user-id`), cached LiveKit token, or stored user ID.
  Future<CallRejectResponse> rejectCall({
    required String callId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool throwOnError = false,
  }) {
    return _postCallAction<CallRejectResponse>(
      callId: callId,
      endpointPath: '/calls/reject',
      actionName: 'reject call',
      bearerToken: bearerToken,
      userId: userId,
      baseUrl: baseUrl,
      throwOnError: throwOnError,
      parseResponse: (json, statusCode) =>
          CallStatusResponse.fromJson(json, statusCode: statusCode),
      describeResponse: (res) =>
          'success=${res.success} | message=${res.message}${res.data != null ? ' | callId=${res.data!.callId} | status=${res.data!.status}' : ''}',
      errorFactory: (message, statusCode) => CallStatusResponse(
        success: false,
        message: message,
        statusCode: statusCode,
      ),
    );
  }

  /// Ends an active (accepted) call via `POST /api/calls/end`.
  ///
  /// Authorized for either call participant (`callerId` or `receiverId`).
  /// Authenticates via [bearerToken] (`Authorization: Bearer <token|userId>`),
  /// [userId] (`x-user-id`), cached LiveKit token, or stored user ID.
  Future<CallEndResponse> endCall({
    required String callId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool throwOnError = false,
  }) {
    return _postCallAction<CallEndResponse>(
      callId: callId,
      endpointPath: '/calls/end',
      actionName: 'end call',
      bearerToken: bearerToken,
      userId: userId,
      baseUrl: baseUrl,
      throwOnError: throwOnError,
      parseResponse: (json, statusCode) =>
          CallEndResponse.fromJson(json, statusCode: statusCode),
      describeResponse: (res) =>
          'success=${res.success} | message=${res.message}${res.data != null ? ' | callId=${res.data!.callId} | status=${res.data!.status} | duration=${res.data!.duration}' : ''}',
      errorFactory: (message, statusCode) => CallEndResponse(
        success: false,
        message: message,
        statusCode: statusCode,
      ),
    );
  }

  /// Cancels an unanswered (ringing) call on behalf of the caller via `POST /api/calls/cancel`.
  ///
  /// Authenticates via [bearerToken] (`Authorization: Bearer <token|userId>`),
  /// [userId] (`x-user-id`), cached LiveKit token, or stored user ID.
  Future<CallCancelResponse> cancelCall({
    required String callId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool throwOnError = false,
  }) {
    return _postCallAction<CallCancelResponse>(
      callId: callId,
      endpointPath: '/calls/cancel',
      actionName: 'cancel call',
      bearerToken: bearerToken,
      userId: userId,
      baseUrl: baseUrl,
      throwOnError: throwOnError,
      parseResponse: (json, statusCode) =>
          CallStatusResponse.fromJson(json, statusCode: statusCode),
      describeResponse: (res) =>
          'success=${res.success} | message=${res.message}${res.data != null ? ' | callId=${res.data!.callId} | status=${res.data!.status}' : ''}',
      errorFactory: (message, statusCode) => CallStatusResponse(
        success: false,
        message: message,
        statusCode: statusCode,
      ),
    );
  }

  Future<T> _postCallAction<T>({
    required String callId,
    required String endpointPath,
    required String actionName,
    required T Function(Map<String, dynamic> json, int? statusCode)
    parseResponse,
    required String Function(T response) describeResponse,
    required T Function(String message, int? statusCode) errorFactory,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool throwOnError = false,
  }) async {
    final trimmedCallId = callId.trim();
    if (trimmedCallId.isEmpty) {
      final msg = 'Cannot $actionName: callId is empty.';
      _logApiStatus(actionName, msg, level: 900);
      if (throwOnError) throw View360CallException(msg);
      return errorFactory(msg, null);
    }

    final effectiveBaseUrl = baseUrl ?? _baseUrl ?? _liveKitService?.baseUrl;
    if (effectiveBaseUrl == null || effectiveBaseUrl.trim().isEmpty) {
      final msg = 'Cannot $actionName: baseUrl is null or empty.';
      _logApiStatus(actionName, msg, level: 900);
      if (throwOnError) throw View360CallException(msg);
      return errorFactory(msg, null);
    }

    try {
      final headers = await _resolveAuthHeaders(
        explicitBearerToken: bearerToken,
        explicitUserId: userId,
        actionName: actionName,
      );

      final uri = _buildEndpointUri(effectiveBaseUrl, endpointPath);
      _logApiStatus(
        actionName,
        'POST $uri | callId=$trimmedCallId | auth=${_describeAuthHeader(headers)}',
      );
      final response = await _client.post(
        uri,
        headers: headers,
        body: jsonEncode({'callId': trimmedCallId}),
      );

      final jsonResponse = decodeJsonMap(response.body);
      final parsed = parseResponse(jsonResponse, response.statusCode);
      final isSuccess = response.statusCode >= 200 && response.statusCode < 300;
      _logApiStatus(
        actionName,
        'POST $uri -> HTTP ${response.statusCode} | ${describeResponse(parsed)}',
        level: isSuccess ? 800 : 900,
      );

      if (isSuccess) {
        return parsed;
      }

      final serverMessage = extractResponseMessage(jsonResponse);
      final errorMsg = serverMessage.isNotEmpty
          ? serverMessage
          : 'Failed to $actionName. HTTP ${response.statusCode}: ${response.body}';

      if (throwOnError) {
        throw View360CallException(errorMsg, statusCode: response.statusCode);
      }
      if (serverMessage.isEmpty) {
        return errorFactory(errorMsg, response.statusCode);
      }
      return parsed;
    } catch (e, stackTrace) {
      _logApiStatus(
        actionName,
        'Exception: $e',
        level: 1000,
        error: e,
        stackTrace: stackTrace,
      );
      debugPrint('View360 $actionName exception: $e\n$stackTrace');
      if (throwOnError) {
        if (e is View360CallException) rethrow;
        throw View360CallException('Error during $actionName: $e', cause: e);
      }
      return errorFactory(
        e is View360CallException ? e.message : 'Error during $actionName: $e',
        e is View360CallException ? e.statusCode : null,
      );
    }
  }

  String _describeAuthHeader(Map<String, String> headers) {
    if (headers.containsKey('Authorization')) return 'Bearer';
    if (headers.containsKey('x-user-id')) {
      return 'x-user-id(${headers['x-user-id']})';
    }
    return 'none';
  }

  void _logApiStatus(
    String actionName,
    String details, {
    int level = 800,
    Object? error,
    StackTrace? stackTrace,
  }) {
    developer.log(
      '[$actionName] $details',
      name: 'View360Call.CallService',
      level: level,
      error: error,
      stackTrace: stackTrace,
    );
  }

  Future<Map<String, String>> _resolveAuthHeaders({
    String? explicitBearerToken,
    String? explicitUserId,
    required String actionName,
  }) async {
    final headers = <String, String>{'Content-Type': 'application/json'};

    final trimmedToken = explicitBearerToken?.trim();
    if (trimmedToken != null && trimmedToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $trimmedToken';
      return headers;
    }

    final trimmedUserId = explicitUserId?.trim();
    if (trimmedUserId != null && trimmedUserId.isNotEmpty) {
      headers['x-user-id'] = trimmedUserId;
      return headers;
    }

    final cachedToken = _liveKitService?.cachedToken?.trim();
    if (cachedToken != null && cachedToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $cachedToken';
      return headers;
    }

    final storedUserId = await _resolveStoredUserId();
    if (storedUserId != null && storedUserId.isNotEmpty) {
      headers['x-user-id'] = storedUserId;
      return headers;
    }

    throw View360CallException(
      'Cannot $actionName: missing authentication credentials (provide bearerToken or userId).',
    );
  }

  Future<Map<String, String>> _resolveInitiateAuthHeaders({
    required String? explicitToken,
    required String? explicitUserId,
    required String baseUrl,
    required String receiverId,
    required String? roomName,
    required String? participantName,
    required bool forceRefreshToken,
  }) async {
    final headers = <String, String>{'Content-Type': 'application/json'};

    final trimmedExplicit = explicitToken?.trim();
    if (trimmedExplicit != null && trimmedExplicit.isNotEmpty) {
      headers['Authorization'] = 'Bearer $trimmedExplicit';
      return headers;
    }

    final trimmedUserId = explicitUserId?.trim();
    if (trimmedUserId != null && trimmedUserId.isNotEmpty) {
      headers['x-user-id'] = trimmedUserId;
      return headers;
    }

    final liveKit = _effectiveLiveKitService;
    final cached = liveKit.cachedToken?.trim();
    if (!forceRefreshToken && cached != null && cached.isNotEmpty) {
      headers['Authorization'] = 'Bearer $cached';
      return headers;
    }

    final effectiveParticipant = participantName?.trim();
    if (effectiveParticipant != null && effectiveParticipant.isNotEmpty) {
      final effectiveRoom = (roomName != null && roomName.trim().isNotEmpty)
          ? roomName.trim()
          : 'call-$receiverId';

      final tokenResponse = await liveKit.genLiveKitToken(
        roomName: effectiveRoom,
        participantName: effectiveParticipant,
        baseUrl: baseUrl,
      );
      headers['Authorization'] = 'Bearer ${tokenResponse.token}';
      return headers;
    }

    final storedUserId = await _resolveStoredUserId();
    if (storedUserId != null && storedUserId.isNotEmpty) {
      headers['x-user-id'] = storedUserId;
      return headers;
    }

    throw const View360CallException(
      'Cannot initiate call: no LiveKit bearer token available and participantName is missing to generate one.',
    );
  }

  Future<String?> _resolveStoredUserId() async {
    final configured = _userId?.trim();
    if (configured != null && configured.isNotEmpty) {
      return configured;
    }
    final stored = (await _userStorage?.getUserId())?.trim();
    if (stored != null && stored.isNotEmpty) {
      _userId = stored;
      return stored;
    }
    return null;
  }

  static Future<T> _withTemporaryService<T>({
    required String baseUrl,
    http.Client? client,
    LiveKitService? liveKitService,
    UserStorage? userStorage,
    String? userId,
    required Future<T> Function(CallService service) run,
  }) async {
    final service = CallService(
      httpClient: client,
      liveKitService: liveKitService,
      userStorage: userStorage,
      baseUrl: baseUrl,
      userId: userId,
    );
    try {
      return await run(service);
    } finally {
      service.dispose();
    }
  }

  /// Static helper to initiate a call via `POST /api/calls/initiate` in a single call.
  static Future<CallInitiationResponse> initiate({
    required String baseUrl,
    required String receiverId,
    String? bearerToken,
    String? userId,
    String? roomName,
    String? participantName,
    http.Client? client,
    LiveKitService? liveKitService,
    UserStorage? userStorage,
    bool forceRefreshToken = false,
    bool throwOnError = false,
  }) {
    return _withTemporaryService(
      baseUrl: baseUrl,
      client: client,
      liveKitService: liveKitService,
      userStorage: userStorage,
      userId: userId,
      run: (service) => service.initiateCall(
        receiverId: receiverId,
        bearerToken: bearerToken,
        userId: userId,
        baseUrl: baseUrl,
        roomName: roomName,
        participantName: participantName,
        forceRefreshToken: forceRefreshToken,
        throwOnError: throwOnError,
      ),
    );
  }

  /// Static helper to accept a call via `POST /api/calls/accept` in a single call.
  static Future<CallAcceptResponse> accept({
    required String baseUrl,
    required String callId,
    String? bearerToken,
    String? userId,
    http.Client? client,
    LiveKitService? liveKitService,
    UserStorage? userStorage,
    bool throwOnError = false,
  }) {
    return _withTemporaryService(
      baseUrl: baseUrl,
      client: client,
      liveKitService: liveKitService,
      userStorage: userStorage,
      userId: userId,
      run: (service) => service.acceptCall(
        callId: callId,
        bearerToken: bearerToken,
        userId: userId,
        baseUrl: baseUrl,
        throwOnError: throwOnError,
      ),
    );
  }

  /// Static helper to reject a call via `POST /api/calls/reject` in a single call.
  static Future<CallRejectResponse> reject({
    required String baseUrl,
    required String callId,
    String? bearerToken,
    String? userId,
    http.Client? client,
    LiveKitService? liveKitService,
    UserStorage? userStorage,
    bool throwOnError = false,
  }) {
    return _withTemporaryService(
      baseUrl: baseUrl,
      client: client,
      liveKitService: liveKitService,
      userStorage: userStorage,
      userId: userId,
      run: (service) => service.rejectCall(
        callId: callId,
        bearerToken: bearerToken,
        userId: userId,
        baseUrl: baseUrl,
        throwOnError: throwOnError,
      ),
    );
  }

  /// Static helper to end a call via `POST /api/calls/end` in a single call.
  static Future<CallEndResponse> end({
    required String baseUrl,
    required String callId,
    String? bearerToken,
    String? userId,
    http.Client? client,
    LiveKitService? liveKitService,
    UserStorage? userStorage,
    bool throwOnError = false,
  }) {
    return _withTemporaryService(
      baseUrl: baseUrl,
      client: client,
      liveKitService: liveKitService,
      userStorage: userStorage,
      userId: userId,
      run: (service) => service.endCall(
        callId: callId,
        bearerToken: bearerToken,
        userId: userId,
        baseUrl: baseUrl,
        throwOnError: throwOnError,
      ),
    );
  }

  /// Static helper to cancel a call via `POST /api/calls/cancel` in a single call.
  static Future<CallCancelResponse> cancel({
    required String baseUrl,
    required String callId,
    String? bearerToken,
    String? userId,
    http.Client? client,
    LiveKitService? liveKitService,
    UserStorage? userStorage,
    bool throwOnError = false,
  }) {
    return _withTemporaryService(
      baseUrl: baseUrl,
      client: client,
      liveKitService: liveKitService,
      userStorage: userStorage,
      userId: userId,
      run: (service) => service.cancelCall(
        callId: callId,
        bearerToken: bearerToken,
        userId: userId,
        baseUrl: baseUrl,
        throwOnError: throwOnError,
      ),
    );
  }

  static Uri _buildEndpointUri(String baseUrl, String endpointPath) {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final normalizedPath = endpointPath.startsWith('/')
        ? endpointPath
        : '/$endpointPath';
    if (base.endsWith('/api')) {
      return Uri.parse('$base$normalizedPath');
    }
    return Uri.parse('$base/api$normalizedPath');
  }

  /// Constructs the full URI for the `/api/calls/initiate` endpoint.
  static Uri buildInitiateCallUri(String baseUrl) =>
      _buildEndpointUri(baseUrl, '/calls/initiate');

  /// Constructs the full URI for the `/api/calls/accept` endpoint.
  static Uri buildAcceptCallUri(String baseUrl) =>
      _buildEndpointUri(baseUrl, '/calls/accept');

  /// Constructs the full URI for the `/api/calls/reject` endpoint.
  static Uri buildRejectCallUri(String baseUrl) =>
      _buildEndpointUri(baseUrl, '/calls/reject');

  /// Constructs the full URI for the `/api/calls/end` endpoint.
  static Uri buildEndCallUri(String baseUrl) =>
      _buildEndpointUri(baseUrl, '/calls/end');

  /// Constructs the full URI for the `/api/calls/cancel` endpoint.
  static Uri buildCancelCallUri(String baseUrl) =>
      _buildEndpointUri(baseUrl, '/calls/cancel');

  /// Disposes internal resources created by this service.
  void dispose() {
    _internalLiveKitService?.dispose();
    _internalLiveKitService = null;
    _internalClient?.close();
    _internalClient = null;
  }
}

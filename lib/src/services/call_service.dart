import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/view360_call_exception.dart';
import '../models/call_initiation_response.dart';
import 'livekit_service.dart';

/// Service responsible for initiating outgoing calls via `POST /api/calls/initiate`.
class CallService {
  final http.Client? _httpClient;
  final LiveKitService? _liveKitService;
  http.Client? _internalClient;
  LiveKitService? _internalLiveKitService;
  String? _baseUrl;

  CallService({
    http.Client? httpClient,
    LiveKitService? liveKitService,
    String? baseUrl,
  }) : _httpClient = httpClient,
       _liveKitService = liveKitService,
       _baseUrl = baseUrl;

  /// The configured API base URL for call initiation.
  String? get baseUrl => _baseUrl;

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

  /// Updates the configured backend API base URL.
  void setConfig({String? baseUrl}) {
    if (baseUrl != null) {
      _baseUrl = baseUrl;
      _internalLiveKitService?.setConfig(baseUrl: baseUrl);
    }
  }

  /// Initiates a call to [receiverId] via `POST /api/calls/initiate`.
  ///
  /// Uses [bearerToken] if provided, otherwise falls back to the cached LiveKit
  /// token from [LiveKitService], or generates a new token via `POST /token`
  /// (`LiveKitService.buildTokenUri`) when [participantName] is available.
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
    String? baseUrl,
    String? roomName,
    String? participantName,
    bool forceRefreshToken = false,
    bool throwOnError = false,
  }) async {
    final trimmedReceiverId = receiverId.trim();
    if (trimmedReceiverId.isEmpty) {
      const msg = 'Cannot initiate call: receiverId is empty.';
      if (throwOnError) throw const View360CallException(msg);
      return const CallInitiationResponse(success: false, message: msg);
    }

    final effectiveBaseUrl =
        baseUrl ?? _baseUrl ?? _effectiveLiveKitService.baseUrl;
    if (effectiveBaseUrl == null || effectiveBaseUrl.trim().isEmpty) {
      const msg = 'Cannot initiate call: baseUrl is null or empty.';
      if (throwOnError) throw const View360CallException(msg);
      return const CallInitiationResponse(success: false, message: msg);
    }

    try {
      final token = await _resolveBearerToken(
        explicitToken: bearerToken,
        baseUrl: effectiveBaseUrl,
        receiverId: trimmedReceiverId,
        roomName: roomName,
        participantName: participantName,
        forceRefreshToken: forceRefreshToken,
      );

      final uri = buildInitiateCallUri(effectiveBaseUrl);
      final response = await _client.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'receiverId': trimmedReceiverId}),
      );

      Map<String, dynamic> jsonResponse = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          jsonResponse = decoded;
        }
      } catch (_) {}

      final parsedResponse = CallInitiationResponse.fromJson(
        jsonResponse,
        statusCode: response.statusCode,
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return parsedResponse;
      } else {
        final errorMsg = parsedResponse.message.isNotEmpty
            ? parsedResponse.message
            : 'Failed to initiate call. HTTP ${response.statusCode}: ${response.body}';
        if (throwOnError) {
          throw View360CallException(errorMsg);
        }
        return parsedResponse;
      }
    } catch (e, stackTrace) {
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
      );
    }
  }

  Future<String> _resolveBearerToken({
    required String? explicitToken,
    required String baseUrl,
    required String receiverId,
    required String? roomName,
    required String? participantName,
    required bool forceRefreshToken,
  }) async {
    final trimmedExplicit = explicitToken?.trim();
    if (trimmedExplicit != null && trimmedExplicit.isNotEmpty) {
      return trimmedExplicit;
    }

    final liveKit = _effectiveLiveKitService;
    final cached = liveKit.cachedToken?.trim();
    if (!forceRefreshToken && cached != null && cached.isNotEmpty) {
      return cached;
    }

    final effectiveParticipant = participantName?.trim();
    if (effectiveParticipant == null || effectiveParticipant.isEmpty) {
      throw const View360CallException(
        'Cannot initiate call: no LiveKit bearer token available and participantName is missing to generate one.',
      );
    }

    final effectiveRoom = (roomName != null && roomName.trim().isNotEmpty)
        ? roomName.trim()
        : 'call-$receiverId';

    final tokenResponse = await liveKit.genLiveKitToken(
      roomName: effectiveRoom,
      participantName: effectiveParticipant,
      baseUrl: baseUrl,
    );
    return tokenResponse.token;
  }

  /// Static helper to initiate a call via `POST /api/calls/initiate` in a single call.
  static Future<CallInitiationResponse> initiate({
    required String baseUrl,
    required String receiverId,
    String? bearerToken,
    String? roomName,
    String? participantName,
    http.Client? client,
    LiveKitService? liveKitService,
    bool forceRefreshToken = false,
    bool throwOnError = false,
  }) async {
    final service = CallService(
      httpClient: client,
      liveKitService: liveKitService,
      baseUrl: baseUrl,
    );
    try {
      return await service.initiateCall(
        receiverId: receiverId,
        bearerToken: bearerToken,
        baseUrl: baseUrl,
        roomName: roomName,
        participantName: participantName,
        forceRefreshToken: forceRefreshToken,
        throwOnError: throwOnError,
      );
    } finally {
      service.dispose();
    }
  }

  /// Constructs the full URI for the `/api/calls/initiate` endpoint.
  static Uri buildInitiateCallUri(String baseUrl) {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/api')) {
      return Uri.parse('$base/calls/initiate');
    }
    return Uri.parse('$base/api/calls/initiate');
  }

  /// Disposes internal resources created by this service.
  void dispose() {
    _internalLiveKitService?.dispose();
    _internalLiveKitService = null;
    _internalClient?.close();
    _internalClient = null;
  }
}

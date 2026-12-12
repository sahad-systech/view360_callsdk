import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart';

import '../core/view360_call_exception.dart';
import '../models/livekit_token_response.dart';

/// Service responsible for generating LiveKit access tokens (`POST /token`)
/// and managing LiveKit room connectivity and audio controls.
class LiveKitService {
  static const ConnectOptions _defaultConnectOptions = ConnectOptions(
    timeouts: Timeouts(
      connection: Duration(seconds: 25),
      debounce: Duration(milliseconds: 20),
      publish: Duration(seconds: 15),
      subscribe: Duration(seconds: 15),
      peerConnection: Duration(seconds: 20),
      iceRestart: Duration(seconds: 15),
    ),
  );

  final http.Client? _httpClient;
  final ConnectOptions _connectOptions;
  http.Client? _internalClient;
  String? _baseUrl;
  LiveKitTokenResponse? _lastTokenResponse;

  Room? _room;

  LiveKitService({
    http.Client? httpClient,
    String? baseUrl,
    ConnectOptions? connectOptions,
  }) : _httpClient = httpClient,
       _baseUrl = baseUrl,
       _connectOptions = connectOptions ?? _defaultConnectOptions;

  Room? get room => _room;

  String? get baseUrl => _baseUrl;

  /// The most recent token response returned by [genLiveKitToken].
  LiveKitTokenResponse? get lastTokenResponse => _lastTokenResponse;

  /// The cached LiveKit JWT token from the most recent [genLiveKitToken] call.
  String? get cachedToken => _lastTokenResponse?.token;

  /// The cached LiveKit WebSocket server URL from the most recent [genLiveKitToken] call.
  String? get cachedServerUrl => _lastTokenResponse?.serverUrl;

  bool get isConnected => _room?.connectionState == ConnectionState.connected;

  bool get isSpeakerOn => AudioManager.instance.isSpeakerOutputPreferred;

  http.Client get _client {
    if (_httpClient != null) return _httpClient;
    return _internalClient ??= http.Client();
  }

  /// Updates the configured backend API base URL for token generation.
  void setConfig({String? baseUrl}) {
    if (baseUrl != null) _baseUrl = baseUrl;
  }

  /// Generates a LiveKit room token via `POST /token`.
  ///
  /// Request body:
  /// ```json
  /// {
  ///   "roomName": "demo",
  ///   "participantName": "usera"
  /// }
  /// ```
  ///
  /// Response:
  /// ```json
  /// {
  ///   "serverUrl": "wss://51.170.91.54:7883",
  ///   "participantName": "usera",
  ///   "roomName": "demo",
  ///   "token": "eyJ6A09F4lJiL29qpXo"
  /// }
  /// ```
  Future<LiveKitTokenResponse> genLiveKitToken({
    required String roomName,
    required String participantName,
    String? baseUrl,
  }) async {
    final effectiveBaseUrl = baseUrl ?? _baseUrl;
    if (effectiveBaseUrl == null || effectiveBaseUrl.trim().isEmpty) {
      throw const View360CallException(
        'Cannot generate LiveKit token: baseUrl is null or empty.',
      );
    }

    final trimmedRoom = roomName.trim();
    if (trimmedRoom.isEmpty) {
      throw const View360CallException(
        'Cannot generate LiveKit token: roomName is empty.',
      );
    }

    final trimmedParticipant = participantName.trim();
    if (trimmedParticipant.isEmpty) {
      throw const View360CallException(
        'Cannot generate LiveKit token: participantName is empty.',
      );
    }

    try {
      final uri = buildTokenUri(effectiveBaseUrl);
      final body = <String, dynamic>{
        'roomName': trimmedRoom,
        'participantName': trimmedParticipant,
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

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final parsed = LiveKitTokenResponse.fromJson(
          jsonResponse,
          statusCode: response.statusCode,
        );
        if (!parsed.hasToken) {
          throw View360CallException(
            'LiveKit token response did not include a valid token. Body: ${response.body}',
          );
        }
        _lastTokenResponse = parsed;
        return parsed;
      } else {
        final serverMessage =
            (jsonResponse['message'] ?? jsonResponse['error'] ?? '')
                .toString();
        final errorMsg = serverMessage.isNotEmpty
            ? serverMessage
            : 'Failed to generate LiveKit token. HTTP ${response.statusCode}: ${response.body}';
        throw View360CallException(errorMsg);
      }
    } catch (e, stackTrace) {
      debugPrint('View360 LiveKit token generation exception: $e\n$stackTrace');
      if (e is View360CallException) rethrow;
      throw View360CallException(
        'Error generating LiveKit token: $e',
        cause: e,
      );
    }
  }

  /// Static helper to generate a LiveKit token in a single call.
  static Future<LiveKitTokenResponse> generateToken({
    required String baseUrl,
    required String roomName,
    required String participantName,
    http.Client? client,
  }) async {
    final service = LiveKitService(httpClient: client, baseUrl: baseUrl);
    try {
      return await service.genLiveKitToken(
        roomName: roomName,
        participantName: participantName,
        baseUrl: baseUrl,
      );
    } finally {
      service.dispose();
    }
  }

  /// Constructs the full URI for the `/token` endpoint.
  static Uri buildTokenUri(String baseUrl) {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/token')) {
      return Uri.parse(base);
    }
    return Uri.parse('$base/token');
  }

  /// Derives an HTTP base URL from a LiveKit WebSocket server URL.
  static String? deriveHttpBaseUrl(String serverUrl) {
    var url = serverUrl.trim();
    if (url.isEmpty) return null;
    if (url.startsWith('wss://')) {
      url = 'https://${url.substring(6)}';
    } else if (url.startsWith('ws://')) {
      url = 'http://${url.substring(5)}';
    }
    return url.replaceAll(RegExp(r'/+$'), '');
  }

  Future<void> connect({
    required String serverUrl,
    required String token,
  }) async {
    if (_room != null) {
      throw const View360CallException(
        'A LiveKit room is already initialized.',
      );
    }

    final effectiveServerUrl = serverUrl.trim();
    final effectiveToken = token.trim();
    debugPrint('[LiveKitService] Connecting to serverUrl=$effectiveServerUrl');

    final room = Room();
    _room = room;

    try {
      await room.connect(
        effectiveServerUrl,
        effectiveToken,
        connectOptions: _connectOptions,
      );
    } catch (error, stackTrace) {
      debugPrint(
        '[LiveKitService] Failure occurred during room.connect(serverUrl=$effectiveServerUrl): $error\n$stackTrace',
      );

      await _safeDisconnect(room);

      throw View360CallException(
        'Failed during room.connect(): $error',
        cause: error,
      );
    }

    try {
      await room.localParticipant?.setMicrophoneEnabled(true);
    } catch (error, stackTrace) {
      debugPrint(
        '[LiveKitService] Failure occurred during microphone initialization: $error\n$stackTrace',
      );

      await _safeDisconnect(room);

      throw View360CallException(
        'Failed during microphone initialization: $error',
        cause: error,
      );
    }
  }

  Future<void> mute() async {
    final participant = _room?.localParticipant;

    if (participant == null) {
      throw const View360CallException('Not connected to a LiveKit room.');
    }

    await participant.setMicrophoneEnabled(false);
  }

  Future<void> unmute() async {
    final participant = _room?.localParticipant;

    if (participant == null) {
      throw const View360CallException('Not connected to a LiveKit room.');
    }

    await participant.setMicrophoneEnabled(true);
  }

  Future<void> setSpeakerOn(bool enabled, {bool force = false}) async {
    if (_room == null) {
      throw const View360CallException('Not connected to a LiveKit room.');
    }

    try {
      await AudioManager.instance.setSpeakerOutputPreferred(
        enabled,
        force: force,
      );
    } catch (error, stackTrace) {
      debugPrint('[LiveKitService] Failed to set speaker: $error\n$stackTrace');
      throw View360CallException(
        'Failed to set speaker to $enabled: $error',
        cause: error,
      );
    }
  }

  Future<void> setSpeakerphoneOn(bool enabled, {bool force = false}) =>
      setSpeakerOn(enabled, force: force);

  Future<void> enableSpeaker({bool force = false}) =>
      setSpeakerOn(true, force: force);

  Future<void> disableSpeaker() => setSpeakerOn(false);

  Future<void> disconnect() async {
    final room = _room;

    if (room == null) return;

    _room = null;
    await room.disconnect();
  }

  Future<void> _safeDisconnect(Room room) async {
    _room = null;
    try {
      await room.disconnect();
    } catch (disconnectError, disconnectStackTrace) {
      debugPrint(
        '[LiveKitService] Error while disconnecting room after failure: $disconnectError\n$disconnectStackTrace',
      );
    }
  }

  /// Disposes internal resources such as the HTTP client.
  void dispose() {
    _internalClient?.close();
    _internalClient = null;
  }
}

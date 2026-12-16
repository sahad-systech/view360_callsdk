import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/view360_call_exception.dart';
import '../models/livekit_token_response.dart';

/// Room connectivity changes emitted by [LiveKitService.connectionEvents].
enum LiveKitConnectionEvent {
  /// The room lost its connection and LiveKit is trying to resume it.
  reconnecting,

  /// The room connection was resumed.
  reconnected,

  /// The room disconnected without [LiveKitService.disconnect] being called
  /// (remote hang-up, server closed the room, unrecoverable network loss).
  disconnected,
}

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

  static const RoomOptions _defaultRoomOptions = RoomOptions(
    defaultAudioOutputOptions: AudioOutputOptions(speakerOn: true),
    defaultAudioCaptureOptions: AudioCaptureOptions(
      echoCancellation: true,
      noiseSuppression: true,
      autoGainControl: true,
    ),
    defaultAudioPublishOptions: AudioPublishOptions(dtx: false, red: true),
  );

  static bool _liveKitInitialized = false;

  final http.Client? _httpClient;
  final ConnectOptions _connectOptions;
  final RoomOptions _roomOptions;
  http.Client? _internalClient;
  String? _baseUrl;
  LiveKitTokenResponse? _lastTokenResponse;

  Room? _room;
  EventsListener<RoomEvent>? _roomListener;
  final StreamController<LiveKitConnectionEvent> _connectionEvents =
      StreamController<LiveKitConnectionEvent>.broadcast();

  LiveKitService({
    http.Client? httpClient,
    String? baseUrl,
    ConnectOptions? connectOptions,
    RoomOptions? roomOptions,
  }) : _httpClient = httpClient,
       _baseUrl = baseUrl,
       _connectOptions = connectOptions ?? _defaultConnectOptions,
       _roomOptions = roomOptions ?? _defaultRoomOptions;

  Room? get room => _room;

  /// Connectivity changes of the active room that were not caused by calling
  /// [disconnect]. Used by the controller to keep its state in sync.
  Stream<LiveKitConnectionEvent> get connectionEvents =>
      _connectionEvents.stream;

  void _emitConnectionEvent(LiveKitConnectionEvent event) {
    if (!_connectionEvents.isClosed) _connectionEvents.add(event);
  }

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

  /// Forgets the cached token response (used on logout so the previous
  /// user's room token is never reused as an API credential).
  void clearCachedToken() {
    _lastTokenResponse = null;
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
  ///
  /// When [cacheResult] is true (default) the response becomes
  /// [lastTokenResponse] / [cachedToken] / [cachedServerUrl].
  Future<LiveKitTokenResponse> genLiveKitToken({
    required String roomName,
    required String participantName,
    String? baseUrl,
    bool cacheResult = true,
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
        if (cacheResult) _lastTokenResponse = parsed;
        return parsed;
      } else {
        final serverMessage =
            (jsonResponse['message'] ?? jsonResponse['error'] ?? '').toString();
        final errorMsg = serverMessage.isNotEmpty
            ? serverMessage
            : 'Failed to generate LiveKit token. HTTP ${response.statusCode}: ${response.body}';
        throw View360CallException(errorMsg, statusCode: response.statusCode);
      }
    } catch (e) {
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

  Future<void> _ensureLiveKitInitialized() async {
    if (_liveKitInitialized) return;
    try {
      // ignore: experimental_member_use
      await LiveKitClient.initialize(
        // ignore: experimental_member_use
        initialAudioSessionOptions: const AudioSessionOptions.communication(),
      );
      _liveKitInitialized = true;
    } catch (_) {}
  }

  Future<void> _ensureMicrophonePermission() async {
    if (kIsWeb) return;
    try {
      var status = await Permission.microphone.status;
      if (!status.isGranted) {
        status = await Permission.microphone.request();
      }
      if (status.isDenied ||
          status.isPermanentlyDenied ||
          status.isRestricted) {
        throw View360CallException(
          'Microphone permission not granted ($status). Enable microphone access to transmit audio.',
        );
      }
    } on View360CallException {
      rethrow;
    } catch (error) {
      // Some platforms/tests do not implement permission_handler; let LiveKit handle capture directly.
    }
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

    await _ensureLiveKitInitialized();
    await _ensureMicrophonePermission();

    final room = Room(roomOptions: _roomOptions);
    final listener = room.createListener();
    _room = room;
    _roomListener = listener;
    _attachRoomDiagnostics(room, listener);

    try {
      await room.connect(
        effectiveServerUrl,
        effectiveToken,
        connectOptions: _connectOptions,
      );
    } catch (error) {
      await _safeDisconnect(room, listener);

      throw View360CallException(
        'Failed during room.connect(): $error',
        cause: error,
      );
    }

    final permissions = room.localParticipant?.permissions;
    if (permissions != null && !permissions.canPublish) {
      const msg =
          'LiveKit token does not allow publishing (canPublish=false). Cannot enable microphone.';
      await _safeDisconnect(room, listener);
      throw const View360CallException(msg);
    }

    await _startAudioPlayback(room);
    await _startExistingRemoteAudioTracks(room);

    try {
      final micPub = await room.localParticipant?.setMicrophoneEnabled(true);
      if (micPub != null && micPub.muted) {
        await micPub.unmute();
      }
    } catch (error) {
      await _safeDisconnect(room, listener);

      throw View360CallException(
        'Failed during microphone initialization: $error',
        cause: error,
      );
    }

    await _applySpeakerRoutingAfterConnect();
  }

  void _attachRoomDiagnostics(Room room, EventsListener<RoomEvent> listener) {
    listener
      ..on<TrackSubscribedEvent>((event) async {
        final track = event.track;
        if (track is RemoteAudioTrack) {
          try {
            await track.start();
            if (!room.canPlaybackAudio) {
              await room.startAudio();
            }
          } catch (_) {}
        }
      })
      ..on<AudioPlaybackStatusChanged>((event) async {
        if (!event.isPlaying) {
          await _startAudioPlayback(room);
        }
      })
      ..on<RoomReconnectingEvent>((_) {
        if (identical(_room, room)) {
          _emitConnectionEvent(LiveKitConnectionEvent.reconnecting);
        }
      })
      ..on<RoomReconnectedEvent>((_) {
        if (identical(_room, room)) {
          _emitConnectionEvent(LiveKitConnectionEvent.reconnected);
        }
      })
      ..on<RoomDisconnectedEvent>((event) async {
        if (identical(_room, room)) {
          _room = null;
          _roomListener = null;
          _emitConnectionEvent(LiveKitConnectionEvent.disconnected);
          await listener.dispose();
          await room.dispose();
        }
      });
  }

  Future<void> _startAudioPlayback(Room room) async {
    try {
      await room.startAudio();
    } catch (_) {}
  }

  Future<void> _startExistingRemoteAudioTracks(Room room) async {
    for (final participant in room.remoteParticipants.values) {
      for (final pub in participant.audioTrackPublications) {
        final track = pub.track;
        if (track is RemoteAudioTrack) {
          try {
            await track.start();
          } catch (_) {}
        }
      }
    }
  }

  Future<void> _applySpeakerRoutingAfterConnect() async {
    if (!AudioManager.instance.canSwitchSpeakerphone) return;
    try {
      final preferred = AudioManager.instance.isSpeakerOutputPreferred;
      await AudioManager.instance.setSpeakerOutputPreferred(
        preferred,
        force: AudioManager.instance.isSpeakerOutputForced,
      );
    } catch (_) {}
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
    } catch (error) {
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
    final listener = _roomListener;

    if (room == null) return;

    _room = null;
    _roomListener = null;
    await listener?.dispose();
    await room.disconnect();
    await room.dispose();
  }

  Future<void> _safeDisconnect(
    Room room,
    EventsListener<RoomEvent>? listener,
  ) async {
    if (identical(_room, room)) {
      _room = null;
      _roomListener = null;
    }
    try {
      await listener?.dispose();
    } catch (_) {}
    try {
      await room.disconnect();
    } catch (_) {}
    try {
      await room.dispose();
    } catch (_) {}
  }

  /// Disposes internal resources such as the HTTP client.
  void dispose() {
    _connectionEvents.close();
    _internalClient?.close();
    _internalClient = null;
  }
}

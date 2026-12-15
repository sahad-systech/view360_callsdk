import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/view360_call_exception.dart';
import '../core/view360_logger.dart';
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
  static bool _liveKitLoggerAttached = false;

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

      _logStatus(
        'POST $uri | roomName=$trimmedRoom | participantName=$trimmedParticipant',
      );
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
        _logStatus(
          'POST $uri -> HTTP ${response.statusCode} | roomName=${parsed.roomName} | participantName=${parsed.participantName} | serverUrl=${parsed.serverUrl}',
        );
        return parsed;
      } else {
        final serverMessage =
            (jsonResponse['message'] ?? jsonResponse['error'] ?? '').toString();
        final errorMsg = serverMessage.isNotEmpty
            ? serverMessage
            : 'Failed to generate LiveKit token. HTTP ${response.statusCode}: ${response.body}';
        _logStatus(
          'POST $uri -> HTTP ${response.statusCode} | error=$errorMsg',
          level: 900,
        );
        throw View360CallException(errorMsg, statusCode: response.statusCode);
      }
    } catch (e, stackTrace) {
      _logStatus(
        'Token generation exception: $e',
        level: 1000,
        error: e,
        stackTrace: stackTrace,
      );
      View360Logger.debug(
        'View360 LiveKit token generation exception: $e\n$stackTrace',
      );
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
    if (!_liveKitLoggerAttached && kDebugMode) {
      _liveKitLoggerAttached = true;
      try {
        setLoggingLevel(LoggerLevel.kINFO);
        logger.onRecord.listen((record) {
          View360Logger.log(
            '[${record.level.name}] ${record.message}',
            name: 'View360Call.LiveKitSDK',
            level: record.level.value,
            error: record.error,
            stackTrace: record.stackTrace,
          );
        });
      } catch (_) {}
    }
    if (_liveKitInitialized) return;
    try {
      // ignore: experimental_member_use
      await LiveKitClient.initialize(
        // ignore: experimental_member_use
        initialAudioSessionOptions: const AudioSessionOptions.communication(),
      );
      _liveKitInitialized = true;
      _logStatus('LiveKitClient initialized with communication audio session.');
    } catch (error, stackTrace) {
      _logStatus(
        'LiveKitClient.initialize skipped/error: $error',
        level: 900,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _ensureMicrophonePermission() async {
    if (kIsWeb) return;
    try {
      var status = await Permission.microphone.status;
      if (!status.isGranted) {
        status = await Permission.microphone.request();
      }
      _logStatus('Microphone permission status: $status');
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
      _logStatus('Microphone permission check skipped: $error');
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
    View360Logger.debug(
      '[LiveKitService] Connecting to serverUrl=$effectiveServerUrl',
    );
    _logStatus(
      'Connecting to serverUrl=$effectiveServerUrl | ${_summarizeJwtClaims(effectiveToken)}',
    );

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
      _logStatus(
        'Connected to room="${room.name}" | localIdentity=${room.localParticipant?.identity} | canPublish=${room.localParticipant?.permissions.canPublish} | canPublishSources=${room.localParticipant?.permissions.canPublishSources} | canSubscribe=${room.localParticipant?.permissions.canSubscribe} | remoteParticipants=${room.remoteParticipants.length} | canPlaybackAudio=${room.canPlaybackAudio}',
      );
    } catch (error, stackTrace) {
      _logStatus(
        'room.connect failed (serverUrl=$effectiveServerUrl): $error',
        level: 1000,
        error: error,
        stackTrace: stackTrace,
      );
      View360Logger.debug(
        '[LiveKitService] Failure occurred during room.connect(serverUrl=$effectiveServerUrl): $error\n$stackTrace',
      );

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
      _logStatus(msg, level: 1000);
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
      _logStatus(
        'Local microphone enabled | sid=${micPub?.sid} | muted=${micPub?.muted} | trackActive=${micPub?.track?.isActive}',
      );
      if (micPub == null) {
        _logStatus(
          'Warning: setMicrophoneEnabled(true) returned null (no audio track published). Check participant token canPublish permissions.',
          level: 900,
        );
      }
    } catch (error, stackTrace) {
      _logStatus(
        'Microphone initialization failed (roomState=${room.connectionState}, canPublish=${room.localParticipant?.permissions.canPublish}, remoteParticipants=${room.remoteParticipants.length}): $error',
        level: 1000,
        error: error,
        stackTrace: stackTrace,
      );
      View360Logger.debug(
        '[LiveKitService] Failure occurred during microphone initialization: $error\n$stackTrace',
      );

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
      ..on<RoomConnectedEvent>((event) {
        _logStatus(
          'RoomConnectedEvent: room=${event.room.name} | remoteParticipants=${event.room.remoteParticipants.length}',
        );
      })
      ..on<ParticipantConnectedEvent>((event) {
        _logStatus(
          'ParticipantConnectedEvent: identity=${event.participant.identity} | audioPubs=${event.participant.audioTrackPublications.length}',
        );
      })
      ..on<ParticipantDisconnectedEvent>((event) {
        _logStatus(
          'ParticipantDisconnectedEvent: identity=${event.participant.identity}',
        );
      })
      ..on<LocalTrackPublishedEvent>((event) {
        _logStatus(
          'LocalTrackPublishedEvent: sid=${event.publication.sid} | source=${event.publication.source} | muted=${event.publication.muted}',
        );
      })
      ..on<TrackPublishedEvent>((event) {
        _logStatus(
          'Remote TrackPublishedEvent: participant=${event.participant.identity} | sid=${event.publication.sid} | kind=${event.publication.kind} | subscribed=${event.publication.subscribed}',
        );
      })
      ..on<TrackSubscribedEvent>((event) async {
        final track = event.track;
        _logStatus(
          'TrackSubscribedEvent: participant=${event.participant.identity} | kind=${track.kind} | sid=${track.sid} | muted=${track.muted} | active=${track.isActive}',
        );
        if (track is RemoteAudioTrack) {
          try {
            await track.start();
            if (!room.canPlaybackAudio) {
              await room.startAudio();
            }
          } catch (error, stackTrace) {
            _logStatus(
              'Error starting remote audio track ${track.sid}: $error',
              level: 900,
              error: error,
              stackTrace: stackTrace,
            );
          }
        }
      })
      ..on<TrackSubscriptionExceptionEvent>((event) {
        _logStatus(
          'TrackSubscriptionExceptionEvent: participant=${event.participant?.identity} | sid=${event.sid} | reason=${event.reason}',
          level: 1000,
        );
      })
      ..on<TrackMutedEvent>((event) {
        _logStatus(
          'TrackMutedEvent: participant=${event.participant.identity} | sid=${event.publication.sid} | kind=${event.publication.kind}',
        );
      })
      ..on<TrackUnmutedEvent>((event) {
        _logStatus(
          'TrackUnmutedEvent: participant=${event.participant.identity} | sid=${event.publication.sid} | kind=${event.publication.kind}',
        );
      })
      ..on<AudioPlaybackStatusChanged>((event) async {
        _logStatus(
          'AudioPlaybackStatusChanged: isPlaying=${event.isPlaying} | canPlaybackAudio=${room.canPlaybackAudio}',
          level: event.isPlaying ? 800 : 900,
        );
        if (!event.isPlaying) {
          await _startAudioPlayback(room);
        }
      })
      ..on<RoomReconnectingEvent>((_) {
        _logStatus('RoomReconnectingEvent: reconnecting...', level: 900);
        if (identical(_room, room)) {
          _emitConnectionEvent(LiveKitConnectionEvent.reconnecting);
        }
      })
      ..on<RoomReconnectedEvent>((_) {
        _logStatus('RoomReconnectedEvent: reconnected.');
        if (identical(_room, room)) {
          _emitConnectionEvent(LiveKitConnectionEvent.reconnected);
        }
      })
      ..on<RoomDisconnectedEvent>((event) async {
        _logStatus('RoomDisconnectedEvent: reason=${event.reason}', level: 900);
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
      _logStatus(
        'room.startAudio() completed | canPlaybackAudio=${room.canPlaybackAudio}',
      );
    } catch (error, stackTrace) {
      _logStatus(
        'room.startAudio() failed: $error',
        level: 900,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _startExistingRemoteAudioTracks(Room room) async {
    for (final participant in room.remoteParticipants.values) {
      for (final pub in participant.audioTrackPublications) {
        final track = pub.track;
        _logStatus(
          'Existing remote audio pub: participant=${participant.identity} | sid=${pub.sid} | subscribed=${pub.subscribed} | muted=${pub.muted} | hasTrack=${track != null}',
        );
        if (track is RemoteAudioTrack) {
          try {
            await track.start();
          } catch (error, stackTrace) {
            _logStatus(
              'Error starting existing remote audio track ${track.sid}: $error',
              level: 900,
              error: error,
              stackTrace: stackTrace,
            );
          }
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
      _logStatus(
        'Speaker routing applied | speakerPreferred=$preferred | forced=${AudioManager.instance.isSpeakerOutputForced}',
      );
    } catch (error, stackTrace) {
      _logStatus(
        'Failed to apply speaker routing after connect: $error',
        level: 900,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> mute() async {
    final participant = _room?.localParticipant;

    if (participant == null) {
      throw const View360CallException('Not connected to a LiveKit room.');
    }

    await participant.setMicrophoneEnabled(false);
    _logStatus('Local microphone muted.');
  }

  Future<void> unmute() async {
    final participant = _room?.localParticipant;

    if (participant == null) {
      throw const View360CallException('Not connected to a LiveKit room.');
    }

    await participant.setMicrophoneEnabled(true);
    _logStatus('Local microphone unmuted.');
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
      _logStatus('Speaker output set to enabled=$enabled, force=$force');
    } catch (error, stackTrace) {
      View360Logger.debug(
        '[LiveKitService] Failed to set speaker: $error\n$stackTrace',
      );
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
    _logStatus('Disconnected and disposed LiveKit room.');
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
    } catch (disconnectError, disconnectStackTrace) {
      View360Logger.debug(
        '[LiveKitService] Error while disconnecting room after failure: $disconnectError\n$disconnectStackTrace',
      );
    }
    try {
      await room.dispose();
    } catch (_) {}
  }

  String _summarizeJwtClaims(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return 'tokenFormat=non-jwt';
      final normalized = base64Url.normalize(parts[1]);
      final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (payload is! Map) return 'tokenFormat=invalid-claims';
      final video = payload['video'];
      return 'jwt(sub=${payload['sub']}, exp=${payload['exp']}, video=$video)';
    } catch (_) {
      return 'tokenFormat=unreadable';
    }
  }

  void _logStatus(
    String message, {
    int level = 800,
    Object? error,
    StackTrace? stackTrace,
  }) {
    View360Logger.log(
      message,
      name: 'View360Call.LiveKitService',
      level: level,
      error: error,
      stackTrace: stackTrace,
    );
  }

  /// Disposes internal resources such as the HTTP client.
  void dispose() {
    _connectionEvents.close();
    _internalClient?.close();
    _internalClient = null;
  }
}

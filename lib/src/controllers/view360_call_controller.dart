import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/view360_call_config.dart';
import '../core/view360_call_exception.dart';
import '../core/view360_call_state.dart';
import '../core/view360_logger.dart';
import '../services/livekit_service.dart';

class View360CallController extends ChangeNotifier {
  final View360CallConfig config;
  final LiveKitService _liveKitService;
  StreamSubscription<LiveKitConnectionEvent>? _connectionSubscription;
  bool _disposed = false;

  View360CallState _state = const View360CallState();

  View360CallState get state => _state;

  View360CallController({required this.config, LiveKitService? liveKitService})
    : _liveKitService = liveKitService ?? LiveKitService() {
    _connectionSubscription = _liveKitService.connectionEvents.listen(
      _onConnectionEvent,
    );
  }

  void _onConnectionEvent(LiveKitConnectionEvent event) {
    switch (event) {
      case LiveKitConnectionEvent.reconnecting:
        if (_state.status == View360CallStatus.connected) {
          _updateState(_copyState(status: View360CallStatus.reconnecting));
        }
        break;
      case LiveKitConnectionEvent.reconnected:
        if (_state.status == View360CallStatus.reconnecting) {
          _updateState(_copyState(status: View360CallStatus.connected));
        }
        break;
      case LiveKitConnectionEvent.disconnected:
        // Remote hang-up, room closed by the server or unrecoverable network
        // loss: the room is gone, so reset to idle so a new call can connect.
        if (_state.status != View360CallStatus.disconnected &&
            _state.status != View360CallStatus.disconnecting) {
          _updateState(const View360CallState());
        }
        break;
    }
  }

  Future<void> connect({
    required String roomName,
    required String participantName,
    String? serverUrl,
    String? token,
  }) async {
    if (_state.status == View360CallStatus.connecting) return;
    if ((_state.status == View360CallStatus.connected ||
            _state.status == View360CallStatus.reconnecting) &&
        _liveKitService.room != null) {
      return;
    }

    _updateState(
      View360CallState(
        status: View360CallStatus.connecting,
        roomName: roomName,
      ),
    );

    try {
      String resolvedToken;
      String effectiveServerUrl =
          (serverUrl != null && serverUrl.trim().isNotEmpty)
          ? serverUrl.trim()
          : config.serverUrl;

      if (token != null && token.trim().isNotEmpty) {
        resolvedToken = token.trim();
        if (effectiveServerUrl.isEmpty) {
          effectiveServerUrl = _liveKitService.cachedServerUrl ?? '';
        }
      } else if (config.tokenProvider != null) {
        resolvedToken = await config.tokenProvider!(
          roomName: roomName,
          participantName: participantName,
        );
        if (effectiveServerUrl.isEmpty) {
          effectiveServerUrl = _liveKitService.cachedServerUrl ?? '';
        }
      } else {
        // Prefer the base URL configured on the service (set by
        // View360Call.initialize(baseUrl: ...)) over values derived from config.
        final effectiveBaseUrl =
            _liveKitService.baseUrl ??
            config.apiBaseUrl ??
            LiveKitService.deriveHttpBaseUrl(config.serverUrl);
        final tokenResponse = await _liveKitService.genLiveKitToken(
          roomName: roomName,
          participantName: participantName,
          baseUrl: effectiveBaseUrl,
        );
        resolvedToken = tokenResponse.token;
        if ((serverUrl == null || serverUrl.trim().isEmpty) &&
            tokenResponse.serverUrl.isNotEmpty) {
          effectiveServerUrl = tokenResponse.serverUrl;
        }
      }

      if (effectiveServerUrl.isEmpty) {
        throw const View360CallException(
          'Cannot connect to LiveKit: serverUrl is empty. Provide config.serverUrl or ensure /token returns serverUrl.',
        );
      }

      await _liveKitService.connect(
        serverUrl: effectiveServerUrl,
        token: resolvedToken,
      );

      _updateState(
        View360CallState(
          status: View360CallStatus.connected,
          roomName: roomName,
          isSpeakerOn: _liveKitService.isSpeakerOn,
        ),
      );
    } catch (error, stackTrace) {
      View360Logger.debug('LiveKit connection failed: $error\n$stackTrace');

      _updateState(
        View360CallState(
          status: View360CallStatus.failed,
          roomName: roomName,
          error: error.toString(),
        ),
      );

      rethrow;
    }
  }

  Future<void> mute() async {
    await _liveKitService.mute();
    _updateState(_copyState(isMuted: true));
  }

  Future<void> unmute() async {
    await _liveKitService.unmute();
    _updateState(_copyState(isMuted: false));
  }

  Future<void> setSpeakerOn(bool enabled) async {
    await _liveKitService.setSpeakerOn(enabled);
    _updateState(_copyState(isSpeakerOn: enabled));
  }

  Future<void> toggleSpeaker() async {
    final nextState = !_state.isSpeakerOn;
    await setSpeakerOn(nextState);
  }

  Future<void> disconnect() async {
    if (_state.status == View360CallStatus.disconnected &&
        _liveKitService.room == null) {
      return;
    }

    _updateState(
      View360CallState(
        status: View360CallStatus.disconnecting,
        roomName: _state.roomName,
      ),
    );

    try {
      await _liveKitService.disconnect();

      _updateState(const View360CallState());
    } catch (error) {
      _updateState(
        View360CallState(
          status: View360CallStatus.failed,
          error: error.toString(),
        ),
      );

      rethrow;
    }
  }

  View360CallState _copyState({
    View360CallStatus? status,
    bool? isMuted,
    bool? isSpeakerOn,
  }) {
    return View360CallState(
      status: status ?? _state.status,
      roomName: _state.roomName,
      isMuted: isMuted ?? _state.isMuted,
      isSpeakerOn: isSpeakerOn ?? _state.isSpeakerOn,
      error: _state.error,
    );
  }

  void _updateState(View360CallState newState) {
    _state = newState;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _connectionSubscription?.cancel();
    _connectionSubscription = null;
    _liveKitService.disconnect();
    super.dispose();
  }
}

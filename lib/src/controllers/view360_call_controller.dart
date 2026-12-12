import 'package:flutter/foundation.dart';

import '../core/view360_call_config.dart';
import '../core/view360_call_exception.dart';
import '../core/view360_call_state.dart';
import '../services/livekit_service.dart';

class View360CallController extends ChangeNotifier {
  final View360CallConfig config;
  final LiveKitService _liveKitService;

  View360CallState _state = const View360CallState();

  View360CallState get state => _state;

  View360CallController({required this.config, LiveKitService? liveKitService})
    : _liveKitService = liveKitService ?? LiveKitService();

  Future<void> connect({
    required String roomName,
    required String participantName,
    String? serverUrl,
    String? token,
  }) async {
    if (_state.status == View360CallStatus.connecting ||
        _state.status == View360CallStatus.connected) {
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
        final effectiveBaseUrl =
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
      debugPrint('LiveKit connection failed: $error\n$stackTrace');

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

    _updateState(
      View360CallState(
        status: _state.status,
        roomName: _state.roomName,
        isMuted: true,
        isSpeakerOn: _state.isSpeakerOn,
      ),
    );
  }

  Future<void> unmute() async {
    await _liveKitService.unmute();

    _updateState(
      View360CallState(
        status: _state.status,
        roomName: _state.roomName,
        isMuted: false,
        isSpeakerOn: _state.isSpeakerOn,
      ),
    );
  }

  Future<void> setSpeakerOn(bool enabled) async {
    await _liveKitService.setSpeakerOn(enabled);

    _updateState(
      View360CallState(
        status: _state.status,
        roomName: _state.roomName,
        isMuted: _state.isMuted,
        isSpeakerOn: enabled,
        error: _state.error,
      ),
    );
  }

  Future<void> toggleSpeaker() async {
    final nextState = !_state.isSpeakerOn;
    await setSpeakerOn(nextState);
  }

  Future<void> disconnect() async {
    if (_state.status == View360CallStatus.disconnected) return;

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

  void _updateState(View360CallState newState) {
    _state = newState;
    notifyListeners();
  }

  @override
  void dispose() {
    _liveKitService.disconnect();
    super.dispose();
  }
}

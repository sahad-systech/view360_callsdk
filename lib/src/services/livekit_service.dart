import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart';

import '../core/view360_call_exception.dart';

class LiveKitService {
  Room? _room;

  Room? get room => _room;

  bool get isConnected => _room?.connectionState == ConnectionState.connected;

  bool get isSpeakerOn => AudioManager.instance.isSpeakerOutputPreferred;

  Future<void> connect({
    required String serverUrl,
    required String token,
  }) async {
    if (_room != null) {
      throw const View360CallException(
        'A LiveKit room is already initialized.',
      );
    }

    final room = Room();
    _room = room;

    try {
      await room.connect(serverUrl, token);
    } catch (error, stackTrace) {
      debugPrint(
        '[LiveKitService] Failure occurred during room.connect(): $error\n$stackTrace',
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
}

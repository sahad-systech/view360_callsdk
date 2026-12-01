import 'package:flutter/foundation.dart';

/// Response returned by the backend LiveKit token generation endpoint `POST /token`.
@immutable
class LiveKitTokenResponse {
  /// The LiveKit WebSocket server URL (e.g. `wss://51.170.91.54:7883`).
  final String serverUrl;

  /// The participant name encoded in the token.
  final String participantName;

  /// The LiveKit room name encoded in the token.
  final String roomName;

  /// The generated LiveKit JWT access token.
  final String token;

  /// HTTP status code of the response, if available.
  final int? statusCode;

  const LiveKitTokenResponse({
    required this.serverUrl,
    required this.participantName,
    required this.roomName,
    required this.token,
    this.statusCode,
  });

  /// Creates a [LiveKitTokenResponse] from a JSON map.
  factory LiveKitTokenResponse.fromJson(
    Map<String, dynamic> json, {
    int? statusCode,
  }) {
    final source =
        json['token'] == null && json['data'] is Map<String, dynamic>
        ? json['data'] as Map<String, dynamic>
        : json;

    return LiveKitTokenResponse(
      serverUrl: (source['serverUrl'] ?? source['server_url'] ?? '').toString(),
      participantName:
          (source['participantName'] ?? source['participant_name'] ?? '')
              .toString(),
      roomName: (source['roomName'] ?? source['room_name'] ?? '').toString(),
      token: (source['token'] ?? '').toString(),
      statusCode: statusCode,
    );
  }

  /// Whether the response contains a non-empty token.
  bool get hasToken => token.trim().isNotEmpty;

  /// Converts this response to a JSON-compatible map.
  Map<String, dynamic> toJson() {
    return {
      'serverUrl': serverUrl,
      'participantName': participantName,
      'roomName': roomName,
      'token': token,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LiveKitTokenResponse &&
          runtimeType == other.runtimeType &&
          serverUrl == other.serverUrl &&
          participantName == other.participantName &&
          roomName == other.roomName &&
          token == other.token;

  @override
  int get hashCode =>
      serverUrl.hashCode ^
      participantName.hashCode ^
      roomName.hashCode ^
      token.hashCode;

  @override
  String toString() =>
      'LiveKitTokenResponse(serverUrl: $serverUrl, participantName: $participantName, roomName: $roomName, hasToken: $hasToken, statusCode: $statusCode)';
}

import 'package:flutter/foundation.dart';

import 'call_model_utils.dart';

/// Represents a participant's LiveKit credentials returned by `POST /api/calls/accept`.
@immutable
class CallParticipantToken {
  /// The participant identifier encoded in the LiveKit token.
  final String participantName;

  /// The generated 1-hour LiveKit JWT access token.
  final String token;

  const CallParticipantToken({
    required this.participantName,
    required this.token,
  });

  /// Creates a [CallParticipantToken] from a JSON map.
  factory CallParticipantToken.fromJson(Map<String, dynamic> json) {
    return CallParticipantToken(
      participantName:
          (json['participantName'] ?? json['participant_name'] ?? '').toString(),
      token: (json['token'] ?? '').toString(),
    );
  }

  /// Converts this participant token to a JSON-compatible map.
  Map<String, dynamic> toJson() {
    return {
      'participantName': participantName,
      'token': token,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CallParticipantToken &&
          runtimeType == other.runtimeType &&
          participantName == other.participantName &&
          token == other.token;

  @override
  int get hashCode => participantName.hashCode ^ token.hashCode;

  @override
  String toString() =>
      'CallParticipantToken(participantName: $participantName, hasToken: ${token.isNotEmpty})';
}

/// Represents the accepted call details returned in `data` of `POST /api/calls/accept`.
@immutable
class AcceptedCall {
  /// Unique identifier for the call.
  final String callId;

  /// LiveKit room name for the call.
  final String roomName;

  /// LiveKit WebSocket server URL.
  final String serverUrl;

  /// Caller participant name and LiveKit token.
  final CallParticipantToken? caller;

  /// Receiver participant name and LiveKit token.
  final CallParticipantToken? receiver;

  /// Current call status (e.g. `"accepted"`).
  final String status;

  /// Unmodified raw JSON response map.
  final Map<String, dynamic> rawData;

  const AcceptedCall({
    required this.callId,
    required this.roomName,
    required this.serverUrl,
    this.caller,
    this.receiver,
    required this.status,
    this.rawData = const {},
  });

  /// Creates an [AcceptedCall] instance from a JSON map.
  factory AcceptedCall.fromJson(Map<String, dynamic> json) {
    CallParticipantToken? parseParticipant(dynamic raw) {
      if (raw is Map) {
        return CallParticipantToken.fromJson(Map<String, dynamic>.from(raw));
      }
      return null;
    }

    return AcceptedCall(
      callId: (json['callId'] ?? json['call_id'] ?? '').toString(),
      roomName: (json['roomName'] ?? json['room_name'] ?? '').toString(),
      serverUrl: (json['serverUrl'] ?? json['server_url'] ?? '').toString(),
      caller: parseParticipant(json['caller']),
      receiver: parseParticipant(json['receiver']),
      status: (json['status'] ?? '').toString(),
      rawData: Map<String, dynamic>.unmodifiable(json),
    );
  }

  /// Converts this [AcceptedCall] instance into a JSON-compatible map.
  Map<String, dynamic> toJson() {
    return {
      'callId': callId,
      'roomName': roomName,
      'serverUrl': serverUrl,
      if (caller != null) 'caller': caller!.toJson(),
      if (receiver != null) 'receiver': receiver!.toJson(),
      'status': status,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcceptedCall &&
          runtimeType == other.runtimeType &&
          callId == other.callId &&
          roomName == other.roomName &&
          serverUrl == other.serverUrl &&
          caller == other.caller &&
          receiver == other.receiver &&
          status == other.status;

  @override
  int get hashCode =>
      callId.hashCode ^
      roomName.hashCode ^
      serverUrl.hashCode ^
      (caller?.hashCode ?? 0) ^
      (receiver?.hashCode ?? 0) ^
      status.hashCode;

  @override
  String toString() =>
      'AcceptedCall(callId: $callId, roomName: $roomName, serverUrl: $serverUrl, caller: $caller, receiver: $receiver, status: $status)';
}

/// Response returned by `POST /api/calls/accept`.
@immutable
class CallAcceptResponse {
  /// Whether the call accept request succeeded.
  final bool success;

  /// Response message returned by the server.
  final String message;

  /// Accepted call details and LiveKit tokens if successful, or `null` on failure.
  final AcceptedCall? data;

  /// HTTP status code of the response, if available.
  final int? statusCode;

  const CallAcceptResponse({
    required this.success,
    required this.message,
    this.data,
    this.statusCode,
  });

  /// Creates a [CallAcceptResponse] from a JSON map.
  factory CallAcceptResponse.fromJson(
    Map<String, dynamic> json, {
    int? statusCode,
  }) {
    AcceptedCall? parsedData;
    final rawData = json['data'];
    if (rawData is Map) {
      parsedData = AcceptedCall.fromJson(Map<String, dynamic>.from(rawData));
    }

    return CallAcceptResponse(
      success: json['success'] == true,
      message: extractResponseMessage(json),
      data: parsedData,
      statusCode: statusCode,
    );
  }

  /// Converts this response to a JSON-compatible map.
  Map<String, dynamic> toJson() {
    return {
      'success': success,
      'message': message,
      if (data != null) 'data': data!.toJson(),
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CallAcceptResponse &&
          runtimeType == other.runtimeType &&
          success == other.success &&
          message == other.message &&
          data == other.data;

  @override
  int get hashCode =>
      success.hashCode ^ message.hashCode ^ (data?.hashCode ?? 0);

  @override
  String toString() =>
      'CallAcceptResponse(success: $success, message: $message, data: $data, statusCode: $statusCode)';
}

import 'package:flutter/foundation.dart';

/// Represents the call session details returned in the `data` block of `POST /api/calls/initiate`.
@immutable
class InitiatedCall {
  /// Unique identifier for the initiated call.
  final String callId;

  /// Identifier of the caller who initiated the call.
  final String callerId;

  /// Identifier of the intended receiver.
  final String receiverId;

  /// LiveKit room name created for the call.
  final String roomName;

  /// Current call status (e.g. `"ringing"`).
  final String status;

  /// Unmodified raw JSON response map.
  final Map<String, dynamic> rawData;

  const InitiatedCall({
    required this.callId,
    required this.callerId,
    required this.receiverId,
    required this.roomName,
    required this.status,
    this.rawData = const {},
  });

  /// Creates an [InitiatedCall] instance from a JSON map.
  factory InitiatedCall.fromJson(Map<String, dynamic> json) {
    return InitiatedCall(
      callId: (json['callId'] ?? json['call_id'] ?? '').toString(),
      callerId: (json['callerId'] ?? json['caller_id'] ?? '').toString(),
      receiverId: (json['receiverId'] ?? json['receiver_id'] ?? '').toString(),
      roomName: (json['roomName'] ?? json['room_name'] ?? '').toString(),
      status: (json['status'] ?? '').toString(),
      rawData: Map<String, dynamic>.unmodifiable(json),
    );
  }

  /// Converts this [InitiatedCall] instance into a JSON-compatible map.
  Map<String, dynamic> toJson() {
    return {
      'callId': callId,
      'callerId': callerId,
      'receiverId': receiverId,
      'roomName': roomName,
      'status': status,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InitiatedCall &&
          runtimeType == other.runtimeType &&
          callId == other.callId &&
          callerId == other.callerId &&
          receiverId == other.receiverId &&
          roomName == other.roomName &&
          status == other.status;

  @override
  int get hashCode =>
      callId.hashCode ^
      callerId.hashCode ^
      receiverId.hashCode ^
      roomName.hashCode ^
      status.hashCode;

  @override
  String toString() =>
      'InitiatedCall(callId: $callId, callerId: $callerId, receiverId: $receiverId, roomName: $roomName, status: $status)';
}

import 'package:flutter/foundation.dart';

import 'call_model_utils.dart';

/// Represents the ended call summary returned in `data` of `POST /api/calls/end`.
@immutable
class EndedCall {
  /// Unique identifier for the call.
  final String callId;

  /// Identifier of the caller.
  final String callerId;

  /// Identifier of the receiver.
  final String receiverId;

  /// LiveKit room name used for the call.
  final String roomName;

  /// Final call status (e.g. `"ended"`).
  final String status;

  /// Timestamp when the call record was created.
  final DateTime? createdAt;

  /// Timestamp when the call was accepted/started.
  final DateTime? startedAt;

  /// Timestamp when the call ended.
  final DateTime? endedAt;

  /// Call duration in rounded integer seconds between [startedAt] and [endedAt],
  /// or `null` if either timestamp is absent.
  final int? duration;

  /// Unmodified raw JSON response map.
  final Map<String, dynamic> rawData;

  const EndedCall({
    required this.callId,
    required this.callerId,
    required this.receiverId,
    required this.roomName,
    required this.status,
    this.createdAt,
    this.startedAt,
    this.endedAt,
    this.duration,
    this.rawData = const {},
  });

  /// Creates an [EndedCall] instance from a JSON map.
  factory EndedCall.fromJson(Map<String, dynamic> json) {
    return EndedCall(
      callId: (json['callId'] ?? json['call_id'] ?? '').toString(),
      callerId: (json['callerId'] ?? json['caller_id'] ?? '').toString(),
      receiverId: (json['receiverId'] ?? json['receiver_id'] ?? '').toString(),
      roomName: (json['roomName'] ?? json['room_name'] ?? '').toString(),
      status: (json['status'] ?? '').toString(),
      createdAt: parseNullableDateTime(json['createdAt'] ?? json['created_at']),
      startedAt: parseNullableDateTime(json['startedAt'] ?? json['started_at']),
      endedAt: parseNullableDateTime(json['endedAt'] ?? json['ended_at']),
      duration: parseNullableInt(json['duration']),
      rawData: Map<String, dynamic>.unmodifiable(json),
    );
  }

  /// Converts this [EndedCall] instance into a JSON-compatible map.
  Map<String, dynamic> toJson() {
    return {
      'callId': callId,
      'callerId': callerId,
      'receiverId': receiverId,
      'roomName': roomName,
      'status': status,
      if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
      if (startedAt != null) 'startedAt': startedAt!.toIso8601String(),
      if (endedAt != null) 'endedAt': endedAt!.toIso8601String(),
      'duration': duration,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EndedCall &&
          runtimeType == other.runtimeType &&
          callId == other.callId &&
          callerId == other.callerId &&
          receiverId == other.receiverId &&
          roomName == other.roomName &&
          status == other.status &&
          createdAt == other.createdAt &&
          startedAt == other.startedAt &&
          endedAt == other.endedAt &&
          duration == other.duration;

  @override
  int get hashCode =>
      callId.hashCode ^
      callerId.hashCode ^
      receiverId.hashCode ^
      roomName.hashCode ^
      status.hashCode ^
      (createdAt?.hashCode ?? 0) ^
      (startedAt?.hashCode ?? 0) ^
      (endedAt?.hashCode ?? 0) ^
      (duration?.hashCode ?? 0);

  @override
  String toString() =>
      'EndedCall(callId: $callId, callerId: $callerId, receiverId: $receiverId, roomName: $roomName, status: $status, duration: $duration)';
}

/// Response returned by `POST /api/calls/end`.
@immutable
class CallEndResponse {
  /// Whether the end call request succeeded.
  final bool success;

  /// Response message returned by the server.
  final String message;

  /// Ended call summary details if successful, or `null` on failure.
  final EndedCall? data;

  /// HTTP status code of the response, if available.
  final int? statusCode;

  const CallEndResponse({
    required this.success,
    required this.message,
    this.data,
    this.statusCode,
  });

  /// Creates a [CallEndResponse] from a JSON map.
  factory CallEndResponse.fromJson(
    Map<String, dynamic> json, {
    int? statusCode,
  }) {
    EndedCall? parsedData;
    final rawData = json['data'];
    if (rawData is Map) {
      parsedData = EndedCall.fromJson(Map<String, dynamic>.from(rawData));
    }

    return CallEndResponse(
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
      other is CallEndResponse &&
          runtimeType == other.runtimeType &&
          success == other.success &&
          message == other.message &&
          data == other.data;

  @override
  int get hashCode =>
      success.hashCode ^ message.hashCode ^ (data?.hashCode ?? 0);

  @override
  String toString() =>
      'CallEndResponse(success: $success, message: $message, data: $data, statusCode: $statusCode)';
}

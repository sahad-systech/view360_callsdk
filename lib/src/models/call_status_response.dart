import 'package:flutter/foundation.dart';

import 'call_model_utils.dart';

/// Represents the call status update returned by `POST /api/calls/reject`
/// and `POST /api/calls/cancel`.
@immutable
class CallStatusData {
  /// Unique identifier for the call.
  final String callId;

  /// Updated call status (e.g. `"rejected"` or `"cancelled"`).
  final String status;

  /// Timestamp when the call was rejected or cancelled.
  final DateTime? endedAt;

  /// Unmodified raw JSON response map.
  final Map<String, dynamic> rawData;

  const CallStatusData({
    required this.callId,
    required this.status,
    this.endedAt,
    this.rawData = const {},
  });

  /// Creates a [CallStatusData] instance from a JSON map.
  factory CallStatusData.fromJson(Map<String, dynamic> json) {
    return CallStatusData(
      callId: (json['callId'] ?? json['call_id'] ?? '').toString(),
      status: (json['status'] ?? '').toString(),
      endedAt: parseNullableDateTime(json['endedAt'] ?? json['ended_at']),
      rawData: Map<String, dynamic>.unmodifiable(json),
    );
  }

  /// Converts this [CallStatusData] instance into a JSON-compatible map.
  Map<String, dynamic> toJson() {
    return {
      'callId': callId,
      'status': status,
      if (endedAt != null) 'endedAt': endedAt!.toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CallStatusData &&
          runtimeType == other.runtimeType &&
          callId == other.callId &&
          status == other.status &&
          endedAt == other.endedAt;

  @override
  int get hashCode =>
      callId.hashCode ^ status.hashCode ^ (endedAt?.hashCode ?? 0);

  @override
  String toString() =>
      'CallStatusData(callId: $callId, status: $status, endedAt: $endedAt)';
}

/// Response returned by `POST /api/calls/reject` and `POST /api/calls/cancel`.
@immutable
class CallStatusResponse {
  /// Whether the request succeeded.
  final bool success;

  /// Response message returned by the server.
  final String message;

  /// Updated call status details if successful, or `null` on failure.
  final CallStatusData? data;

  /// HTTP status code of the response, if available.
  final int? statusCode;

  const CallStatusResponse({
    required this.success,
    required this.message,
    this.data,
    this.statusCode,
  });

  /// Creates a [CallStatusResponse] from a JSON map.
  factory CallStatusResponse.fromJson(
    Map<String, dynamic> json, {
    int? statusCode,
  }) {
    CallStatusData? parsedData;
    final rawData = json['data'];
    if (rawData is Map) {
      parsedData = CallStatusData.fromJson(Map<String, dynamic>.from(rawData));
    }

    return CallStatusResponse(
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
      other is CallStatusResponse &&
          runtimeType == other.runtimeType &&
          success == other.success &&
          message == other.message &&
          data == other.data;

  @override
  int get hashCode =>
      success.hashCode ^ message.hashCode ^ (data?.hashCode ?? 0);

  @override
  String toString() =>
      'CallStatusResponse(success: $success, message: $message, data: $data, statusCode: $statusCode)';
}

/// Alias for the response returned by `POST /api/calls/reject`.
typedef CallRejectResponse = CallStatusResponse;

/// Alias for the response returned by `POST /api/calls/cancel`.
typedef CallCancelResponse = CallStatusResponse;

/// Alias for the `data` payload returned by `POST /api/calls/reject`.
typedef RejectedCall = CallStatusData;

/// Alias for the `data` payload returned by `POST /api/calls/cancel`.
typedef CancelledCall = CallStatusData;

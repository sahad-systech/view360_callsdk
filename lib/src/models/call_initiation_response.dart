import 'package:flutter/foundation.dart';

import 'initiated_call.dart';

/// Response returned by the backend call initiation endpoint `POST /api/calls/initiate`.
@immutable
class CallInitiationResponse {
  /// Whether the call initiation request succeeded.
  final bool success;

  /// Response message returned by the server.
  final String message;

  /// The initiated call details if successful, or `null` on failure.
  final InitiatedCall? data;

  /// HTTP status code of the response, if available.
  final int? statusCode;

  const CallInitiationResponse({
    required this.success,
    required this.message,
    this.data,
    this.statusCode,
  });

  /// Creates a [CallInitiationResponse] from a JSON map.
  factory CallInitiationResponse.fromJson(
    Map<String, dynamic> json, {
    int? statusCode,
  }) {
    InitiatedCall? parsedData;
    final rawData = json['data'];
    if (rawData is Map) {
      parsedData = InitiatedCall.fromJson(Map<String, dynamic>.from(rawData));
    }

    return CallInitiationResponse(
      success: json['success'] == true,
      message: (json['message'] ?? json['msg'] ?? json['error'] ?? '')
          .toString(),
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
      other is CallInitiationResponse &&
          runtimeType == other.runtimeType &&
          success == other.success &&
          message == other.message &&
          data == other.data;

  @override
  int get hashCode =>
      success.hashCode ^ message.hashCode ^ (data?.hashCode ?? 0);

  @override
  String toString() =>
      'CallInitiationResponse(success: $success, message: $message, data: $data, statusCode: $statusCode)';
}

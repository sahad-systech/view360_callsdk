import 'package:flutter/foundation.dart';

import 'registered_user.dart';

/// Response returned by the backend user registration endpoint `POST /api/users/register`.
@immutable
class UserRegistrationResponse {
  /// Whether the registration request succeeded.
  final bool success;

  /// Response message returned by the server.
  final String message;

  /// The registered user details if successful, or `null` on failure.
  final RegisteredUser? data;

  /// HTTP status code of the response, if available.
  final int? statusCode;

  const UserRegistrationResponse({
    required this.success,
    required this.message,
    this.data,
    this.statusCode,
  });

  /// Creates a [UserRegistrationResponse] from a JSON map.
  factory UserRegistrationResponse.fromJson(
    Map<String, dynamic> json, {
    int? statusCode,
  }) {
    RegisteredUser? parsedData;
    final rawData = json['data'];
    if (rawData is Map) {
      parsedData = RegisteredUser.fromJson(Map<String, dynamic>.from(rawData));
    }

    return UserRegistrationResponse(
      success: json['success'] == true,
      message:
          (json['message'] ?? json['msg'] ?? json['error'] ?? '')?.toString() ??
          '',
      data: parsedData,
      statusCode: statusCode,
    );
  }

  /// Whether the server indicated the user is already registered (HTTP 409 Conflict).
  bool get isAlreadyRegistered => statusCode == 409;

  /// Whether the response includes a non-empty user ID in [data].
  bool get hasUserId => data != null && data!.id.trim().isNotEmpty;

  /// Whether the response can be used to identify a user (either newly registered
  /// or returned in a 409 Conflict response for an existing user).
  bool get hasUsableUser => (success || isAlreadyRegistered) && hasUserId;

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
      other is UserRegistrationResponse &&
          runtimeType == other.runtimeType &&
          success == other.success &&
          message == other.message &&
          data == other.data;

  @override
  int get hashCode =>
      success.hashCode ^ message.hashCode ^ (data?.hashCode ?? 0);

  @override
  String toString() =>
      'UserRegistrationResponse(success: $success, message: $message, data: $data, statusCode: $statusCode)';
}

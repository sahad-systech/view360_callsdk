import 'package:flutter/foundation.dart';

/// Represents a registered user in the View360 system.
@immutable
class RegisteredUser {
  /// Unique identifier of the registered user.
  final String id;

  /// Display name or username of the user.
  final String name;

  /// Email address of the user.
  final String email;

  /// Timestamp when the user account was created.
  final DateTime? createdAt;

  /// Unmodified raw JSON response map.
  final Map<String, dynamic> rawData;

  const RegisteredUser({
    required this.id,
    required this.name,
    required this.email,
    this.createdAt,
    this.rawData = const {},
  });

  /// Creates a [RegisteredUser] instance from a JSON map (the `data` block of `/api/users/register`).
  factory RegisteredUser.fromJson(Map<String, dynamic> json) {
    DateTime? parsedCreatedAt;
    final rawCreatedAt = json['createdAt'] ?? json['created_at'];
    if (rawCreatedAt != null) {
      if (rawCreatedAt is DateTime) {
        parsedCreatedAt = rawCreatedAt;
      } else {
        parsedCreatedAt = DateTime.tryParse(rawCreatedAt.toString());
      }
    }

    return RegisteredUser(
      id: (json['id'] ?? json['userId'] ?? json['user_id'])?.toString() ?? '',
      name:
          (json['name'] ?? json['userName'] ?? json['user_name'])?.toString() ??
          '',
      email:
          (json['email'] ?? json['userEmail'] ?? json['user_email'])
              ?.toString() ??
          '',
      createdAt: parsedCreatedAt,
      rawData: Map<String, dynamic>.unmodifiable(json),
    );
  }

  /// Converts this [RegisteredUser] instance into a JSON map.
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'email': email,
      if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RegisteredUser &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name &&
          email == other.email &&
          createdAt == other.createdAt;

  @override
  int get hashCode =>
      id.hashCode ^ name.hashCode ^ email.hashCode ^ (createdAt?.hashCode ?? 0);

  @override
  String toString() =>
      'RegisteredUser(id: $id, name: $name, email: $email, createdAt: $createdAt)';
}

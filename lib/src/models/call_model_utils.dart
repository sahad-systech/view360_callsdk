import 'dart:convert';

/// Parses an ISO-8601 string or [DateTime] into a [DateTime], returning `null` if absent/invalid.
DateTime? parseNullableDateTime(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  final raw = value.toString().trim();
  if (raw.isEmpty) return null;
  return DateTime.tryParse(raw);
}

/// Parses an integer or numeric duration value, returning `null` if absent/invalid.
int? parseNullableInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.round();
  return int.tryParse(value.toString().trim());
}

/// Extracts the response message string from a standard backend JSON envelope.
String extractResponseMessage(Map<String, dynamic> json) {
  return (json['message'] ?? json['msg'] ?? json['error'] ?? '').toString();
}

/// Safely decodes a JSON object string into a `Map<String, dynamic>`.
Map<String, dynamic> decodeJsonMap(String body) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
  } catch (_) {}
  return {};
}

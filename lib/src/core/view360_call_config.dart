typedef View360TokenProvider =
    Future<String> Function({
      required String roomName,
      required String participantName,
    });

/// Configuration for the View360Call SDK.
class View360CallConfig {
  /// The LiveKit server URL (e.g. `wss://livekit.example.com`).
  final String serverUrl;

  /// Provider function to retrieve LiveKit authentication tokens.
  final View360TokenProvider tokenProvider;

  /// Optional backend API base URL (e.g. `https://api.example.com`).
  ///
  /// If omitted, the SDK derives the HTTP base URL from [serverUrl]
  /// (`wss://` -> `https://`, `ws://` -> `http://`).
  final String? apiBaseUrl;

  /// The user identifier (ID, username, or email) used to register the FCM device token.
  /// If omitted, can be automatically obtained by registering via [userName] and [userEmail].
  final String? userId;

  /// Optional user name for registering the user with the backend API via `POST /api/users/register`.
  final String? userName;

  /// Optional user email for registering the user with the backend API via `POST /api/users/register`.
  final String? userEmail;

  /// Optional device identifier sent when registering the FCM token.
  final String? deviceId;

  /// Optional device type override (e.g. 'android', 'ios', 'web').
  /// If not specified, the SDK automatically detects the current platform.
  final String? deviceType;

  /// Whether the SDK automatically initiates LiveKit connection when the user accepts
  /// the incoming-call notification. Defaults to false.
  final bool autoConnectOnAccept;

  const View360CallConfig({
    required this.serverUrl,
    required this.tokenProvider,
    this.apiBaseUrl,
    this.userId,
    String? userName,
    String? name,
    String? userEmail,
    String? email,
    this.deviceId,
    this.deviceType,
    this.autoConnectOnAccept = false,
  })  : userName = userName ?? name,
        userEmail = userEmail ?? email;
}

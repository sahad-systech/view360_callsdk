typedef View360TokenProvider =
    Future<String> Function({
      required String roomName,
      required String participantName,
    });

/// Configuration for the View360Call SDK.
class View360CallConfig {
  /// The LiveKit server URL (e.g. `wss://livekit.example.com`).
  ///
  /// Optional if [apiBaseUrl] is provided and `POST /token` returns `serverUrl`.
  final String serverUrl;

  /// Optional provider function to retrieve LiveKit authentication tokens.
  ///
  /// If omitted, the SDK automatically calls `POST /token` using [apiBaseUrl]
  /// (via `LiveKitService.genLiveKitToken`).
  final View360TokenProvider? tokenProvider;

  /// Optional backend API base URL (e.g. `https://51.170.91.54`).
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

  /// Optional default LiveKit room name used to generate a token during SDK initialization.
  final String? roomName;

  /// Optional participant name used to generate a LiveKit token (defaults to [userName] or [userId]).
  final String? participantName;

  /// Whether to automatically call `POST /token` during `View360Call.initialize()`
  /// when [roomName] and participant details are available. Defaults to `true`.
  final bool generateTokenOnInit;

  /// Optional device identifier sent when registering the FCM token.
  final String? deviceId;

  /// Optional device type override (e.g. 'android', 'ios', 'web').
  /// If not specified, the SDK automatically detects the current platform.
  final String? deviceType;

  /// Whether the SDK automatically initiates LiveKit connection when the user accepts
  /// the incoming-call notification. Defaults to false.
  final bool autoConnectOnAccept;

  const View360CallConfig({
    this.serverUrl = '',
    this.tokenProvider,
    this.apiBaseUrl,
    this.userId,
    String? userName,
    String? name,
    String? userEmail,
    String? email,
    this.roomName,
    this.participantName,
    this.generateTokenOnInit = true,
    this.deviceId,
    this.deviceType,
    this.autoConnectOnAccept = false,
  }) : userName = userName ?? name,
       userEmail = userEmail ?? email;
}

typedef View360TokenProvider =
    Future<String> Function({
      required String roomName,
      required String participantName,
    });

/// Provides an application-level API credential (e.g. your backend's session
/// JWT) sent as `Authorization: Bearer <token>` to `/api/calls/*`.
///
/// Return `null` to fall back to the SDK's default credentials.
typedef View360AuthTokenProvider = Future<String?> Function();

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

  /// APNs environment of the iOS VoIP token: `sandbox` or `production`.
  ///
  /// Defaults to `production` in release builds and `sandbox` otherwise. Set it
  /// when the build's `aps-environment` entitlement differs, for example a
  /// release build run from Xcode with a development profile (`sandbox`).
  final String? apnsEnv;

  /// Whether accepting on the native incoming-call UI automatically calls
  /// `POST /api/calls/accept` and connects to the LiveKit room with the
  /// receiver token returned by the server. Defaults to false.
  final bool autoConnectOnAccept;

  /// Whether declining on the native incoming-call UI automatically calls
  /// `POST /api/calls/reject` so the caller stops ringing. Defaults to true.
  final bool autoRejectOnDecline;

  /// Optional provider of an application API token used to authenticate
  /// `/api/calls/*`. Takes priority over the cached LiveKit room token.
  final View360AuthTokenProvider? authTokenProvider;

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
    this.apnsEnv,
    this.autoConnectOnAccept = false,
    this.autoRejectOnDecline = true,
    this.authTokenProvider,
  }) : userName = userName ?? name,
       userEmail = userEmail ?? email;
}

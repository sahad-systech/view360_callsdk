# view360_call

A Flutter SDK for audio calls. It uses:

- **LiveKit** for the call itself
- **Firebase Cloud Messaging (FCM)** to tell the phone a call is coming
- **A native incoming-call screen** (Android full-screen / iOS CallKit) that rings, even when the app is closed

## What it does

- Shows a ringing screen for incoming calls (foreground, background and killed app).
- Registers the device's FCM token with your backend and keeps it up to date.
- Handles Accept / Decline / Timeout / Hang-up from the ringing screen.
- Dismisses the ringing screen when the caller cancels.
- Ignores duplicate pushes for the same `callId`.
- Mute, speaker and room connection via LiveKit.

---

## Setup

> Android manifest and iOS `Info.plist` setup is in **Platform configuration** at the end of this file. Do it before running the app.

### 1. `main()`

Register the background handler before `runApp`:

```dart
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  await View360Call.initializeBackgroundHandler();
  runApp(const MyApp());
}
```

### 2. Create and initialize the SDK

```dart
late final View360Call call;

@override
void initState() {
  super.initState();

  call = View360Call(
    config: View360CallConfig(
      apiBaseUrl: 'https://xx.xxx.xx.xx',
      userName: 'usera',               // registers the user on init
      userEmail: 'usera@example.com',
      roomName: 'demo',                // fetches a LiveKit token on init
      participantName: 'usera',
      deviceId: 'device_abc',
      autoConnectOnAccept: true,       // Accept -> call the API and join the room
      autoRejectOnDecline: true,       // Decline -> call the reject API (default)
      // authTokenProvider: () async => myAuth.currentAccessToken,
    ),
  );

  call.onCallAccepted  = (action) => debugPrint('Accepted: ${action.callId}');
  call.onCallRejected  = (action) => debugPrint('Rejected: ${action.callId}');
  call.onCallCancelled = (callId) => debugPrint('Caller cancelled: $callId');

  call.controller.addListener(() {
    debugPrint('Call status: ${call.controller.state.status}');
  });

  call.initialize();
}

@override
void dispose() {
  call.dispose();
  super.dispose();
}
```

`initialize()` registers the user, registers the FCM token, gets a LiveKit token, and replays a call that was accepted on the lock screen before the app launched.

---

## Using the SDK

### Start a call

```dart
final res = await call.initiateCall(
  receiverId: '9587',
  connectToRoom: true, // also join the room as the caller
);
print(res.data?.callId);
```

### Answer, reject, end, cancel

```dart
await call.acceptCall(incomingEvent);   // accept and join the room
await call.rejectCall(incomingEvent);   // decline
await call.endCall(callId: callId);     // hang up an active call
await call.cancelCall(callId);          // caller gives up while it is still ringing
await call.logout();                    // disconnect and clear stored user data
```

Notes:

- Accepting on the native screen keeps the CallKit call connected, so the iOS audio session stays active.
- Calling `acceptCall` twice for the same call only sends one request.
- Hanging up from the native call screen calls `POST /api/calls/end` and leaves the room.

### Other helpers

```dart
await call.registerUser(name: 'userb', email: 'userb@example.com');
final token = await call.genLiveKitToken(roomName: 'demo', participantName: 'usera');
```

The SDK logs only the initiate-call and FCM-token registration APIs, and only in debug builds. Override with `View360Logger.enabled = true/false`.

---

## Call screens

`View360CallManager` runs the whole call flow (ringing, accept, connecting, in call, hang-up) and shows a screen for each step. The SDK ships ready-made screens, so a host app only needs its navigator key:

```dart
final navigatorKey = GlobalKey<NavigatorState>();

final calls = View360CallManager(
  ui: View360DefaultCallUi(navigatorKey: navigatorKey),
  serverUrl: 'wss://livekit.example.com',
  apiBaseUrl: 'https://api.example.com',
);

// Use the same key on your app.
MaterialApp(navigatorKey: navigatorKey, home: const HomePage());

// After sign-in:
await calls.initialize(userId: currentUser.id);

// Place a call: shows the connecting screen, then the in-call screen.
await calls.openOutgoingConnection(
  targetUserId: '9587',
  participantName: currentUser.name,
);
```

The screens use `package:material_ui`. Your app needs a `MaterialApp` from `material_ui` (it provides the `ScaffoldMessenger` used for error messages).

### Restyle

```dart
View360DefaultCallUi(
  navigatorKey: navigatorKey,
  appName: 'Acme',                        // "Acme Voice Call" on the ringing screen
  theme: View360CallTheme(
    accent: const Color(0xFF7C3AED),
    danger: const Color(0xFFE11D48),
    fontFamily: 'Inter',                  // a font bundled with your app, or:
    // textStyleBuilder: (s) => GoogleFonts.inter(textStyle: s),
  ),
  ringTimeout: const Duration(seconds: 30), // outgoing call gives up after this
  showRoomName: false,                    // true shows the LiveKit room, for debugging
)
```

### Your own screens

For a fully custom look, implement `View360CallUi` (`showIncoming`, `showConnection`, `showActive`, their `dismiss…` methods and `showError`) and pass it as `ui`. The SDK's screens (`View360IncomingCallScreen`, `View360CallConnectionScreen`, `View360ActiveCallScreen`) are exported, so you can reuse some of them. If your UI needs the manager, also implement `View360CallManagerAware`; the manager then hands itself to your UI.

---

## Push messages your backend must send

Send both as **data-only** messages (no `notification` block) with `priority: "high"`. Otherwise Android will not run the SDK's handler while the app is in the background.

### Incoming call

```json
{
  "message": {
    "token": "RECEIVER_FCM_TOKEN",
    "android": { "priority": "high" },
    "data": {
      "type": "incoming_call",
      "callId": "c84b1234-abcd-5678",
      "callerId": "user_123",
      "callerName": "Alice Smith",
      "receiverId": "user_456",
      "roomName": "call-c84b1234-abcd-5678",
      "timestamp": "2026-11-27T10:30:00.000Z"
    }
  }
}
```

`callerName` and `timestamp` are optional. If `timestamp` is missing or invalid, the time the push arrived is used.

### Caller cancelled

Send this when the caller hangs up before the receiver answers. The SDK dismisses the ringing screen.

```json
{
  "message": {
    "token": "RECEIVER_FCM_TOKEN",
    "android": { "priority": "high" },
    "data": {
      "type": "cancel_call",
      "callId": "c84b1234-abcd-5678"
    }
  }
}
```

The `callId` must match the one from the incoming-call push.

---

## Platform configuration (Android manifest and iOS Info.plist)

Do this before running the app. `dart run view360_call:doctor` checks it, and `--fix` fills in missing Android permissions and iOS `Info.plist` keys.

### Android

In `android/app/src/main/AndroidManifest.xml`, add these inside `<manifest>`:

```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
<uses-permission android:name="android.permission.CHANGE_NETWORK_STATE" />
<uses-permission android:name="android.permission.RECORD_AUDIO" />
<uses-permission android:name="android.permission.MODIFY_AUDIO_SETTINGS" />
<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
<uses-permission android:name="android.permission.USE_FULL_SCREEN_INTENT" />
<uses-permission android:name="android.permission.VIBRATE" />
<uses-permission android:name="android.permission.WAKE_LOCK" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_PHONE_CALL" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_MICROPHONE" />
```

Inside `<application>`, set these on your `MainActivity` and add the service:

```xml
<activity
    android:name=".MainActivity"
    android:exported="true"
    android:launchMode="singleTop"
    android:showWhenLocked="true"
    android:turnScreenOn="true"
    ... />

<service
    android:name="com.hiennv.flutter_callkit_incoming.CallkitIncomingService"
    android:foregroundServiceType="phoneCall|microphone"
    android:exported="false" />
```

On Android 14 and later, `USE_FULL_SCREEN_INTENT` may need to be granted by the user in system settings for the ringing screen to appear over the lock screen. Also add your `google-services.json` (Firebase) to `android/app/`.

### iOS

In `ios/Runner/Info.plist`:

```xml
<key>UIBackgroundModes</key>
<array>
    <string>fetch</string>
    <string>remote-notification</string>
    <string>voip</string>
    <string>audio</string>
</array>
<key>NSMicrophoneUsageDescription</key>
<string>This app requires microphone access for voice calling.</string>
```

In Xcode, under **Signing & Capabilities**:

1. Add **Push Notifications**.
2. Add **Background Modes** and tick **Voice over IP**, **Audio, AirPlay, and Picture in Picture**, and **Remote notifications**.

On iOS the SDK also registers a PushKit (VoIP) token together with `apnsEnv` (see Config options). Your backend must use it to send VoIP pushes through APNs, and `apnsEnv` must match the environment of the build.

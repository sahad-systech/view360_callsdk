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

With a `View360CallManager` (see "Default call screens" below), start the SDK right after `runApp`:

```dart
final navigatorKey = GlobalKey<NavigatorState>(); // same key as MaterialApp

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  runApp(MyApp(navigatorKey: navigatorKey));
  await manager.start(navigatorKey: navigatorKey);
}
```

`start` registers the FCM background handler, gives the navigator key to the default call UI, and, if a user registered on an earlier run, initializes the SDK after the first frame. That replays a call accepted from the lock screen while the app was terminated. With a custom `View360CallUi` the key argument is ignored.

Using `View360Call` directly instead of the manager? Call `await View360Call.initializeBackgroundHandler();` before `runApp`.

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

## Default call screens

The SDK ships ready-made incoming, connecting and in-call screens. Pass them as `ui` and write no call UI yourself:

```dart
final navigatorKey = GlobalKey<NavigatorState>(); // also give it to MaterialApp

final manager = View360CallManager(
  ui: View360DefaultCallUi(
    navigatorKey: navigatorKey,
    fontFamily: 'Inter', // optional
    theme: const View360CallTheme(accent: Color(0xFFFF6A00)), // optional
  ),
  apiBaseUrl: '...',
  serverUrl: '...',
);
```

`View360CallTheme` has defaults for every color (background, surface, border, textSecondary, accent, accept, danger, ...), so override only what you need. Call-state chips keep fixed colors. For fully custom screens, implement `View360CallUi` instead.

---

## Permissions at runtime

The SDK asks at the moment it needs each permission, so the host writes no permission code:

- **Notifications:** on `initialize()`, so calls can ring while the app is closed.
- **Microphone:** just before an outgoing call opens (a denial shows an error with a Settings button, and no call is placed) and again when joining a room, which covers calls accepted from the lock screen.

`initialize(requestPermissionsOnInit: false)` skips the notification prompt (the manager's `start()` does this for a restored user). `requestPermissions()` is still available if you want to ask earlier, for example during onboarding. If the user permanently denies the microphone, they must enable it in system settings.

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

Do this before running the app. `dart run view360_call:doctor` checks it, and `--fix` sets the missing `MainActivity` flags and iOS `Info.plist` keys.

### Android

The SDK's own manifest is merged into your app, so you add **no permissions and no services**. It brings audio, network, Bluetooth, notification, full-screen-intent and foreground-service (phone call, microphone) permissions, and the CallKit plugin adds its call services and activities.

The one thing left is your `MainActivity`, so the app can open over the lock screen when a call is accepted:

```xml
<activity
    android:name=".MainActivity"
    android:exported="true"
    android:launchMode="singleTop"
    android:showWhenLocked="true"
    android:turnScreenOn="true"
    ... />
```

The SDK does not declare `CAMERA`. If your app makes video calls, add it yourself.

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

In `ios/Runner/AppDelegate.swift`, subclass the SDK's `View360CallAppDelegate`. It registers for VoIP pushes, reports every push to CallKit, starts the headless engine and bridges the CallKit audio session to WebRTC, so you write none of that:

```swift
import Flutter
import UIKit
import view360_call

@main
@objc class AppDelegate: View360CallAppDelegate, FlutterImplicitEngineDelegate {
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
```

If you register plugins in `didFinishLaunchingWithOptions` instead, override it and call `super`. To change the name CallKit shows, override `callKitAppName`. It has to be an AppDelegate base class because the CallKit plugin only reports audio-session changes to `UIApplication.shared.delegate`. The Dart entry point for the headless engine is part of the SDK, so you no longer define `voipBackgroundMain`.

On iOS the SDK also registers a PushKit (VoIP) token together with `apnsEnv` (see Config options). Your backend must use it to send VoIP pushes through APNs, and `apnsEnv` must match the environment of the build.

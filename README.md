# view360_call

A Flutter SDK for audio/video calls. It uses:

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

> **Shortcut:** run `dart run view360_call:doctor` in your app folder to check the setup below.
> Add `--fix` to fill in missing Android permissions and iOS `Info.plist` keys.
> Push capability, the APNs key and the Firebase config files still have to be done by hand.

### 1. Android

In `android/app/src/main/AndroidManifest.xml`, add these inside `<manifest>`:

```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
<uses-permission android:name="android.permission.CHANGE_NETWORK_STATE" />
<uses-permission android:name="android.permission.RECORD_AUDIO" />
<uses-permission android:name="android.permission.CAMERA" />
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

### 2. iOS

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
<string>This app requires microphone access for audio/video calling.</string>
<key>NSCameraUsageDescription</key>
<string>This app requires camera access for video calling.</string>
```

In Xcode, under **Signing & Capabilities**:

1. Add **Push Notifications**.
2. Add **Background Modes** and tick **Voice over IP**, **Audio, AirPlay, and Picture in Picture**, and **Remote notifications**.

### 3. `main()`

Register the background handler before `runApp`:

```dart
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  await View360Call.initializeBackgroundHandler();
  runApp(const MyApp());
}
```

### 4. Create and initialize the SDK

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

## Backend endpoints the SDK calls

| Endpoint | Purpose | SDK method |
|---|---|---|
| `POST /api/users/register` | Register a user (`name`, `email`) and store the returned `id` | `call.registerUser` |
| `POST /api/users/fcm-token` | Save the device token (`userId`, `fcmToken`, `deviceType`, `deviceId`) | automatic |
| `POST /token` | Get a LiveKit token (`roomName`, `participantName`) → `serverUrl`, `token` | `call.genLiveKitToken` |
| `POST /api/calls/initiate` | Start a call (`receiverId`) → `callId`, `roomName`, `status` | `call.initiateCall` |
| `POST /api/calls/accept` | Accept a call (`callId`) | `call.acceptCall` |
| `POST /api/calls/reject` | Reject a call (`callId`) | `call.rejectCall` |
| `POST /api/calls/end` | End a call (`callId`), returns the duration | `call.endCall` |
| `POST /api/calls/cancel` | Cancel a ringing call (`callId`) | `call.cancelCall` |

The `/api/calls/*` endpoints authenticate with `Authorization: Bearer <token or userId>` or `x-user-id: <userId>`.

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

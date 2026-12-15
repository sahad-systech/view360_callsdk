# view360_call

A reusable Flutter SDK for handling audio/video calls with LiveKit, Firebase Cloud Messaging (FCM), and native incoming-call notifications with full-screen lock screen UI.

## Features

- **Native Incoming Call Notifications**: Displays high-priority incoming-call UI with full-screen lock screen support on Android and CallKit integration on iOS via `flutter_callkit_incoming`.
- **FCM Token Retrieval & Backend Registration**: Automatically retrieves the device FCM token and registers it with your backend API via `POST /api/users/fcm-token`.
- **Automatic Token Refresh Sync**: Listens to `FirebaseMessaging.instance.onTokenRefresh` and auto-syncs rotated tokens with your backend.
- **Foreground, Background & Terminated Support**:
  - Receives and handles incoming calls in foreground, background, and killed/terminated states.
  - Automatically handles user interaction (`Accept`, `Decline`, `Timeout`, `Ended`).
- **Call Cancellation**: Listens for remote cancellation payloads (`type: "cancel_call"`) and immediately dismisses active incoming-call notifications.
- **Duplicate Prevention**: Built-in deduplication suppresses repeated FCM push deliveries for the same `callId`.
- **LiveKit Calling**: Audio/video room connectivity, microphone mute/unmute, and speakerphone toggling.

---

## Host App Integration Guide

### 1. Android Configuration

#### A. Add Permissions in `android/app/src/main/AndroidManifest.xml`

```xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET" />
    <!-- Required by WebRTC for ICE; calls time out on Android without them -->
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

    <application
        android:label="YourApp"
        android:name="${applicationName}"
        android:icon="@mipmap/ic_launcher">

        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:launchMode="singleTop"
            android:showWhenLocked="true"
            android:turnScreenOn="true"
            android:theme="@style/LaunchTheme"
            android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|locale|layoutDirection|fontScale|screenLayout|density|uiMode"
            android:hardwareAccelerated="true"
            android:windowSoftInputMode="adjustResize">
        </activity>

        <!-- Service for Ongoing Calls (Android 14+ compatibility) -->
        <service
            android:name="com.hiennv.flutter_callkit_incoming.CallkitIncomingService"
            android:foregroundServiceType="phoneCall|microphone"
            android:exported="false" />
    </application>
</manifest>
```

---

### 2. iOS Configuration

#### A. Add Background Modes in `ios/Runner/Info.plist`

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

#### B. Enable Capabilities in Xcode:

1. Under **Signing & Capabilities**, add **Push Notifications**.
2. Add **Background Modes** and check:
   - **Voice over IP**
   - **Audio, AirPlay, and Picture in Picture**
   - **Remote notifications**

---

### 3. Flutter `main()` Setup

Register the SDK's background handler in `main()` before `runApp`:

```dart
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:view360_call/view360_call.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();

  // Register the SDK's top-level background handler for FCM
  await View360Call.initializeBackgroundHandler();

  runApp(const MyApp());
}
```

---

### 4. Initializing View360Call in Your Application

```dart
import 'package:flutter/material.dart';
import 'package:view360_call/view360_call.dart';

class CallScreen extends StatefulWidget {
  const CallScreen({super.key});

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  late final View360Call call;

  @override
  void initState() {
    super.initState();

    call = View360Call(
      config: View360CallConfig(
        apiBaseUrl: 'https://51.170.91.54',
        userName: 'usera',               // Automatically registers user on init
        userEmail: 'usera@example.com',  // and stores returned userId
        roomName: 'demo',                // Automatically calls POST /token on init
        participantName: 'usera',
        deviceId: 'device_abc',
        // Accept on the native UI -> POST /api/calls/accept + join the room
        // with the receiver token returned by the server.
        autoConnectOnAccept: true,
        // Decline on the native UI -> POST /api/calls/reject (default: true).
        autoRejectOnDecline: true,
        // Optional: your backend session token for /api/calls/* auth.
        // authTokenProvider: () async => myAuth.currentAccessToken,
        // Optional: omit tokenProvider to use POST /token automatically, or override it:
        // tokenProvider: ({
        //   required String roomName,
        //   required String participantName,
        // }) async {
        //   final res = await call.genLiveKitToken(
        //     roomName: roomName,
        //     participantName: participantName,
        //   );
        //   return res.token;
        // },
      ),
    );

    // 1. Listen for user accepting the incoming call
    call.onCallAccepted = (CallActionEvent action) {
      debugPrint('Call accepted: ${action.callId} for room: ${action.roomName}');
      // If autoConnectOnAccept is false, accept + connect manually:
      // call.acceptCallById(callId: action.callId, fallbackRoomName: action.roomName, connectToRoom: true);
    };

    // 2. Listen for user declining the call
    call.onCallRejected = (CallActionEvent action) {
      debugPrint('Call rejected: ${action.callId}');
    };

    // 3. Listen for remote cancellation
    call.onCallCancelled = (String callId) {
      debugPrint('Call cancelled by caller: $callId');
    };

    // 4. React to room state (connected / reconnecting / remote hang-up)
    call.controller.addListener(() {
      final state = call.controller.state;
      debugPrint('Call status: ${state.status}');
    });

    // 5. Initialize SDK (registers user, registers FCM token, generates LiveKit
    // token, and replays a call accepted on the lock screen before launch).
    call.initialize();
  }

  @override
  void dispose() {
    call.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('View360 Call')),
      body: Center(
        child: ElevatedButton(
          onPressed: () => call.disconnect(),
          child: const Text('Hang Up'),
        ),
      ),
    );
  }
}
```

---

## Backend APIs & User ID Management

### 1. User Registration API

Register a new user and automatically store their user `id` in the SDK:

- **Method**: `POST`
- **URL**: `/api/users/register`
- **Headers**:
  ```http
  Content-Type: application/json
  ```
- **Request Body**:
  ```json
  {
    "name": "userb",
    "email": "userb@example.com"
  }
  ```
- **Success Response (200 OK)**:
  ```json
  {
    "success": true,
    "message": "User registered successfully",
    "data": {
      "id": "8963643c-b29b-4f48-be2d-90f6c82fac76",
      "name": "userb",
      "email": "userc@example.com",
      "createdAt": "2026-11-30T07:08:03.629Z"
    }
  }
  ```

#### Usage in Flutter:

```dart
// Register user via View360Call (stores the user id and optionally auto-registers FCM token)
final response = await call.registerUser(
  name: 'userb',
  email: 'userb@example.com',
);

if (response.success) {
  final userId = response.data?.id; // e.g. "8963643c-b29b-4f48-be2d-90f6c82fac76"
  print('User registered with ID: $userId');
  print('Stored ID: ${call.userId}');
}
```

Or using `UserService` directly:

```dart
final response = await UserService.register(
  baseUrl: 'https://51.170.91.54',
  name: 'userb',
  email: 'userb@example.com',
);
```

### 2. FCM Device Token Backend Registration

- **Method**: `POST`
- **URL**: `/api/users/fcm-token`
- **Headers**:
  ```http
  Content-Type: application/json
  ```
- **Request Body**:
  ```json
  {
    "userId": "8963643c-b29b-4f48-be2d-90f6c82fac76",
    "fcmToken": "PASTE_DEVICE_FCM_TOKEN",
    "deviceType": "android",
    "deviceId": "optional-device-id"
  }
  ```

### 3. LiveKit Token Generation API

Generate a LiveKit room access token and retrieve the `serverUrl`:

- **Method**: `POST`
- **URL**: `/token`
- **Headers**:
  ```http
  Content-Type: application/json
  ```
- **Request Body**:
  ```json
  {
    "roomName": "demo",
    "participantName": "usera"
  }
  ```
- **Success Response (200 OK)**:
  ```json
  {
    "serverUrl": "wss://51.170.91.54:7883",
    "participantName": "usera",
    "roomName": "demo",
    "token": "eyJ6A09F4lJiL29qpXo"
  }
  ```

#### Usage in Flutter:

When `roomName` and `participantName` (or `userName`/`userId`) are configured in `View360CallConfig` or passed to `call.initialize(...)`, the SDK calls `POST /token` automatically during initialization and caches `call.liveKitToken` and `call.liveKitServerUrl`. If `tokenProvider` is omitted, `call.connect(...)` also calls `POST /token` automatically.

```dart
// Or generate a LiveKit token manually via View360Call:
final tokenResponse = await call.genLiveKitToken(
  roomName: 'demo',
  participantName: 'usera',
);

print('Server URL: ${tokenResponse.serverUrl}');
print('Token: ${tokenResponse.token}');
```

Or using `LiveKitService` directly:

```dart
final tokenResponse = await LiveKitService.generateToken(
  baseUrl: 'https://51.170.91.54',
  roomName: 'demo',
  participantName: 'usera',
);
```

### 4. Call Initiation API

Initiate an outgoing call to a receiver and create a call room:

- **Method**: `POST`
- **URL**: `/api/calls/initiate`
- **Headers**:
  ```http
  Content-Type: application/json
  Authorization: Bearer <LIVEKIT_TOKEN>
  ```
- **Request Body**:
  ```json
  {
    "receiverId": "9587"
  }
  ```
- **Success Response (200 OK)**:
  ```json
  {
    "success": true,
    "message": "Call initiated successfully",
    "data": {
      "callId": "9cb6d067-2971-4cc6-9d77-7f8dc9ecfb6a",
      "callerId": "8add17f2-3f42-48b8-b8f1-a697e710403b",
      "receiverId": "9587",
      "roomName": "call-9cb6d067-2971-4cc6-9d77-7f8dc9ecfb6a",
      "status": "ringing"
    }
  }
  ```

#### Usage in Flutter:

```dart
// Auth: bearerToken > userId > config.authTokenProvider > cached (unexpired)
// LiveKit token > newly generated LiveKit token. A LiveKit token rejected with
// 401 is retried once with x-user-id.
// connectToRoom: true also joins the returned room as the caller.
final callResponse = await call.initiateCall(
  receiverId: '9587',
  connectToRoom: true,
);

if (callResponse.success && callResponse.data != null) {
  print('Call ID: ${callResponse.data!.callId}');
  print('Room: ${callResponse.data!.roomName}');
  print('Status: ${callResponse.data!.status}');
}
```

### 5. Accept, Reject, End & Cancel Call APIs

All four call lifecycle endpoints authenticate via `Authorization: Bearer <token|userId>` or `x-user-id: <userId>` and accept `{ "callId": "..." }`:

- `POST /api/calls/accept` -> `call.acceptCall(event)` / `call.acceptCallById(callId: ...)` / `CallService.accept(...)`
- `POST /api/calls/reject` -> `call.rejectCall(event)` / `call.rejectCallById(callId: ...)` / `CallService.reject(...)`
- `POST /api/calls/end` -> `call.endCall(callId: ...)` / `CallService.end(...)`
- `POST /api/calls/cancel` -> `call.cancelCall(callId)` / `CallService.cancel(...)`

#### Usage in Flutter:

```dart
// Accept an incoming call (notifies backend and connects using returned LiveKit token)
final acceptRes = await call.acceptCall(incomingEvent);
print('Server URL: ${acceptRes.data?.serverUrl}');

// Reject an incoming call
final rejectRes = await call.rejectCall(incomingEvent);
print('Status: ${rejectRes.data?.status}');

// End an active call (notifies backend, returns duration, and disconnects LiveKit)
final endRes = await call.endCall(callId: callId);
print('Duration (s): ${endRes.data?.duration}');

// Cancel an unanswered ringing call (also leaves the room if the caller joined it)
final cancelRes = await call.cancelCall(callId);
print('Status: ${cancelRes.data?.status}');

// Log out: disconnects, clears the stored user ID and cached LiveKit token.
await call.logout();
```

Notes:
- Accepting a call answered on the native UI marks the CallKit call as connected
  instead of ending it, so the iOS audio session stays active. Calling
  `acceptCall` twice for the same call (e.g. auto-accept and your own handler)
  sends only one request.
- Hanging up from the native call UI (e.g. the CallKit end button) calls
  `POST /api/calls/end` and leaves the room.

### Logging

SDK logs (including tokens and user IDs) are written only in debug builds.
Override with `View360Logger.enabled = true/false`.

---

## Push Payload Contracts

### 1. Incoming Call Push (High-Priority Data Message)

FCM message must be sent with `priority: "high"` and a `data` block:

```json
{
  "message": {
    "token": "RECEIVER_FCM_TOKEN",
    "android": {
      "priority": "high"
    },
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

### 2. Call Cancellation Push

When the caller hangs up before the receiver answers, send:

```json
{
  "message": {
    "token": "RECEIVER_FCM_TOKEN",
    "android": {
      "priority": "high"
    },
    "data": {
      "type": "cancel_call",
      "callId": "c84b1234-abcd-5678"
    }
  }
}
```

The SDK will automatically dismiss the ringing notification.

> `timestamp` in the incoming-call push is optional; if it is missing or
> unparseable, the time the push was received is used.

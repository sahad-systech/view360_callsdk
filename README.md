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
        serverUrl: 'wss://livekit.example.com',
        apiBaseUrl: 'https://backend.example.com',
        userId: 'user_123',
        deviceId: 'device_abc',
        autoConnectOnAccept: true, // Automatically joins room when user accepts
        tokenProvider: ({
          required String roomName,
          required String participantName,
        }) async {
          // Fetch LiveKit room token from your backend
          return 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...';
        },
      ),
    );

    // 1. Listen for user accepting the incoming call
    call.onCallAccepted = (CallActionEvent action) {
      debugPrint('Call accepted: ${action.callId} for room: ${action.roomName}');
      // If autoConnectOnAccept is false, connect manually:
      // call.connect(roomName: action.roomName!, participantName: 'user_123');
    };

    // 2. Listen for user declining the call
    call.onCallRejected = (CallActionEvent action) {
      debugPrint('Call rejected: ${action.callId}');
    };

    // 3. Listen for remote cancellation
    call.onCallCancelled = (String callId) {
      debugPrint('Call cancelled by caller: $callId');
    };

    // 4. Initialize SDK (requests permissions, registers FCM token, sets up listeners)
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

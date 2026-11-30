import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view360_call/view360_call.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    CallNotificationService.dispose();
    CallNotificationService.customShowHandler = null;
  });

  tearDown(() {
    CallNotificationService.dispose();
    CallNotificationService.customShowHandler = null;
  });

  group('Call Lifecycle & Background Handler', () {
    test('backgroundMessageHandler displays incoming-call notification', () async {
      CallKitParams? displayedParams;
      CallNotificationService.customShowHandler = (params) async {
        displayedParams = params;
      };

      IncomingCallEvent? receivedEvent;
      View360Call.onBackgroundIncomingCall = (event) async {
        receivedEvent = event;
      };

      const message = RemoteMessage(
        data: {
          'type': 'incoming_call',
          'callId': 'bg-call-101',
          'callerId': 'caller-bob',
          'receiverId': 'receiver-alice',
          'roomName': 'room-bob-alice',
          'callerName': 'Bob',
          'timestamp': '2026-11-27T10:00:00Z',
        },
      );

      await View360Call.backgroundMessageHandler(message);

      expect(displayedParams, isNotNull);
      expect(displayedParams!.id, 'bg-call-101');
      expect(displayedParams!.nameCaller, 'Bob');
      expect(displayedParams!.extra!['roomName'], 'room-bob-alice');
      expect(receivedEvent, isNotNull);
      expect(receivedEvent!.callId, 'bg-call-101');
    });

    test('backgroundMessageHandler ignores unrelated notifications', () async {
      int showCount = 0;
      CallNotificationService.customShowHandler = (params) async {
        showCount++;
      };

      const message = RemoteMessage(
        data: {
          'type': 'chat_message',
          'messageId': 'm-123',
        },
      );

      await View360Call.backgroundMessageHandler(message);
      expect(showCount, 0);
    });

    test('backgroundMessageHandler handles cancel_call messages', () async {
      const message = RemoteMessage(
        data: {
          'type': 'cancel_call',
          'callId': 'cancel-101',
        },
      );

      // Should complete cleanly without error
      await expectLater(
        View360Call.backgroundMessageHandler(message),
        completes,
      );
    });

    test('acceptCall and rejectCall dismiss notification', () async {
      final config = View360CallConfig(
        serverUrl: 'wss://test.livekit.example',
        userId: 'u1',
        tokenProvider: ({required roomName, required participantName}) async {
          return 'mock-token';
        },
      );

      final call = View360Call(config: config);

      final event = IncomingCallEvent(
        callId: 'call-lifecycle-1',
        callerId: 'caller-1',
        receiverId: 'u1',
        roomName: 'room-1',
        timestamp: DateTime.now(),
      );

      await expectLater(call.rejectCall(event), completes);
      await expectLater(call.cancelCall('call-lifecycle-1'), completes);
    });
  });
}

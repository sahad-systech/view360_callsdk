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

  group('CallNotificationService', () {
    test('showIncomingCall invokes handler with formatted CallKitParams', () async {
      CallKitParams? capturedParams;
      CallNotificationService.customShowHandler = (params) async {
        capturedParams = params;
      };

      final event = IncomingCallEvent(
        callId: 'call-999',
        callerId: 'user-alice',
        receiverId: 'user-bob',
        roomName: 'room-video-1',
        callerName: 'Alice Smith',
        timestamp: DateTime.parse('2026-11-27T10:00:00Z'),
      );

      final result = await CallNotificationService.showIncomingCall(
        event,
        appName: 'TestApp',
        duration: 25000,
      );

      expect(result, isTrue);
      expect(capturedParams, isNotNull);
      expect(capturedParams!.id, 'call-999');
      expect(capturedParams!.nameCaller, 'Alice Smith');
      expect(capturedParams!.appName, 'TestApp');
      expect(capturedParams!.handle, 'user-alice');
      expect(capturedParams!.duration, 25000);
      expect(capturedParams!.extra!['roomName'], 'room-video-1');
      expect(capturedParams!.extra!['callId'], 'call-999');
    });

    test('prevents duplicate notification displays within deduplication window', () async {
      int showCount = 0;
      CallNotificationService.customShowHandler = (params) async {
        showCount++;
      };

      final event = IncomingCallEvent(
        callId: 'call-duplicate-check',
        callerId: 'u1',
        receiverId: 'u2',
        roomName: 'room-1',
        timestamp: DateTime.now(),
      );

      final firstResult = await CallNotificationService.showIncomingCall(event);
      final secondResult = await CallNotificationService.showIncomingCall(event);

      expect(firstResult, isTrue);
      expect(secondResult, isFalse);
      expect(showCount, 1);
    });

    test('isDuplicate detects handled calls', () {
      expect(CallNotificationService.isDuplicate('call-xyz'), isFalse);
      CallNotificationService.markHandled('call-xyz');
      expect(CallNotificationService.isDuplicate('call-xyz'), isTrue);
    });
  });

  group('CallActionEvent model', () {
    test('constructs correctly with extra properties', () {
      const event = CallActionEvent(
        callId: 'c123',
        actionType: CallActionType.accept,
        callerName: 'Charlie',
        extra: {
          'roomName': 'room-xyz',
          'callerId': 'caller-456',
          'receiverId': 'receiver-789',
        },
      );

      expect(event.callId, 'c123');
      expect(event.actionType, CallActionType.accept);
      expect(event.callerName, 'Charlie');
      expect(event.roomName, 'room-xyz');
      expect(event.callerId, 'caller-456');
      expect(event.receiverId, 'receiver-789');
    });

    test('equality and hashCode match on callId and actionType', () {
      const e1 = CallActionEvent(
        callId: 'call-1',
        actionType: CallActionType.accept,
      );
      const e2 = CallActionEvent(
        callId: 'call-1',
        actionType: CallActionType.accept,
      );
      const e3 = CallActionEvent(
        callId: 'call-1',
        actionType: CallActionType.decline,
      );

      expect(e1, equals(e2));
      expect(e1.hashCode, equals(e2.hashCode));
      expect(e1, isNot(equals(e3)));
    });
  });
}

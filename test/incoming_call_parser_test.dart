import 'package:flutter_test/flutter_test.dart';
import 'package:view360_call/view360_call.dart';

void main() {
  group('IncomingCallParser', () {
    test('identifies incoming call notification', () {
      final validData = {
        'type': 'incoming_call',
        'callId': 'call-101',
        'callerId': 'caller-202',
        'receiverId': 'receiver-303',
        'roomName': 'room-404',
        'timestamp': '2026-11-24T18:00:00.000Z',
      };

      expect(IncomingCallParser.isIncomingCall(validData), isTrue);
    });

    test('ignores unrelated notifications', () {
      expect(IncomingCallParser.isIncomingCall(null), isFalse);
      expect(IncomingCallParser.isIncomingCall({}), isFalse);
      expect(
        IncomingCallParser.isIncomingCall({'type': 'chat_message'}),
        isFalse,
      );
      expect(
        IncomingCallParser.isIncomingCall({'type': 'friend_request'}),
        isFalse,
      );
    });

    test('parses valid payload with camelCase keys and ISO timestamp', () {
      final data = {
        'type': 'incoming_call',
        'callId': 'call-101',
        'callerId': 'caller-202',
        'receiverId': 'receiver-303',
        'roomName': 'room-404',
        'timestamp': '2026-11-24T18:00:00.000Z',
      };

      final event = IncomingCallParser.parse(data);

      expect(event.callId, 'call-101');
      expect(event.callerId, 'caller-202');
      expect(event.receiverId, 'receiver-303');
      expect(event.roomName, 'room-404');
      expect(
        event.timestamp,
        DateTime.parse('2026-11-24T18:00:00.000Z'),
      );
      expect(event.rawPayload, data);
    });

    test('parses valid payload with snake_case keys and epoch ms timestamp', () {
      final data = {
        'type': 'incoming_call',
        'call_id': 'call-999',
        'caller_id': 'caller-888',
        'receiver_id': 'receiver-777',
        'room_name': 'room-666',
        'timestamp': '1711300000000',
      };

      final event = IncomingCallParser.parse(data);

      expect(event.callId, 'call-999');
      expect(event.callerId, 'caller-888');
      expect(event.receiverId, 'receiver-777');
      expect(event.roomName, 'room-666');
      expect(
        event.timestamp,
        DateTime.fromMillisecondsSinceEpoch(1711300000000, isUtc: true),
      );
    });

    test('parses valid payload with integer epoch timestamp', () {
      final data = {
        'type': 'incoming_call',
        'callId': 'c1',
        'callerId': 'u1',
        'receiverId': 'u2',
        'roomName': 'r1',
        'timestamp': 1711300000000,
      };

      final event = IncomingCallParser.parse(data);
      expect(
        event.timestamp,
        DateTime.fromMillisecondsSinceEpoch(1711300000000, isUtc: true),
      );
    });

    test('throws View360CallException on null or missing data', () {
      expect(
        () => IncomingCallParser.parse(null),
        throwsA(isA<View360CallException>()),
      );
    });

    test('throws View360CallException on wrong type', () {
      expect(
        () => IncomingCallParser.parse({'type': 'other_notification'}),
        throwsA(isA<View360CallException>()),
      );
    });

    test('throws View360CallException when callId is missing or empty', () {
      final data = {
        'type': 'incoming_call',
        'callerId': 'u1',
        'receiverId': 'u2',
        'roomName': 'r1',
        'timestamp': '2026-11-24T18:00:00.000Z',
      };

      expect(
        () => IncomingCallParser.parse(data),
        throwsA(
          isA<View360CallException>().having(
            (e) => e.message,
            'message',
            contains('callId'),
          ),
        ),
      );
    });

    test('throws View360CallException when callerId is missing or empty', () {
      final data = {
        'type': 'incoming_call',
        'callId': 'c1',
        'receiverId': 'u2',
        'roomName': 'r1',
        'timestamp': '2026-11-24T18:00:00.000Z',
      };

      expect(
        () => IncomingCallParser.parse(data),
        throwsA(
          isA<View360CallException>().having(
            (e) => e.message,
            'message',
            contains('callerId'),
          ),
        ),
      );
    });

    test('throws View360CallException when receiverId is missing or empty', () {
      final data = {
        'type': 'incoming_call',
        'callId': 'c1',
        'callerId': 'u1',
        'roomName': 'r1',
        'timestamp': '2026-11-24T18:00:00.000Z',
      };

      expect(
        () => IncomingCallParser.parse(data),
        throwsA(
          isA<View360CallException>().having(
            (e) => e.message,
            'message',
            contains('receiverId'),
          ),
        ),
      );
    });

    test('throws View360CallException when roomName is missing or empty', () {
      final data = {
        'type': 'incoming_call',
        'callId': 'c1',
        'callerId': 'u1',
        'receiverId': 'u2',
        'timestamp': '2026-11-24T18:00:00.000Z',
      };

      expect(
        () => IncomingCallParser.parse(data),
        throwsA(
          isA<View360CallException>().having(
            (e) => e.message,
            'message',
            contains('roomName'),
          ),
        ),
      );
    });

    test('parses payload from FCM with JavaScript Date.toString() format', () {
      final data = {
        'callId': '328f14b5-ed0c-489f-9850-450c0251d0e8',
        'receiverId': 'b2142f83-f910-4549-bba8-83f621387e6b',
        'callerId': '8ed9df6b-8199-4f37-936e-262d582f341d',
        'type': 'incoming_call',
        'roomName': 'call-328f14b5-ed0c-489f-9850-450c0251d0e8',
        'timestamp':
            'Thu Nov 26 2026 14:11:24 GMT+0000 (Coordinated Universal Time)',
        'callerName': 'usera',
      };

      final event = IncomingCallParser.parse(data);

      expect(event.callId, '328f14b5-ed0c-489f-9850-450c0251d0e8');
      expect(event.callerId, '8ed9df6b-8199-4f37-936e-262d582f341d');
      expect(event.receiverId, 'b2142f83-f910-4549-bba8-83f621387e6b');
      expect(event.roomName, 'call-328f14b5-ed0c-489f-9850-450c0251d0e8');
      expect(event.callerName, 'usera');
      expect(event.timestamp, DateTime.parse('2026-11-26T14:11:24Z'));
    });

    test('parses JavaScript Date with non-UTC offset', () {
      final data = {
        'type': 'incoming_call',
        'callId': 'c1',
        'callerId': 'u1',
        'receiverId': 'u2',
        'roomName': 'r1',
        'timestamp': 'Thu Nov 26 2026 14:11:24 GMT+0530 (India Standard Time)',
      };

      final event = IncomingCallParser.parse(data);
      expect(event.timestamp, DateTime.parse('2026-11-26T14:11:24+05:30'));
    });

    test('parses RFC 1123 / 2822 HTTP date format', () {
      final data = {
        'type': 'incoming_call',
        'callId': 'c1',
        'callerId': 'u1',
        'receiverId': 'u2',
        'roomName': 'r1',
        'timestamp': 'Thu, 26 Nov 2026 14:11:24 GMT',
      };

      final event = IncomingCallParser.parse(data);
      expect(event.timestamp, DateTime.parse('2026-11-26T14:11:24Z'));
    });

    test('parses double epoch timestamp', () {
      final data = {
        'type': 'incoming_call',
        'callId': 'c1',
        'callerId': 'u1',
        'receiverId': 'u2',
        'roomName': 'r1',
        'timestamp': 1711300000000.0,
      };

      final event = IncomingCallParser.parse(data);
      expect(
        event.timestamp,
        DateTime.fromMillisecondsSinceEpoch(1711300000000, isUtc: true),
      );
    });

    test('throws View360CallException on invalid or missing timestamp', () {
      final missingTimestamp = {
        'type': 'incoming_call',
        'callId': 'c1',
        'callerId': 'u1',
        'receiverId': 'u2',
        'roomName': 'r1',
      };

      expect(
        () => IncomingCallParser.parse(missingTimestamp),
        throwsA(
          isA<View360CallException>().having(
            (e) => e.message,
            'message',
            contains('timestamp'),
          ),
        ),
      );
    });
  });

  group('IncomingCallParser Call Cancellation', () {
    test('identifies call cancellation payloads', () {
      expect(
        IncomingCallParser.isCancelCall({'type': 'cancel_call', 'callId': 'c1'}),
        isTrue,
      );
      expect(
        IncomingCallParser.isCancelCall({'type': 'call_cancelled', 'callId': 'c1'}),
        isTrue,
      );
      expect(
        IncomingCallParser.isCancelCall({'notification_type': 'cancel_call', 'callId': 'c1'}),
        isTrue,
      );
      expect(
        IncomingCallParser.isCancelCall({'action': 'cancel', 'callId': 'c1'}),
        isTrue,
      );
      expect(
        IncomingCallParser.isCancelCall({'type': 'incoming_call', 'callId': 'c1'}),
        isFalse,
      );
      expect(IncomingCallParser.isCancelCall(null), isFalse);
    });

    test('extracts callId from cancellation payload', () {
      expect(
        IncomingCallParser.parseCancelCallId({'callId': 'call-123'}),
        'call-123',
      );
      expect(
        IncomingCallParser.parseCancelCallId({'call_id': 'call-456'}),
        'call-456',
      );
      expect(
        IncomingCallParser.parseCancelCallId({'id': 'call-789'}),
        'call-789',
      );
      expect(
        IncomingCallParser.parseCancelCallId({'other': 'none'}),
        isNull,
      );
      expect(
        IncomingCallParser.parseCancelCallId(null),
        isNull,
      );
    });
  });

  group('IncomingCallEvent model', () {
    test('equality and hashCode', () {
      final time = DateTime.parse('2026-11-24T18:00:00.000Z');
      final event1 = IncomingCallEvent(
        callId: 'call-1',
        callerId: 'u1',
        receiverId: 'u2',
        roomName: 'room-1',
        timestamp: time,
      );
      final event2 = IncomingCallEvent(
        callId: 'call-1',
        callerId: 'u1',
        receiverId: 'u2',
        roomName: 'room-1',
        timestamp: time,
      );

      expect(event1, equals(event2));
      expect(event1.hashCode, equals(event2.hashCode));
    });
  });
}

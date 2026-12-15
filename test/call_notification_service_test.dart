import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view360_call/view360_call.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const callKitMethodChannel = MethodChannel('flutter_callkit_incoming');
  const callKitEventChannel = EventChannel('flutter_callkit_incoming_events');

  group('CallNotificationService dismissal suppression', () {
    MockStreamHandlerEventSink? eventSink;

    setUp(() {
      CallNotificationService.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(callKitMethodChannel, (call) async {
            if (call.method == 'endCall') {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              final callId = args['id']?.toString() ?? '';
              eventSink?.success({
                'event':
                    'com.hiennv.flutter_callkit_incoming.ACTION_CALL_DECLINE',
                'body': {'id': callId},
              });
            } else if (call.method == 'endAllCalls') {
              eventSink?.success({
                'event':
                    'com.hiennv.flutter_callkit_incoming.ACTION_CALL_ENDED',
                'body': {'id': 'call-any'},
              });
            }
            return true;
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
            callKitEventChannel,
            MockStreamHandler.inline(
              onListen: (arguments, events) {
                eventSink = events;
              },
              onCancel: (arguments) {
                eventSink = null;
              },
            ),
          );
    });

    tearDown(() {
      CallNotificationService.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(callKitMethodChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(callKitEventChannel, null);
      eventSink = null;
    });

    test(
      'endCall suppresses synthetic decline and ended events for that callId only',
      () async {
        final received = <CallActionEvent>[];
        CallNotificationService.initializeActionListeners(
          onAction: received.add,
        );

        await CallNotificationService.endCall('call-1');
        // Also simulate an ended event for the same dismissed call.
        eventSink?.success({
          'event': 'com.hiennv.flutter_callkit_incoming.ACTION_CALL_ENDED',
          'body': {'id': 'call-1'},
        });
        // Real user decline on a different call should still be delivered.
        eventSink?.success({
          'event': 'com.hiennv.flutter_callkit_incoming.ACTION_CALL_DECLINE',
          'body': {'id': 'call-2'},
        });
        // Accept event is never suppressed.
        eventSink?.success({
          'event': 'com.hiennv.flutter_callkit_incoming.ACTION_CALL_ACCEPT',
          'body': {'id': 'call-3'},
        });

        await Future<void>.delayed(Duration.zero);

        expect(received.length, 2);
        expect(received[0].callId, 'call-2');
        expect(received[0].actionType, CallActionType.decline);
        expect(received[1].callId, 'call-3');
        expect(received[1].actionType, CallActionType.accept);
      },
    );

    test('endAllCalls suppresses synthetic decline and ended events', () async {
      final received = <CallActionEvent>[];
      CallNotificationService.initializeActionListeners(onAction: received.add);

      await CallNotificationService.endAllCalls();
      await Future<void>.delayed(Duration.zero);

      expect(received, isEmpty);
    });
  });
}

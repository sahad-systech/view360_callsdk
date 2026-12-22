import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:view360_call/view360_call.dart';

IncomingCallEvent _event() => IncomingCallEvent(
  callId: 'call-1',
  callerId: 'user_123',
  callerName: 'Alice Smith',
  receiverId: 'user_456',
  roomName: 'room-1',
  timestamp: DateTime(2026),
);

Future<GlobalKey<NavigatorState>> _pumpApp(WidgetTester tester) async {
  final key = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: key,
      home: const Scaffold(body: Text('Home')),
    ),
  );
  return key;
}

void main() {
  group('View360DefaultCallUi', () {
    test('is attached to the manager it is given to', () {
      final ui = View360DefaultCallUi();
      final manager = View360CallManager(ui: ui);
      addTearDown(manager.dispose);

      // Attached: showIncoming without a navigator returns null instead of
      // throwing the "not attached" StateError.
      expect(ui.showIncoming(_event()), isNull);

      final replacement = View360DefaultCallUi();
      manager.ui = replacement;
      expect(replacement.showIncoming(_event()), isNull);
    });

    testWidgets('throws a clear error when used without a manager', (
      tester,
    ) async {
      final key = await _pumpApp(tester);
      final ui = View360DefaultCallUi(navigatorKey: key);
      expect(() => ui.showIncoming(_event()), throwsStateError);
    });

    testWidgets('shows the ringing screen and dismisses it', (tester) async {
      final key = await _pumpApp(tester);
      final ui = View360DefaultCallUi(navigatorKey: key, appName: 'Acme');
      final manager = View360CallManager(ui: ui);
      addTearDown(manager.dispose);

      var closed = false;
      ui.showIncoming(_event())!.whenComplete(() => closed = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Alice Smith'), findsOneWidget);
      expect(find.text('Acme Voice Call'), findsOneWidget);
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);

      ui.dismissIncoming();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Alice Smith'), findsNothing);
      expect(find.text('Home'), findsOneWidget);
      expect(closed, isTrue);
    });

    testWidgets('dismissing removes only its own screen, not one on top', (
      tester,
    ) async {
      final key = await _pumpApp(tester);
      final ui = View360DefaultCallUi(navigatorKey: key);
      final manager = View360CallManager(ui: ui);
      addTearDown(manager.dispose);

      ui.showIncoming(_event());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // The host opens something over the ringing screen.
      key.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Host page')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      ui.dismissIncoming();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Host page'), findsOneWidget);
      key.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Alice Smith'), findsNothing);
    });

    testWidgets('Decline and Accept go through the manager', (tester) async {
      final key = await _pumpApp(tester);
      final ui = View360DefaultCallUi(navigatorKey: key);
      final manager = _RecordingManager(ui);
      addTearDown(manager.dispose);

      ui.showIncoming(_event());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(find.text('Accept'));
      await tester.pump();
      expect(manager.accepted, ['call-1']);

      // A failed accept re-enables the buttons.
      await tester.tap(find.text('Decline'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(manager.rejected, ['call-1']);
      expect(find.text('Alice Smith'), findsNothing);
      expect(find.text('Home'), findsOneWidget);
    });
  });
}

/// Records in-app actions; reject closes the ringing screen like the real one.
class _RecordingManager extends View360CallManager {
  _RecordingManager(View360CallUi ui) : super(ui: ui);

  final accepted = <String>[];
  final rejected = <String>[];

  @override
  Future<CallAcceptResponse> acceptCall(IncomingCallEvent event) async {
    accepted.add(event.callId);
    return const CallAcceptResponse(success: false, message: 'offline');
  }

  @override
  Future<CallRejectResponse> rejectCall(IncomingCallEvent event) async {
    rejected.add(event.callId);
    ui.dismissIncoming();
    return const CallRejectResponse(success: true, message: '');
  }
}

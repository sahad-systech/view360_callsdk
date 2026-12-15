import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:livekit_client/livekit_client.dart' show Room;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:view360_call/view360_call.dart';

/// LiveKitService stand-in that never touches the native LiveKit plugin.
class FakeLiveKitService extends LiveKitService {
  FakeLiveKitService({super.httpClient, super.baseUrl});

  final StreamController<LiveKitConnectionEvent> events =
      StreamController<LiveKitConnectionEvent>.broadcast();
  int connectCount = 0;
  int disconnectCount = 0;
  String? lastToken;

  @override
  Stream<LiveKitConnectionEvent> get connectionEvents => events.stream;

  @override
  Room? get room => null;

  @override
  bool get isSpeakerOn => true;

  @override
  Future<void> connect({
    required String serverUrl,
    required String token,
  }) async {
    connectCount++;
    lastToken = token;
  }

  @override
  Future<void> disconnect() async {
    disconnectCount++;
  }
}

String _jwt({required DateTime exp}) {
  String enc(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${enc({'alg': 'HS256'})}.${enc({'sub': 'u', 'exp': exp.millisecondsSinceEpoch ~/ 1000})}.sig';
}

const baseUrl = 'https://api.example.com';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const callKitChannel = MethodChannel('flutter_callkit_incoming');
  final callKitCalls = <MethodCall>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    callKitCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(callKitChannel, (call) async {
          callKitCalls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(callKitChannel, null);
    CallNotificationService.dispose();
    CallNotificationService.customActiveCallsProvider = null;
  });

  group('View360CallController room state sync', () {
    test(
      'follows reconnecting / reconnected / remote disconnect and can reconnect',
      () async {
        final fake = FakeLiveKitService();
        final controller = View360CallController(
          config: const View360CallConfig(serverUrl: 'wss://lk.example.com'),
          liveKitService: fake,
        );

        await controller.connect(
          roomName: 'r',
          participantName: 'p',
          token: 't',
        );
        expect(controller.state.status, View360CallStatus.connected);

        fake.events.add(LiveKitConnectionEvent.reconnecting);
        await pumpEventQueue();
        expect(controller.state.status, View360CallStatus.reconnecting);

        fake.events.add(LiveKitConnectionEvent.reconnected);
        await pumpEventQueue();
        expect(controller.state.status, View360CallStatus.connected);

        fake.events.add(LiveKitConnectionEvent.disconnected);
        await pumpEventQueue();
        expect(controller.state.status, View360CallStatus.disconnected);

        await controller.connect(
          roomName: 'r2',
          participantName: 'p',
          token: 't2',
        );
        expect(fake.connectCount, 2);
        expect(controller.state.status, View360CallStatus.connected);
        expect(controller.state.roomName, 'r2');
      },
    );
  });

  group('CallService auth', () {
    test(
      'skips an expired cached LiveKit token and uses stored user ID',
      () async {
        final captured = <http.Request>[];
        final client = MockClient((req) async {
          captured.add(req);
          if (req.url.path == '/token') {
            return http.Response(
              jsonEncode({
                'serverUrl': 'wss://lk',
                'participantName': 'p',
                'roomName': 'r',
                'token': _jwt(
                  exp: DateTime.now().subtract(const Duration(hours: 1)),
                ),
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({'success': true, 'message': 'ok'}),
            200,
          );
        });
        final liveKit = LiveKitService(httpClient: client, baseUrl: baseUrl);
        await liveKit.genLiveKitToken(roomName: 'r', participantName: 'p');

        final service = CallService(
          httpClient: client,
          liveKitService: liveKit,
          baseUrl: baseUrl,
          userId: 'user-1',
        );
        await service.endCall(callId: 'c1');

        expect(captured.last.headers['x-user-id'], 'user-1');
        expect(captured.last.headers.containsKey('Authorization'), isFalse);
      },
    );

    test(
      'retries with x-user-id when the LiveKit bearer token gets 401',
      () async {
        final captured = <http.Request>[];
        final client = MockClient((req) async {
          captured.add(req);
          if (req.url.path == '/token') {
            return http.Response(
              jsonEncode({
                'serverUrl': 'wss://lk',
                'participantName': 'p',
                'roomName': 'r',
                'token': 'opaque-livekit-token',
              }),
              200,
            );
          }
          if (req.headers.containsKey('Authorization')) {
            return http.Response(jsonEncode({'message': 'Unauthorized'}), 401);
          }
          return http.Response(
            jsonEncode({'success': true, 'message': 'ok'}),
            200,
          );
        });
        final liveKit = LiveKitService(httpClient: client, baseUrl: baseUrl);
        await liveKit.genLiveKitToken(roomName: 'r', participantName: 'p');

        final service = CallService(
          httpClient: client,
          liveKitService: liveKit,
          baseUrl: baseUrl,
          userId: 'user-1',
        );
        final response = await service.cancelCall(callId: 'c1');

        expect(captured, hasLength(3));
        expect(
          captured[1].headers['Authorization'],
          'Bearer opaque-livekit-token',
        );
        expect(captured[2].headers['x-user-id'], 'user-1');
        expect(response.success, isTrue);
      },
    );

    test(
      'authTokenProvider takes priority over the cached LiveKit token',
      () async {
        final captured = <http.Request>[];
        final client = MockClient((req) async {
          captured.add(req);
          if (req.url.path == '/token') {
            return http.Response(
              jsonEncode({
                'serverUrl': 'wss://lk',
                'participantName': 'p',
                'roomName': 'r',
                'token': 'livekit-token',
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({'success': true, 'message': 'ok'}),
            200,
          );
        });
        final liveKit = LiveKitService(httpClient: client, baseUrl: baseUrl);
        await liveKit.genLiveKitToken(roomName: 'r', participantName: 'p');

        final service = CallService(
          httpClient: client,
          liveKitService: liveKit,
          baseUrl: baseUrl,
          authTokenProvider: () async => 'app-session-token',
        );
        await service.initiateCall(receiverId: 'r1');

        expect(
          captured.last.headers['Authorization'],
          'Bearer app-session-token',
        );
      },
    );
  });

  group('IncomingCallParser', () {
    test('accepts a payload without timestamp', () {
      final event = IncomingCallParser.parse({
        'type': 'incoming_call',
        'callId': 'c1',
        'callerId': 'a',
        'receiverId': 'b',
        'roomName': 'room',
      });
      expect(event.callId, 'c1');
      expect(
        DateTime.now().toUtc().difference(event.timestamp).inSeconds.abs(),
        lessThan(5),
      );
    });
  });

  group('CallNotificationService', () {
    test(
      'getAcceptedActiveCalls returns only accepted calls (iOS & Android keys)',
      () async {
        CallNotificationService.customActiveCallsProvider = () async => [
          {
            'id': 'ios-call',
            'accepted': true,
            'extra': {'roomName': 'room-a'},
          },
          {
            'id': 'android-call',
            'isAccepted': true,
            'extra': {'roomName': 'room-b'},
          },
          {'id': 'ringing-call', 'isAccepted': false},
        ];

        final accepted = await CallNotificationService.getAcceptedActiveCalls();

        expect(accepted.map((a) => a.callId), ['ios-call', 'android-call']);
        expect(accepted.first.roomName, 'room-a');
        expect(
          CallNotificationService.wasAcceptedFromNativeUi('ios-call'),
          isTrue,
        );
      },
    );
  });

  group('FCMService.registerTokenToServer', () {
    test('sends explicit userId and deviceId', () async {
      late Map<String, dynamic> body;
      final client = MockClient((req) async {
        body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response('{}', 200);
      });
      final service = FCMService(
        httpClient: client,
        baseUrl: baseUrl,
        deviceId: 'device-9',
        deviceType: 'android',
      );

      final ok = await service.registerTokenToServer(
        fcmToken: 'fcm',
        userId: 'user-7',
      );

      expect(ok, isTrue);
      expect(body, {
        'userId': 'user-7',
        'fcmToken': 'fcm',
        'deviceType': 'android',
        'deviceId': 'device-9',
      });
    });
  });

  group('View360Call', () {
    test(
      'services share one UserStorage and logout clears every copy',
      () async {
        final fake = FakeLiveKitService();
        final call = View360Call(
          config: const View360CallConfig(
            apiBaseUrl: baseUrl,
            userId: 'user-1',
          ),
          liveKitService: fake,
        );

        expect(
          identical(call.fcmService.userStorage, call.userService.storage),
          isTrue,
        );

        await call.logout();

        expect(call.userService.userId, isNull);
        expect(call.fcmService.userId, isNull);
        expect(call.callService.userId, isNull);
        expect(call.liveKitToken, isNull);
      },
    );

    test(
      'concurrent accepts share one request and mark native-accepted calls connected',
      () async {
        var acceptRequests = 0;
        final client = MockClient((req) async {
          if (req.url.path == '/api/calls/accept') acceptRequests++;
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'ok',
              'data': {
                'callId': 'c1',
                'roomName': 'room-1',
                'status': 'accepted',
              },
            }),
            200,
          );
        });
        final fake = FakeLiveKitService(httpClient: client, baseUrl: baseUrl);
        final call = View360Call(
          config: const View360CallConfig(
            apiBaseUrl: baseUrl,
            userId: 'user-1',
          ),
          liveKitService: fake,
          callService: CallService(
            httpClient: client,
            liveKitService: fake,
            baseUrl: baseUrl,
            userId: 'user-1',
          ),
        );
        CallNotificationService.markAcceptedFromNativeUi('c1');

        final results = await Future.wait([
          call.acceptCallById(callId: 'c1'),
          call.acceptCallById(callId: 'c1'),
        ]);

        expect(acceptRequests, 1);
        expect(results.every((r) => r.success), isTrue);
        expect(callKitCalls.map((c) => c.method), contains('callConnected'));
        expect(callKitCalls.map((c) => c.method), isNot(contains('endCall')));
      },
    );
  });
}

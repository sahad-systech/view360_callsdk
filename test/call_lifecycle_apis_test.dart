import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:view360_call/view360_call.dart';

void main() {
  const sampleCallId = '550e8400-e29b-41d4-a716-446655440000';
  const baseUrl = 'https://51.170.91.54';

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
  });

  group('Call lifecycle response models', () {
    test('CallAcceptResponse parses JSON and serializes back', () {
      const jsonMap = {
        'success': true,
        'message': 'Call accepted successfully',
        'data': {
          'callId': sampleCallId,
          'roomName': 'call-$sampleCallId',
          'serverUrl': 'wss://your-livekit-server',
          'caller': {
            'participantName': 'caller-1',
            'token': 'caller-jwt-token',
          },
          'receiver': {
            'participantName': 'receiver-2',
            'token': 'receiver-jwt-token',
          },
          'status': 'accepted',
        },
      };

      final response = CallAcceptResponse.fromJson(jsonMap, statusCode: 200);

      expect(response.success, isTrue);
      expect(response.message, 'Call accepted successfully');
      expect(response.statusCode, 200);
      expect(response.data?.callId, sampleCallId);
      expect(response.data?.roomName, 'call-$sampleCallId');
      expect(response.data?.serverUrl, 'wss://your-livekit-server');
      expect(response.data?.caller?.participantName, 'caller-1');
      expect(response.data?.caller?.token, 'caller-jwt-token');
      expect(response.data?.receiver?.participantName, 'receiver-2');
      expect(response.data?.receiver?.token, 'receiver-jwt-token');
      expect(response.data?.status, 'accepted');
      expect(response.toJson(), jsonMap);
    });

    test(
      'CallRejectResponse / CallCancelResponse parse JSON and serialize back',
      () {
        const rejectJson = {
          'success': true,
          'message': 'Call rejected successfully',
          'data': {
            'callId': sampleCallId,
            'status': 'rejected',
            'endedAt': '2026-12-09T14:30:00.000Z',
          },
        };

        final rejectResponse = CallRejectResponse.fromJson(
          rejectJson,
          statusCode: 200,
        );
        expect(rejectResponse.success, isTrue);
        expect(rejectResponse.message, 'Call rejected successfully');
        expect(rejectResponse.data?.callId, sampleCallId);
        expect(rejectResponse.data?.status, 'rejected');
        expect(
          rejectResponse.data?.endedAt?.toUtc().toIso8601String(),
          '2026-12-09T14:30:00.000Z',
        );
        expect(rejectResponse.toJson(), rejectJson);

        const cancelJson = {
          'success': true,
          'message': 'Call cancelled successfully',
          'data': {
            'callId': sampleCallId,
            'status': 'cancelled',
            'endedAt': '2026-12-09T14:30:00.000Z',
          },
        };

        final cancelResponse = CallCancelResponse.fromJson(
          cancelJson,
          statusCode: 200,
        );
        expect(cancelResponse.success, isTrue);
        expect(cancelResponse.data?.status, 'cancelled');
        expect(cancelResponse.toJson(), cancelJson);
      },
    );

    test('CallEndResponse parses JSON with integer and null duration', () {
      const jsonMap = {
        'success': true,
        'message': 'Call ended successfully',
        'data': {
          'callId': sampleCallId,
          'callerId': 'caller-1',
          'receiverId': 'receiver-2',
          'roomName': 'call-$sampleCallId',
          'status': 'ended',
          'createdAt': '2026-12-09T14:29:00.000Z',
          'startedAt': '2026-12-09T14:29:10.000Z',
          'endedAt': '2026-12-09T14:30:10.000Z',
          'duration': 60,
        },
      };

      final response = CallEndResponse.fromJson(jsonMap, statusCode: 200);
      expect(response.success, isTrue);
      expect(response.message, 'Call ended successfully');
      expect(response.data?.callId, sampleCallId);
      expect(response.data?.callerId, 'caller-1');
      expect(response.data?.receiverId, 'receiver-2');
      expect(response.data?.roomName, 'call-$sampleCallId');
      expect(response.data?.status, 'ended');
      expect(response.data?.duration, 60);
      expect(response.toJson(), jsonMap);

      const nullDurationJson = {
        'success': true,
        'message': 'Call ended successfully',
        'data': {
          'callId': sampleCallId,
          'callerId': 'caller-1',
          'receiverId': 'receiver-2',
          'roomName': 'call-$sampleCallId',
          'status': 'ended',
          'createdAt': '2026-12-09T14:29:00.000Z',
          'endedAt': '2026-12-09T14:30:10.000Z',
          'duration': null,
        },
      };

      final nullDurationResponse = CallEndResponse.fromJson(
        nullDurationJson,
        statusCode: 200,
      );
      expect(nullDurationResponse.data?.startedAt, isNull);
      expect(nullDurationResponse.data?.duration, isNull);
      expect(nullDurationResponse.toJson(), nullDurationJson);
    });
  });

  group('CallService URI builders', () {
    test('build URIs cleanly with trailing slashes and /api suffix', () {
      expect(
        CallService.buildAcceptCallUri(baseUrl).toString(),
        '$baseUrl/api/calls/accept',
      );
      expect(
        CallService.buildAcceptCallUri('$baseUrl/').toString(),
        '$baseUrl/api/calls/accept',
      );
      expect(
        CallService.buildAcceptCallUri('$baseUrl/api').toString(),
        '$baseUrl/api/calls/accept',
      );

      expect(
        CallService.buildRejectCallUri(baseUrl).toString(),
        '$baseUrl/api/calls/reject',
      );
      expect(
        CallService.buildEndCallUri('$baseUrl/api/').toString(),
        '$baseUrl/api/calls/end',
      );
      expect(
        CallService.buildCancelCallUri(baseUrl).toString(),
        '$baseUrl/api/calls/cancel',
      );
    });
  });

  group('CallService acceptCall, rejectCall, endCall, cancelCall', () {
    test(
      'acceptCall POSTs callId with Bearer token and parses LiveKit tokens',
      () async {
        late http.Request captured;
        final mockClient = MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Call accepted successfully',
              'data': {
                'callId': sampleCallId,
                'roomName': 'call-$sampleCallId',
                'serverUrl': 'wss://your-livekit-server',
                'caller': {
                  'participantName': 'caller-1',
                  'token': 'jwt-caller',
                },
                'receiver': {
                  'participantName': 'receiver-2',
                  'token': 'jwt-receiver',
                },
                'status': 'accepted',
              },
            }),
            200,
          );
        });

        final service = CallService(httpClient: mockClient, baseUrl: baseUrl);
        final response = await service.acceptCall(
          callId: sampleCallId,
          bearerToken: 'receiver-jwt',
        );

        expect(captured.method, 'POST');
        expect(captured.url.toString(), '$baseUrl/api/calls/accept');
        expect(
          captured.headers['Content-Type'],
          startsWith('application/json'),
        );
        expect(captured.headers['Authorization'], 'Bearer receiver-jwt');
        expect(jsonDecode(captured.body), {'callId': sampleCallId});

        expect(response.success, isTrue);
        expect(response.data?.serverUrl, 'wss://your-livekit-server');
        expect(response.data?.receiver?.token, 'jwt-receiver');
        expect(response.data?.status, 'accepted');
      },
    );

    test('rejectCall sends x-user-id when userId is provided', () async {
      late http.Request captured;
      final mockClient = MockClient((request) async {
        captured = request;
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Call rejected successfully',
            'data': {
              'callId': sampleCallId,
              'status': 'rejected',
              'endedAt': '2026-12-09T14:30:00.000Z',
            },
          }),
          200,
        );
      });

      final response = await CallService.reject(
        baseUrl: baseUrl,
        callId: sampleCallId,
        userId: 'receiver-2',
        client: mockClient,
      );

      expect(captured.url.toString(), '$baseUrl/api/calls/reject');
      expect(captured.headers['x-user-id'], 'receiver-2');
      expect(captured.headers.containsKey('Authorization'), isFalse);
      expect(jsonDecode(captured.body), {'callId': sampleCallId});

      expect(response.success, isTrue);
      expect(response.data?.status, 'rejected');
    });

    test(
      'endCall uses stored UserStorage userId when no token is passed',
      () async {
        final storage = UserStorage();
        await storage.saveUserId('stored-user-123');

        late http.Request captured;
        final mockClient = MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Call ended successfully',
              'data': {
                'callId': sampleCallId,
                'callerId': 'stored-user-123',
                'receiverId': 'receiver-2',
                'roomName': 'call-$sampleCallId',
                'status': 'ended',
                'createdAt': '2026-12-09T14:29:00.000Z',
                'startedAt': '2026-12-09T14:29:10.000Z',
                'endedAt': '2026-12-09T14:30:10.000Z',
                'duration': 60,
              },
            }),
            200,
          );
        });

        final service = CallService(
          httpClient: mockClient,
          userStorage: storage,
          baseUrl: baseUrl,
        );
        final response = await service.endCall(callId: sampleCallId);

        expect(captured.url.toString(), '$baseUrl/api/calls/end');
        expect(captured.headers['x-user-id'], 'stored-user-123');
        expect(jsonDecode(captured.body), {'callId': sampleCallId});

        expect(response.success, isTrue);
        expect(response.data?.duration, 60);
        expect(response.data?.status, 'ended');
      },
    );

    test('cancelCall reuses cached LiveKit token when available', () async {
      final captured = <http.Request>[];
      final mockClient = MockClient((request) async {
        captured.add(request);
        if (request.url.path == '/token') {
          return http.Response(
            jsonEncode({
              'serverUrl': 'wss://your-livekit-server',
              'participantName': 'caller-1',
              'roomName': 'demo',
              'token': 'cached-livekit-jwt',
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Call cancelled successfully',
            'data': {
              'callId': sampleCallId,
              'status': 'cancelled',
              'endedAt': '2026-12-09T14:30:00.000Z',
            },
          }),
          200,
        );
      });

      final liveKitService = LiveKitService(
        httpClient: mockClient,
        baseUrl: baseUrl,
      );
      await liveKitService.genLiveKitToken(
        roomName: 'demo',
        participantName: 'caller-1',
      );

      final service = CallService(
        httpClient: mockClient,
        liveKitService: liveKitService,
        baseUrl: baseUrl,
      );
      final response = await service.cancelCall(callId: sampleCallId);

      expect(captured, hasLength(2));
      expect(captured[1].url.toString(), '$baseUrl/api/calls/cancel');
      expect(captured[1].headers['Authorization'], 'Bearer cached-livekit-jwt');
      expect(response.success, isTrue);
      expect(response.data?.status, 'cancelled');
    });

    test(
      'returns error response or throws View360CallException with statusCode on 4xx/5xx',
      () async {
        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/accept')) {
            return http.Response(
              jsonEncode({'success': false, 'message': 'Call has expired'}),
              400,
            );
          }
          if (request.url.path.endsWith('/reject')) {
            return http.Response(
              jsonEncode({
                'success': false,
                'message': 'Caller cannot reject their own call',
              }),
              403,
            );
          }
          if (request.url.path.endsWith('/end')) {
            return http.Response(
              jsonEncode({'success': false, 'message': 'Call not found'}),
              404,
            );
          }
          return http.Response(
            jsonEncode({
              'success': false,
              'message': 'Call is no longer available to cancel',
            }),
            409,
          );
        });

        final service = CallService(httpClient: mockClient, baseUrl: baseUrl);

        final acceptErr = await service.acceptCall(
          callId: sampleCallId,
          userId: 'receiver-2',
        );
        expect(acceptErr.success, isFalse);
        expect(acceptErr.statusCode, 400);
        expect(acceptErr.message, 'Call has expired');

        await expectLater(
          () => service.rejectCall(
            callId: sampleCallId,
            userId: 'caller-1',
            throwOnError: true,
          ),
          throwsA(
            isA<View360CallException>()
                .having((e) => e.statusCode, 'statusCode', 403)
                .having(
                  (e) => e.message,
                  'message',
                  'Caller cannot reject their own call',
                ),
          ),
        );

        final endErr = await service.endCall(
          callId: sampleCallId,
          userId: 'caller-1',
        );
        expect(endErr.success, isFalse);
        expect(endErr.statusCode, 404);
        expect(endErr.message, 'Call not found');

        final cancelErr = await service.cancelCall(
          callId: sampleCallId,
          userId: 'caller-1',
        );
        expect(cancelErr.success, isFalse);
        expect(cancelErr.statusCode, 409);
        expect(cancelErr.message, 'Call is no longer available to cancel');
      },
    );

    test('validates callId, baseUrl, and auth credentials', () async {
      final service = CallService(baseUrl: baseUrl);

      final blankCallId = await service.acceptCall(
        callId: '   ',
        userId: 'receiver-2',
      );
      expect(blankCallId.success, isFalse);
      expect(blankCallId.message, contains('callId is empty'));

      final missingAuth = await service.cancelCall(callId: sampleCallId);
      expect(missingAuth.success, isFalse);
      expect(
        missingAuth.message,
        contains('missing authentication credentials'),
      );

      final noBaseUrlService = CallService();
      final missingBaseUrl = await noBaseUrlService.endCall(
        callId: sampleCallId,
        userId: 'caller-1',
      );
      expect(missingBaseUrl.success, isFalse);
      expect(missingBaseUrl.message, contains('baseUrl is null or empty'));
    });
  });

  group('View360Call lifecycle API integration', () {
    test(
      'delegates acceptCallById, rejectCallById, endCall, and cancelCall with userId',
      () async {
        final requests = <http.Request>[];
        final mockClient = MockClient((request) async {
          requests.add(request);
          if (request.url.path.endsWith('/accept')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'message': 'Call accepted successfully',
                'data': {
                  'callId': sampleCallId,
                  'roomName': 'call-$sampleCallId',
                  'serverUrl': 'wss://your-livekit-server',
                  'caller': {'participantName': 'caller-1', 'token': 'tok-c'},
                  'receiver': {'participantName': 'user-99', 'token': 'tok-r'},
                  'status': 'accepted',
                },
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/reject')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'message': 'Call rejected successfully',
                'data': {
                  'callId': sampleCallId,
                  'status': 'rejected',
                  'endedAt': '2026-12-09T14:30:00.000Z',
                },
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/end')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'message': 'Call ended successfully',
                'data': {
                  'callId': sampleCallId,
                  'callerId': 'caller-1',
                  'receiverId': 'user-99',
                  'roomName': 'call-$sampleCallId',
                  'status': 'ended',
                  'createdAt': '2026-12-09T14:29:00.000Z',
                  'startedAt': '2026-12-09T14:29:10.000Z',
                  'endedAt': '2026-12-09T14:30:10.000Z',
                  'duration': 60,
                },
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Call cancelled successfully',
              'data': {
                'callId': sampleCallId,
                'status': 'cancelled',
                'endedAt': '2026-12-09T14:30:00.000Z',
              },
            }),
            200,
          );
        });

        final call = View360Call(
          config: const View360CallConfig(
            apiBaseUrl: baseUrl,
            userId: 'user-99',
          ),
          callService: CallService(httpClient: mockClient, baseUrl: baseUrl),
        );

        final accepted = await call.acceptCallById(
          callId: sampleCallId,
          dismissNotification: false,
        );
        final rejected = await call.rejectCallById(
          callId: sampleCallId,
          dismissNotification: false,
        );
        final ended = await call.endCall(
          callId: sampleCallId,
          dismissNotification: false,
        );
        final cancelled = await call.cancelCall(
          sampleCallId,
          dismissNotification: false,
        );

        expect(requests, hasLength(4));
        for (final req in requests) {
          expect(req.headers['x-user-id'], 'user-99');
          expect(jsonDecode(req.body), {'callId': sampleCallId});
        }

        expect(accepted.data?.status, 'accepted');
        expect(accepted.data?.receiver?.token, 'tok-r');
        expect(rejected.data?.status, 'rejected');
        expect(ended.data?.duration, 60);
        expect(cancelled.data?.status, 'cancelled');
      },
    );
  });
}

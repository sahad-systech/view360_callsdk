import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:view360_call/view360_call.dart';

void main() {
  group('CallInitiationResponse', () {
    test('parses response JSON and serializes back', () {
      const jsonMap = {
        'success': true,
        'message': 'Call initiated successfully',
        'data': {
          'callId': '9cb6d067-2971-4cc6-9d77-7f8dc9ecfb6a',
          'callerId': '8add17f2-3f42-48b8-b8f1-a697e710403b',
          'receiverId': '9587',
          'roomName': 'call-9cb6d067-2971-4cc6-9d77-7f8dc9ecfb6a',
          'status': 'ringing',
        },
      };

      final response = CallInitiationResponse.fromJson(
        jsonMap,
        statusCode: 200,
      );

      expect(response.success, isTrue);
      expect(response.message, 'Call initiated successfully');
      expect(response.statusCode, 200);
      expect(response.data?.callId, '9cb6d067-2971-4cc6-9d77-7f8dc9ecfb6a');
      expect(response.data?.callerId, '8add17f2-3f42-48b8-b8f1-a697e710403b');
      expect(response.data?.receiverId, '9587');
      expect(
        response.data?.roomName,
        'call-9cb6d067-2971-4cc6-9d77-7f8dc9ecfb6a',
      );
      expect(response.data?.status, 'ringing');
      expect(response.toJson(), jsonMap);
    });
  });

  group('CallService.initiateCall', () {
    test('buildInitiateCallUri constructs /api/calls/initiate URI cleanly', () {
      expect(
        CallService.buildInitiateCallUri('https://51.170.91.54').toString(),
        'https://51.170.91.54/api/calls/initiate',
      );
      expect(
        CallService.buildInitiateCallUri('https://51.170.91.54/').toString(),
        'https://51.170.91.54/api/calls/initiate',
      );
      expect(
        CallService.buildInitiateCallUri('https://51.170.91.54/api').toString(),
        'https://51.170.91.54/api/calls/initiate',
      );
    });

    test(
      'generates LiveKit bearer token via /token when not cached and POSTs receiverId',
      () async {
        final capturedRequests = <http.Request>[];
        final mockClient = MockClient((request) async {
          capturedRequests.add(request);
          if (request.url.toString() == 'https://51.170.91.54/token') {
            return http.Response(
              jsonEncode({
                'serverUrl': 'wss://51.170.91.54:7883',
                'participantName': '8add17f2-3f42-48b8-b8f1-a697e710403b',
                'roomName': 'call-9587',
                'token': 'livekit_jwt_token_abc',
              }),
              200,
            );
          }
          if (request.url.toString() ==
              'https://51.170.91.54/api/calls/initiate') {
            return http.Response(
              jsonEncode({
                'success': true,
                'message': 'Call initiated successfully',
                'data': {
                  'callId': '9cb6d067-2971-4cc6-9d77-7f8dc9ecfb6a',
                  'callerId': '8add17f2-3f42-48b8-b8f1-a697e710403b',
                  'receiverId': '9587',
                  'roomName': 'call-9cb6d067-2971-4cc6-9d77-7f8dc9ecfb6a',
                  'status': 'ringing',
                },
              }),
              200,
            );
          }
          return http.Response('Not Found', 404);
        });

        final liveKitService = LiveKitService(
          httpClient: mockClient,
          baseUrl: 'https://51.170.91.54',
        );
        final callService = CallService(
          httpClient: mockClient,
          liveKitService: liveKitService,
          baseUrl: 'https://51.170.91.54',
        );

        final response = await callService.initiateCall(
          receiverId: '9587',
          participantName: '8add17f2-3f42-48b8-b8f1-a697e710403b',
        );

        expect(capturedRequests, hasLength(2));
        expect(
          capturedRequests[0].url.toString(),
          'https://51.170.91.54/token',
        );
        expect(
          capturedRequests[1].url.toString(),
          'https://51.170.91.54/api/calls/initiate',
        );
        expect(
          capturedRequests[1].headers['Authorization'],
          'Bearer livekit_jwt_token_abc',
        );
        expect(jsonDecode(capturedRequests[1].body), {'receiverId': '9587'});

        expect(response.success, isTrue);
        expect(response.data?.callId, '9cb6d067-2971-4cc6-9d77-7f8dc9ecfb6a');
        expect(
          response.data?.roomName,
          'call-9cb6d067-2971-4cc6-9d77-7f8dc9ecfb6a',
        );
        expect(response.data?.status, 'ringing');
      },
    );

    test('reuses cached LiveKit token without calling /token again', () async {
      final capturedRequests = <http.Request>[];
      final mockClient = MockClient((request) async {
        capturedRequests.add(request);
        if (request.url.toString() == 'https://51.170.91.54/token') {
          return http.Response(
            jsonEncode({
              'serverUrl': 'wss://51.170.91.54:7883',
              'participantName': 'usera',
              'roomName': 'demo',
              'token': 'cached_jwt_token',
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Call initiated successfully',
            'data': {
              'callId': '9cb6d067-2971-4cc6-9d77-7f8dc9ecfb6a',
              'callerId': '8add17f2-3f42-48b8-b8f1-a697e710403b',
              'receiverId': '9587',
              'roomName': 'call-9cb6d067-2971-4cc6-9d77-7f8dc9ecfb6a',
              'status': 'ringing',
            },
          }),
          200,
        );
      });

      final liveKitService = LiveKitService(
        httpClient: mockClient,
        baseUrl: 'https://51.170.91.54',
      );
      await liveKitService.genLiveKitToken(
        roomName: 'demo',
        participantName: 'usera',
      );

      final call = View360Call(
        config: const View360CallConfig(
          apiBaseUrl: 'https://51.170.91.54',
          userId: '8add17f2-3f42-48b8-b8f1-a697e710403b',
        ),
        liveKitService: liveKitService,
        callService: CallService(
          httpClient: mockClient,
          liveKitService: liveKitService,
          baseUrl: 'https://51.170.91.54',
        ),
      );

      final response = await call.initiateCall(receiverId: '9587');

      // 1st request: genLiveKitToken, 2nd request: /api/calls/initiate (no extra /token call)
      expect(capturedRequests, hasLength(2));
      expect(
        capturedRequests[1].headers['Authorization'],
        'Bearer cached_jwt_token',
      );
      expect(response.success, isTrue);
      expect(response.data?.receiverId, '9587');
    });

    test(
      'throws View360CallException on error when throwOnError is true',
      () async {
        final mockClient = MockClient((_) async {
          return http.Response(
            jsonEncode({'success': false, 'message': 'Unauthorized'}),
            401,
          );
        });

        final callService = CallService(
          httpClient: mockClient,
          baseUrl: 'https://51.170.91.54',
        );

        await expectLater(
          () => callService.initiateCall(
            receiverId: '9587',
            bearerToken: 'bad_token',
            throwOnError: true,
          ),
          throwsA(isA<View360CallException>()),
        );
      },
    );
  });
}

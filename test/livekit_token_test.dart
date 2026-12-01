import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:view360_call/view360_call.dart';

void main() {
  group('LiveKitTokenResponse', () {
    test('parses flat JSON response and serializes back', () {
      const jsonMap = {
        'serverUrl': 'wss://51.170.91.54:7883',
        'participantName': 'usera',
        'roomName': 'demo',
        'token': 'eyJ6A09F4lJiL29qpXo',
      };

      final response = LiveKitTokenResponse.fromJson(jsonMap, statusCode: 200);

      expect(response.serverUrl, 'wss://51.170.91.54:7883');
      expect(response.participantName, 'usera');
      expect(response.roomName, 'demo');
      expect(response.token, 'eyJ6A09F4lJiL29qpXo');
      expect(response.statusCode, 200);
      expect(response.hasToken, isTrue);
      expect(response.toJson(), jsonMap);
    });
  });

  group('LiveKitService.genLiveKitToken', () {
    test('buildTokenUri constructs /token URI cleanly', () {
      expect(
        LiveKitService.buildTokenUri('https://51.170.91.54').toString(),
        'https://51.170.91.54/token',
      );
      expect(
        LiveKitService.buildTokenUri('https://51.170.91.54/').toString(),
        'https://51.170.91.54/token',
      );
      expect(
        LiveKitService.buildTokenUri('https://51.170.91.54/token').toString(),
        'https://51.170.91.54/token',
      );
    });

    test('POSTs roomName and participantName and caches response', () async {
      late http.Request capturedRequest;
      final mockClient = MockClient((request) async {
        capturedRequest = request;
        return http.Response(
          jsonEncode({
            'serverUrl': 'wss://51.170.91.54:7883',
            'participantName': 'usera',
            'roomName': 'demo',
            'token': 'eyJ6A09F4lJiL29qpXo',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = LiveKitService(
        httpClient: mockClient,
        baseUrl: 'https://51.170.91.54',
      );

      final result = await service.genLiveKitToken(
        roomName: 'demo',
        participantName: 'usera',
      );

      expect(capturedRequest.method, 'POST');
      expect(
        capturedRequest.url.toString(),
        'https://51.170.91.54/token',
      );
      expect(
        capturedRequest.headers['Content-Type'],
        contains('application/json'),
      );
      expect(jsonDecode(capturedRequest.body), {
        'roomName': 'demo',
        'participantName': 'usera',
      });

      expect(result.serverUrl, 'wss://51.170.91.54:7883');
      expect(result.token, 'eyJ6A09F4lJiL29qpXo');
      expect(service.cachedToken, 'eyJ6A09F4lJiL29qpXo');
      expect(service.cachedServerUrl, 'wss://51.170.91.54:7883');
      expect(service.lastTokenResponse, result);
    });

    test('throws View360CallException on non-2xx response', () async {
      final mockClient = MockClient(
        (_) async => http.Response('{"error": "unauthorized"}', 401),
      );

      final service = LiveKitService(
        httpClient: mockClient,
        baseUrl: 'https://51.170.91.54',
      );

      await expectLater(
        () => service.genLiveKitToken(
          roomName: 'demo',
          participantName: 'usera',
        ),
        throwsA(isA<View360CallException>()),
      );
    });
  });

  group('View360Call.genLiveKitToken', () {
    test('delegates to LiveKitService using config.apiBaseUrl', () async {
      final mockClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'serverUrl': 'wss://51.170.91.54:7883',
            'participantName': 'usera',
            'roomName': 'demo',
            'token': 'eyJ6A09F4lJiL29qpXo',
          }),
          200,
        ),
      );

      final liveKitService = LiveKitService(httpClient: mockClient);
      final call = View360Call(
        config: const View360CallConfig(
          apiBaseUrl: 'https://51.170.91.54',
          roomName: 'demo',
          participantName: 'usera',
        ),
        liveKitService: liveKitService,
      );

      final result = await call.genLiveKitToken(
        roomName: 'demo',
        participantName: 'usera',
      );

      expect(result.token, 'eyJ6A09F4lJiL29qpXo');
      expect(call.liveKitToken, 'eyJ6A09F4lJiL29qpXo');
      expect(call.liveKitServerUrl, 'wss://51.170.91.54:7883');
    });
  });
}

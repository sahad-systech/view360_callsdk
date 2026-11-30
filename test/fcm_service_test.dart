import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:view360_call/view360_call.dart';

class MockHttpClient extends http.BaseClient {
  final Future<http.Response> Function(http.BaseRequest request) handler;
  MockHttpClient(this.handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await handler(request);
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
    );
  }
}

class FakeFCMService extends FCMService {
  final String? tokenToReturn;
  FakeFCMService({
    this.tokenToReturn,
    super.httpClient,
    super.baseUrl,
    super.userId,
    super.deviceId,
    super.deviceType,
  });

  @override
  Future<String?> getToken({
    String? vapidKey,
    String? userId,
    String? baseUrl,
    String? deviceId,
    String? deviceType,
    bool registerToServer = true,
  }) async {
    final token = tokenToReturn;
    if (token != null && registerToServer) {
      final targetUserId = userId ?? this.userId;
      final targetBaseUrl = baseUrl ?? this.baseUrl;
      if (targetUserId != null && targetBaseUrl != null) {
        await registerTokenToServer(
          fcmToken: token,
          userId: targetUserId,
          baseUrl: targetBaseUrl,
          deviceId: deviceId ?? this.deviceId,
          deviceType: deviceType ?? this.deviceType,
        );
      }
    }
    return token;
  }
}

void main() {
  group('FCMService Backend Registration API', () {
    test('successfully sends POST /api/users/fcm-token with required headers and body', () async {
      http.BaseRequest? capturedRequest;
      String? capturedBody;

      final mockClient = MockHttpClient((request) async {
        capturedRequest = request;
        if (request is http.Request) {
          capturedBody = request.body;
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'FCM token registered successfully',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = FCMService(
        httpClient: mockClient,
        baseUrl: 'https://backend.example.com',
        userId: 'test-user-id-123',
        deviceId: 'device-abc-999',
        deviceType: 'android',
      );

      final result = await service.registerTokenToServer(
        fcmToken: 'mock-fcm-token-xyz',
        userId: 'test-user-id-123',
      );

      expect(result, isTrue);
      expect(capturedRequest, isNotNull);
      expect(capturedRequest!.method, 'POST');
      expect(
        capturedRequest!.url.toString(),
        'https://backend.example.com/api/users/fcm-token',
      );
      expect(capturedRequest!.headers['content-type'], contains('application/json'));

      expect(capturedBody, isNotNull);
      final decodedBody = jsonDecode(capturedBody!) as Map<String, dynamic>;
      expect(decodedBody['userId'], 'test-user-id-123');
      expect(decodedBody['fcmToken'], 'mock-fcm-token-xyz');
      expect(decodedBody['deviceType'], 'android');
      expect(decodedBody['deviceId'], 'device-abc-999');
    });

    test('handles baseUrl ending with /api without repeating /api', () async {
      String? requestUrl;

      final mockClient = MockHttpClient((request) async {
        requestUrl = request.url.toString();
        return http.Response('{"success": true}', 200);
      });

      final service = FCMService(httpClient: mockClient);

      await service.registerTokenToServer(
        fcmToken: 'tok-1',
        userId: 'user-1',
        baseUrl: 'https://backend.example.com/api/',
      );

      expect(requestUrl, 'https://backend.example.com/api/users/fcm-token');
    });

    test('returns false when server returns non-200 and throwOnError is false', () async {
      final mockClient = MockHttpClient((request) async {
        return http.Response(
          jsonEncode({'error': 'Internal server error'}),
          500,
        );
      });

      final service = FCMService(
        httpClient: mockClient,
        baseUrl: 'https://backend.example.com',
      );

      final success = await service.registerTokenToServer(
        fcmToken: 'tok-1',
        userId: 'user-1',
        throwOnError: false,
      );

      expect(success, isFalse);
    });

    test('throws View360CallException when server returns error and throwOnError is true', () async {
      final mockClient = MockHttpClient((request) async {
        return http.Response('Unauthorized', 401);
      });

      final service = FCMService(
        httpClient: mockClient,
        baseUrl: 'https://backend.example.com',
      );

      expect(
        () => service.registerTokenToServer(
          fcmToken: 'tok-1',
          userId: 'user-1',
          throwOnError: true,
        ),
        throwsA(isA<View360CallException>()),
      );
    });

    test('returns false when baseUrl is null or empty', () async {
      final service = FCMService();
      final success = await service.registerTokenToServer(
        fcmToken: 'tok-1',
        userId: 'user-1',
        baseUrl: null,
      );

      expect(success, isFalse);
    });

    test('static sendTokenToServer registers token directly', () async {
      bool called = false;
      final mockClient = MockHttpClient((request) async {
        called = true;
        return http.Response('{"success": true}', 200);
      });

      final success = await FCMService.sendTokenToServer(
        fcmToken: 'token-direct',
        userId: 'user-direct',
        baseUrl: 'https://api.mycall.com',
        client: mockClient,
      );

      expect(success, isTrue);
      expect(called, isTrue);
    });
  });

  group('View360Call SDK Initialization with FCM API Registration', () {
    test('registers FCM token during View360Call.initialize() using config', () async {
      Map<String, dynamic>? sentBody;
      String? sentUrl;

      final mockClient = MockHttpClient((request) async {
        sentUrl = request.url.toString();
        if (request is http.Request) {
          sentBody = jsonDecode(request.body);
        }
        return http.Response(
          jsonEncode({'success': true, 'message': 'FCM token registered successfully'}),
          200,
        );
      });

      final config = View360CallConfig(
        serverUrl: 'wss://livekit.example.com',
        apiBaseUrl: 'https://api.example.com',
        userId: 'caller-john',
        deviceId: 'device-pixel-8',
        deviceType: 'android',
        tokenProvider: ({required roomName, required participantName}) async => 'token',
      );

      final fakeFcm = FakeFCMService(
        tokenToReturn: 'fcm-device-token-12345',
        httpClient: mockClient,
      );

      final call = View360Call(
        config: config,
        fcmService: fakeFcm,
      );

      await call.initialize();

      expect(sentUrl, 'https://api.example.com/api/users/fcm-token');
      expect(sentBody, isNotNull);
      expect(sentBody!['userId'], 'caller-john');
      expect(sentBody!['fcmToken'], 'fcm-device-token-12345');
      expect(sentBody!['deviceType'], 'android');
      expect(sentBody!['deviceId'], 'device-pixel-8');
    });

    test('derives HTTP base URL from serverUrl when apiBaseUrl is not specified', () async {
      String? sentUrl;

      final mockClient = MockHttpClient((request) async {
        sentUrl = request.url.toString();
        return http.Response('{"success": true}', 200);
      });

      final config = View360CallConfig(
        serverUrl: 'wss://call-backend.example.com',
        userId: 'caller-jane',
        tokenProvider: ({required roomName, required participantName}) async => 'token',
      );

      final fakeFcm = FakeFCMService(
        tokenToReturn: 'token-abc',
        httpClient: mockClient,
      );

      final call = View360Call(
        config: config,
        fcmService: fakeFcm,
      );

      await call.initialize();

      expect(sentUrl, 'https://call-backend.example.com/api/users/fcm-token');
    });
  });
}

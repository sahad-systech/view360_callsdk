import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:view360_call/src/services/fcm_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Future<Map<String, dynamic>> register(
    TargetPlatform platform,
    String? voipToken,
  ) async {
    debugDefaultTargetPlatformOverride = platform;
    late Map<String, dynamic> body;
    final service = FCMService(
      httpClient: MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{}', 200);
      }),
      apnsEnv: 'sandbox',
      voipTokenProvider: () async => voipToken,
    );
    await service.registerTokenToServer(
      fcmToken: 'fcm',
      userId: 'user',
      baseUrl: 'https://example.com',
    );
    return body;
  }

  test('iOS sends the VoIP token and APNs environment', () async {
    final body = await register(TargetPlatform.iOS, 'abc123');
    expect(body['voipToken'], 'abc123');
    expect(body['apnsEnv'], 'sandbox');
  });

  test('iOS omits both fields until a VoIP token exists', () async {
    final body = await register(TargetPlatform.iOS, '');
    expect(body.containsKey('voipToken'), isFalse);
    expect(body.containsKey('apnsEnv'), isFalse);
  });

  test('Android never sends VoIP fields', () async {
    final body = await register(TargetPlatform.android, 'abc123');
    expect(body.containsKey('voipToken'), isFalse);
  });
}

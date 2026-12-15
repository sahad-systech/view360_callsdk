import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:view360_call/view360_call.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('UserRegistrationResponse', () {
    test('parses 409 conflict payload with existing user data', () {
      const jsonMap = {
        'success': false,
        'message': 'A user with this email already exists',
        'data': {
          'id': '6671',
          'name': 'uu',
          'email': 'uu@example.com',
          'createdAt': '2026-12-04T19:44:48.768Z',
        },
      };

      final response = UserRegistrationResponse.fromJson(
        jsonMap,
        statusCode: 409,
      );

      expect(response.success, isFalse);
      expect(response.statusCode, 409);
      expect(response.isAlreadyRegistered, isTrue);
      expect(response.hasUserId, isTrue);
      expect(response.hasUsableUser, isTrue);
      expect(response.data?.id, '6671');
      expect(response.data?.name, 'uu');
      expect(response.data?.email, 'uu@example.com');
    });
  });

  group('UserService.registerUser', () {
    test(
      'stores userId when server returns 409 Conflict with user data',
      () async {
        final mockClient = MockClient((request) async {
          expect(
            request.url.toString(),
            'https://api.example.com/api/users/register',
          );
          return http.Response(
            jsonEncode({
              'success': false,
              'message': 'A user with this email already exists',
              'data': {
                'id': '6671',
                'name': 'uu',
                'email': 'uu@example.com',
                'createdAt': '2026-12-04T19:44:48.768Z',
              },
            }),
            409,
            headers: {'content-type': 'application/json'},
          );
        });

        final storage = UserStorage();
        final service = UserService(
          httpClient: mockClient,
          storage: storage,
          baseUrl: 'https://api.example.com',
        );

        final response = await service.registerUser(
          name: 'uu',
          email: 'uu@example.com',
          throwOnError: true,
        );

        expect(response.statusCode, 409);
        expect(response.data?.id, '6671');
        expect(service.userId, '6671');
        expect(await storage.getUserId(), '6671');
      },
    );

    test(
      'throws on 409 Conflict when user data is missing and throwOnError is true',
      () async {
        final mockClient = MockClient((_) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'message': 'A user with this email already exists',
            }),
            409,
          );
        });

        final service = UserService(
          httpClient: mockClient,
          storage: UserStorage(),
          baseUrl: 'https://api.example.com',
        );

        await expectLater(
          () => service.registerUser(
            name: 'uu',
            email: 'uu@example.com',
            throwOnError: true,
          ),
          throwsA(isA<View360CallException>()),
        );
        expect(service.userId, isNull);
      },
    );
  });

  group('FCMService.registerUser', () {
    test(
      'stores userId on 409 Conflict so registerTokenToServer succeeds',
      () async {
        final capturedRequests = <http.Request>[];
        final mockClient = MockClient((request) async {
          capturedRequests.add(request);
          if (request.url.path.endsWith('/users/register')) {
            return http.Response(
              jsonEncode({
                'success': false,
                'message': 'A user with this email already exists',
                'data': {
                  'id': '6671',
                  'name': 'uu',
                  'email': 'uu@example.com',
                  'createdAt': '2026-12-04T19:44:48.768Z',
                },
              }),
              409,
            );
          }
          if (request.url.path.endsWith('/users/fcm-token')) {
            return http.Response(jsonEncode({'success': true}), 200);
          }
          return http.Response('Not Found', 404);
        });

        final fcmService = FCMService(
          httpClient: mockClient,
          userStorage: UserStorage(),
          baseUrl: 'https://api.example.com',
        );

        final regResponse = await fcmService.registerUser(
          name: 'uu',
          email: 'uu@example.com',
        );

        expect(regResponse.statusCode, 409);
        expect(fcmService.userId, '6671');

        final tokenRegistered = await fcmService.registerTokenToServer(
          fcmToken: 'fcm_token_123',
        );

        expect(tokenRegistered, isTrue);
        expect(capturedRequests, hasLength(2));
        expect(jsonDecode(capturedRequests[1].body), {
          'userId': '6671',
          'fcmToken': 'fcm_token_123',
          'deviceType': FCMService.getDefaultDeviceType(),
        });
      },
    );
  });
}

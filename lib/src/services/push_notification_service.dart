import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../core/view360_logger.dart';
import 'incoming_call_parser.dart';

/// Sets up push notifications for the host app: permission prompt, iOS
/// foreground presentation, the Android channel, and foreground display of
/// ordinary (non-call) FCM messages.
///
/// Call-related payloads (`incoming_call` / `cancel_call`) are skipped here;
/// they are handled by the call SDK's native incoming-call UI.
class View360Push {
  View360Push._();
  static final View360Push instance = View360Push._();

  static const String channelId = 'high_importance_channel';
  static const String channelName = 'High Importance Notifications';
  static const String channelDescription =
      'This channel is used for important notifications.';

  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();

  Future<void>? _initFuture;
  StreamSubscription<RemoteMessage>? _onMessageSub;

  /// Called with the notification payload when the user taps a local
  /// notification shown by this service.
  void Function(String? payload)? onNotificationTap;

  /// Idempotent. Firebase must already be initialized.
  Future<void> initialize() => _initFuture ??= _initialize();

  Future<void> _initialize() async {
    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      View360Logger.debug(
        '[View360Push] Permission: ${settings.authorizationStatus}',
      );

      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );

      await _local.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
        onDidReceiveNotificationResponse: (response) =>
            onNotificationTap?.call(response.payload),
      );

      await _local
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(
            const AndroidNotificationChannel(
              channelId,
              channelName,
              description: channelDescription,
              importance: Importance.high,
            ),
          );

      _onMessageSub = FirebaseMessaging.onMessage.listen(_onForegroundMessage);
    } catch (e) {
      // Allow a later retry if setup failed.
      _initFuture = null;
      View360Logger.debug('[View360Push] Initialization failed: $e');
    }
  }

  /// Extracts display fields for a foreground FCM [message]. Returns `null`
  /// for call lifecycle messages, messages iOS already presents, or messages
  /// with nothing to show.
  @visibleForTesting
  static ({String? title, String? body, String? payload})?
  extractForegroundNotification(
    RemoteMessage message, {
    TargetPlatform? platform,
  }) {
    if (IncomingCallParser.isIncomingCall(message.data) ||
        IncomingCallParser.isCancelCall(message.data)) {
      return null;
    }

    // iOS presents messages with a `notification` payload itself.
    if ((platform ?? defaultTargetPlatform) == TargetPlatform.iOS &&
        message.notification != null) {
      return null;
    }

    final title =
        message.notification?.title ?? message.data['title']?.toString();
    final body =
        message.notification?.body ??
        message.data['body']?.toString() ??
        message.data['message']?.toString();

    if ((title == null || title.trim().isEmpty) &&
        (body == null || body.trim().isEmpty)) {
      return null;
    }

    return (
      title: title,
      body: body,
      payload: message.data.isNotEmpty ? jsonEncode(message.data) : null,
    );
  }

  Future<void> _onForegroundMessage(RemoteMessage message) async {
    final display = extractForegroundNotification(message);
    if (display == null) return;
    await show(
      id: (message.messageId ?? '${DateTime.now().microsecondsSinceEpoch}')
              .hashCode &
          0x7fffffff,
      title: display.title,
      body: display.body,
      payload: display.payload,
    );
  }

  /// Shows a local notification on the SDK's high-importance channel.
  Future<void> show({
    required int id,
    String? title,
    String? body,
    String? payload,
  }) {
    return _local.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelName,
          channelDescription: channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          presentBanner: true,
          presentList: true,
        ),
      ),
      payload: payload,
    );
  }

  Future<void> dispose() async {
    await _onMessageSub?.cancel();
    _onMessageSub = null;
    _initFuture = null;
  }
}

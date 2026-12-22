// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../manager/view360_call_manager.dart';
import '../manager/view360_call_ui.dart';
import '../models/incoming_call_event.dart';
import '../view360_call.dart';
import 'active_call_screen.dart';
import 'call_connection_screen.dart';
import 'incoming_call_screen.dart';
import 'view360_call_theme.dart';

/// Ready-made call screens (incoming, connecting, in-call) for
/// [View360CallManager]. Hosts that don't need custom screens pass an instance
/// as `ui` and write no call UI at all:
///
/// ```dart
/// final navigatorKey = GlobalKey<NavigatorState>();
/// final manager = View360CallManager(
///   ui: View360DefaultCallUi(navigatorKey: navigatorKey),
///   apiBaseUrl: '...',
///   serverUrl: '...',
/// );
/// MaterialApp(navigatorKey: navigatorKey, ...);
/// ```
///
/// The manager binds itself to this object when constructed. Hosts that want a
/// different look implement [View360CallUi] instead.
class View360DefaultCallUi implements View360CallUi {
  View360DefaultCallUi({
    this.navigatorKey,
    this.fontFamily,
    this.theme = const View360CallTheme(),
  });

  /// Root navigator used to present the screens. Must be the same key passed
  /// to `MaterialApp.navigatorKey`. May be assigned later.
  GlobalKey<NavigatorState>? navigatorKey;

  /// Font family applied to all call screens. Defaults to the app theme's font.
  final String? fontFamily;

  /// Colors for the call screens. Only override what you want to change.
  final View360CallTheme theme;

  /// Set by [View360CallManager] when it is constructed with this UI.
  View360CallManager? manager;

  NavigatorState? get _nav => navigatorKey?.currentState;

  Widget _wrap(Widget child) {
    final styled = fontFamily == null
        ? child
        : DefaultTextStyle.merge(
            style: TextStyle(fontFamily: fontFamily),
            child: child,
          );
    return View360CallThemeScope(theme: theme, child: styled);
  }

  void _pop() {
    final nav = _nav;
    if (nav != null && nav.canPop()) nav.pop();
  }

  @override
  Future<void>? showIncoming(IncomingCallEvent event) {
    final manager = this.manager;
    if (manager == null) return null;
    return _nav?.push(
      MaterialPageRoute(
        builder: (_) =>
            _wrap(View360IncomingCallScreen(manager: manager, event: event)),
      ),
    );
  }

  @override
  void dismissIncoming() => _pop();

  @override
  Future<void>? showConnection({
    required View360Call call,
    required bool isCaller,
    required String participantName,
    required String remoteDisplayName,
    String? callId,
    String? roomName,
    String? targetUserId,
  }) {
    final manager = this.manager;
    if (manager == null) return null;
    return _nav?.push(
      MaterialPageRoute(
        builder: (_) => _wrap(
          View360ConnectionScreen(
            manager: manager,
            call: call,
            isCaller: isCaller,
            callId: callId,
            participantName: participantName,
            remoteDisplayName: remoteDisplayName,
            roomName: roomName,
            targetUserId: targetUserId,
          ),
        ),
      ),
    );
  }

  @override
  void dismissConnection() => _pop();

  @override
  Future<void>? showActive({
    required View360Call call,
    required String callId,
    required String participantName,
    required String roomName,
  }) {
    final manager = this.manager;
    if (manager == null) return null;
    return _nav?.pushReplacement(
      MaterialPageRoute(
        builder: (_) => _wrap(
          View360ActiveCallScreen(
            manager: manager,
            call: call,
            callId: callId,
            participantName: participantName,
            roomName: roomName,
          ),
        ),
      ),
    );
  }

  @override
  void dismissActive() => _pop();

  @override
  void showError(String message) => showErrorWithAction(message);

  /// Like [showError], with an optional action button on the snackbar (for
  /// example "Settings" to fix a denied permission).
  void showErrorWithAction(
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final context = navigatorKey?.currentContext;
    if (context == null) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: theme.dangerDark,
          behavior: SnackBarBehavior.floating,
          action: actionLabel != null && onAction != null
              ? SnackBarAction(
                  label: actionLabel,
                  textColor: Colors.white,
                  onPressed: onAction,
                )
              : null,
        ),
      );
  }
}

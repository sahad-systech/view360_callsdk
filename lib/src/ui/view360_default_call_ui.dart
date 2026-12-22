import 'package:material_ui/material_ui.dart';

import '../manager/view360_call_manager.dart';
import '../manager/view360_call_ui.dart';
import '../models/incoming_call_event.dart';
import '../view360_call.dart';
import 'screens/view360_active_call_screen.dart';
import 'screens/view360_call_connection_screen.dart';
import 'screens/view360_incoming_call_screen.dart';
import 'view360_call_theme.dart';

/// Ready-made call screens for [View360CallManager].
///
/// Pass it as the manager's `ui` and give it your app's navigator key:
///
/// ```dart
/// final navigatorKey = GlobalKey<NavigatorState>();
///
/// final calls = View360CallManager(
///   ui: View360DefaultCallUi(navigatorKey: navigatorKey),
///   serverUrl: 'wss://livekit.example.com',
///   apiBaseUrl: 'https://api.example.com',
/// );
///
/// MaterialApp(navigatorKey: navigatorKey, ...);
/// ```
///
/// Restyle it with [theme]. For a fully custom look, implement
/// [View360CallUi] yourself instead; the screens in this library
/// ([View360IncomingCallScreen], [View360CallConnectionScreen],
/// [View360ActiveCallScreen]) can still be reused one at a time.
class View360DefaultCallUi implements View360CallUi, View360CallManagerAware {
  View360DefaultCallUi({
    this.navigatorKey,
    this.theme = const View360CallTheme(),
    this.appName = 'View360',
    this.showRoomName = false,
    this.ringTimeout = const Duration(seconds: 45),
  });

  /// Navigator the call screens are pushed on: the key given to your
  /// `MaterialApp`. May be set after construction, but before the first call.
  GlobalKey<NavigatorState>? navigatorKey;

  /// Colors and fonts of the call screens.
  final View360CallTheme theme;

  /// Shown on the ringing screen as "`appName` Voice Call".
  final String appName;

  /// Shows the LiveKit room name on the call screens, for debugging.
  final bool showRoomName;

  /// How long an outgoing call rings before it is cancelled as unanswered.
  final Duration ringTimeout;

  View360CallManager? _manager;
  Route<void>? _incomingRoute;
  Route<void>? _connectionRoute;
  Route<void>? _activeRoute;

  /// Name of the other party in the call being set up, carried from the
  /// connecting screen to the in-call screen.
  String? _remoteDisplayName;

  @override
  void attachManager(View360CallManager manager) => _manager = manager;

  View360CallManager get _requireManager =>
      _manager ??
      (throw StateError(
        'View360DefaultCallUi is not attached to a View360CallManager. '
        'Pass it as the `ui` of a View360CallManager.',
      ));

  NavigatorState? get _navigator => navigatorKey?.currentState;

  Future<void>? _push(Route<void> route) => _navigator?.push(route);

  /// Removes [route] if it is still on the stack, wherever it is.
  void _remove(Route<void>? route) {
    if (route == null || !route.isActive) return;
    final navigator = route.navigator;
    if (navigator == null) return;
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  Route<void> _route(WidgetBuilder builder) =>
      MaterialPageRoute<void>(builder: builder);

  @override
  Future<void>? showIncoming(IncomingCallEvent event) {
    if (_navigator == null) return null;
    final manager = _requireManager;
    final route = _route(
      (_) => View360IncomingCallScreen(
        manager: manager,
        event: event,
        theme: theme,
        appName: appName,
      ),
    );
    _incomingRoute = route;
    return _push(route);
  }

  @override
  void dismissIncoming() {
    _remove(_incomingRoute);
    _incomingRoute = null;
  }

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
    if (_navigator == null) return null;
    final manager = _requireManager;
    _remoteDisplayName = remoteDisplayName;
    final route = _route(
      (_) => View360CallConnectionScreen(
        manager: manager,
        call: call,
        isCaller: isCaller,
        participantName: participantName,
        remoteDisplayName: remoteDisplayName,
        targetUserId: targetUserId,
        callId: callId,
        roomName: roomName,
        theme: theme,
        showRoomName: showRoomName,
        ringTimeout: ringTimeout,
      ),
    );
    _connectionRoute = route;
    return _push(route);
  }

  @override
  void dismissConnection() {
    _remove(_connectionRoute);
    _connectionRoute = null;
  }

  @override
  Future<void>? showActive({
    required View360Call call,
    required String callId,
    required String participantName,
    required String roomName,
  }) {
    final navigator = _navigator;
    if (navigator == null) return null;
    final manager = _requireManager;
    final remoteName = _remoteDisplayName ?? participantName;
    final route = _route(
      (_) => View360ActiveCallScreen(
        manager: manager,
        call: call,
        callId: callId,
        remoteDisplayName: remoteName,
        roomName: roomName,
        theme: theme,
        showRoomName: showRoomName,
      ),
    );

    final connection = _connectionRoute;
    _connectionRoute = null;
    _activeRoute = route;

    // Swap the connecting screen for the in-call screen in one transition.
    if (connection != null && connection.isCurrent) {
      return connection.navigator!.pushReplacement(route);
    }
    _remove(connection);
    return navigator.push(route);
  }

  @override
  void dismissActive() {
    _remove(_activeRoute);
    _activeRoute = null;
    _remoteDisplayName = null;
  }

  @override
  void showError(String message) {
    final context = navigatorKey?.currentContext;
    if (context == null) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message, style: theme.text(size: 13)),
          backgroundColor: theme.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

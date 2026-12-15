import '../models/incoming_call_event.dart';
import '../view360_call.dart';

/// UI hooks that [View360CallManager] drives during a call.
///
/// The SDK owns the call flow (what happens and when); the host (or a future
/// SDK-provided default UI) owns how each step is presented.
///
/// `show*` methods return a [Future] that completes when the presented screen
/// is closed, or `null` when the screen could not be presented (for example
/// no navigator is available yet).
abstract class View360CallUi {
  /// Presents the incoming-call (ringing) screen.
  Future<void>? showIncoming(IncomingCallEvent event);

  /// Dismisses the incoming-call screen.
  void dismissIncoming();

  /// Presents the "connecting" screen for an incoming ([isCaller] false) or
  /// outgoing ([isCaller] true) call.
  Future<void>? showConnection({
    required View360Call call,
    required bool isCaller,
    required String participantName,
    required String remoteDisplayName,
    String? callId,
    String? roomName,
    String? targetUserId,
  });

  /// Dismisses the connecting screen.
  void dismissConnection();

  /// Replaces the connecting screen with the in-call screen.
  Future<void>? showActive({
    required View360Call call,
    required String callId,
    required String participantName,
    required String roomName,
  });

  /// Dismisses the in-call screen.
  void dismissActive();

  /// Shows a non-blocking error message to the user.
  void showError(String message);
}

import 'package:flutter/foundation.dart';

/// The type of action triggered on an incoming-call notification.
enum CallActionType {
  accept,
  decline,
  timeout,
  ended,
  custom,
}

/// Represents an event triggered by user interaction with the incoming-call UI.
@immutable
class CallActionEvent {
  /// The unique call identifier.
  final String callId;

  /// The type of action performed by the user or system.
  final CallActionType actionType;

  /// The caller name if available.
  final String? callerName;

  /// Extra metadata passed to the call notification.
  final Map<String, dynamic> extra;

  /// The raw event body from the underlying notification engine.
  final Map<String, dynamic> rawBody;

  const CallActionEvent({
    required this.callId,
    required this.actionType,
    this.callerName,
    this.extra = const {},
    this.rawBody = const {},
  });

  /// The LiveKit room name if present in extra metadata.
  String? get roomName => extra['roomName']?.toString();

  /// The caller identifier if present in extra metadata.
  String? get callerId => extra['callerId']?.toString();

  /// The receiver identifier if present in extra metadata.
  String? get receiverId => extra['receiverId']?.toString();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CallActionEvent &&
          runtimeType == other.runtimeType &&
          callId == other.callId &&
          actionType == other.actionType;

  @override
  int get hashCode => callId.hashCode ^ actionType.hashCode;

  @override
  String toString() {
    return 'CallActionEvent(callId: $callId, actionType: $actionType, callerName: $callerName)';
  }
}

## Unreleased

* Controller now follows LiveKit room events: `reconnecting`, and reset to
  `disconnected` on remote hang-up / room closure, so a new call can connect.
* Native-UI accept marks the CallKit call connected instead of ending it
  (keeps the iOS audio session alive).
* `autoConnectOnAccept` now calls `POST /api/calls/accept` and connects with
  the server's receiver token; new `autoRejectOnDecline` (default true) calls
  `POST /api/calls/reject` when declining on the native UI.
* Hang-up from the native call UI ends the call on the server and leaves the room.
* Calls accepted on the lock screen while the app was terminated are replayed
  on `initialize()`.
* Concurrent accepts for the same call share one request.
* New `authTokenProvider` config for `/api/calls/*` auth; expired cached
  LiveKit tokens are skipped and a 401 retries with `x-user-id`.
* All services share one `UserStorage`; new `View360Call.logout()`.
* `FCMService.registerTokenToServer` accepts `userId` and sends `deviceId`;
  token refresh registers for the current user.
* Logging goes through `View360Logger` (debug builds only); FCM token redacted.
* Missing incoming-call `timestamp` no longer drops the call.
* `initiateCall(connectToRoom: true)` / `connectToInitiatedCall`.
* `initialize()` is safe to call concurrently.

## 0.0.1

* Initial release.

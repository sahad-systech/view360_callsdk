import AVFoundation
import CallKit
import Flutter
import PushKit
import UIKit
import UserNotifications
import flutter_callkit_incoming

/// Base AppDelegate for hosts of the View360 call SDK. It owns everything iOS
/// needs for incoming calls:
///
/// - registers for VoIP pushes and hands the token to CallKit,
/// - reports every VoIP push to CallKit (iOS terminates apps that don't),
/// - starts a headless Flutter engine when a push arrives before the UI engine,
/// - tells WebRTC when CallKit activates/deactivates the audio session.
///
/// Usage in the host's `AppDelegate.swift`:
///
/// ```swift
/// @main
/// @objc class AppDelegate: View360CallAppDelegate, FlutterImplicitEngineDelegate {
///   func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
///     GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
///   }
/// }
/// ```
///
/// (A host that registers plugins in `didFinishLaunchingWithOptions` overrides
/// that method and calls `super`.)
///
/// This must be an AppDelegate base class, not a plugin: the CallKit plugin
/// only reports audio-session changes to `UIApplication.shared.delegate`.
open class View360CallAppDelegate: FlutterAppDelegate, CallkitIncomingAppDelegate,
  PKPushRegistryDelegate
{
  private var voipRegistry: PKPushRegistry?
  private var voipEngine: FlutterEngine?

  /// Name shown by CallKit. Override to change it.
  open var callKitAppName: String { "View360" }

  open override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    let registry = PKPushRegistry(queue: .main)
    registry.delegate = self
    registry.desiredPushTypes = [.voIP]
    voipRegistry = registry
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // MARK: - PKPushRegistryDelegate

  open func pushRegistry(
    _ registry: PKPushRegistry, didUpdate credentials: PKPushCredentials, for type: PKPushType
  ) {
    guard type == .voIP else { return }
    let token = credentials.token.map { String(format: "%02x", $0) }.joined()
    callkitPlugin()?.setDevicePushTokenVoIP(token)
  }

  open func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
    guard type == .voIP else { return }
    callkitPlugin()?.setDevicePushTokenVoIP("")
  }

  // Every VoIP push must be reported to CallKit, or iOS terminates the app and
  // eventually stops delivering VoIP pushes to it.
  open func pushRegistry(
    _ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload,
    for type: PKPushType, completion: @escaping () -> Void
  ) {
    guard type == .voIP, let plugin = callkitPlugin() else {
      completion()
      return
    }

    let body = payload.dictionaryPayload
    func text(_ key: String) -> String { body[key] as? String ?? "" }

    let callId = text("callId")
    let id = UUID(uuidString: callId) == nil ? UUID().uuidString : callId
    let callerName = text("callerName")
    let data = flutter_callkit_incoming.Data(
      id: id, nameCaller: callerName.isEmpty ? text("callerId") : callerName,
      handle: text("callerId"), type: 0)
    data.appName = callKitAppName
    data.handleType = "generic"
    data.supportsGrouping = false
    data.supportsUngrouping = false
    data.extra = [
      "callId": callId,
      "callerId": text("callerId"),
      "receiverId": text("receiverId"),
      "roomName": text("roomName"),
      "callerName": callerName,
      "timestamp": text("timestamp"),
    ]

    // A cancel re-reports the same call (to satisfy the rule above), then ends it.
    let isCancel = text("type") == "cancel_call"
    plugin.showCallkitIncoming(data, fromPushKit: true) {
      if isCancel { plugin.saveEndCall(id, 2) }  // 2 = ended by the remote side
      completion()
    }
  }

  // A push can launch the app in the background before any Flutter engine has
  // registered the plugins. Start a headless one for the CallKit plugin only.
  private func callkitPlugin() -> SwiftFlutterCallkitIncomingPlugin? {
    if SwiftFlutterCallkitIncomingPlugin.sharedInstance == nil {
      let engine = FlutterEngine(name: "view360_voip")
      engine.run(
        withEntrypoint: "view360CallBackgroundMain",
        libraryURI: "package:view360_call/view360_call.dart")
      if let registrar = engine.registrar(forPlugin: "FlutterCallkitIncomingPlugin") {
        SwiftFlutterCallkitIncomingPlugin.register(with: registrar)
      }
      voipEngine = engine
    }
    return SwiftFlutterCallkitIncomingPlugin.sharedInstance
  }

  // MARK: - CallkitIncomingAppDelegate
  //
  // When a call is answered through CallKit, CallKit (not WebRTC) activates the
  // AVAudioSession. WebRTC's RTCAudioSession must be told about that activation,
  // otherwise its audio unit never starts and neither side hears anything.
  // RTCAudioSession is reached through the Objective-C runtime so this works
  // whether WebRTC is linked via CocoaPods or Swift Package Manager.

  open func onAccept(_ call: Call, _ action: CXAnswerCallAction) {
    action.fulfill()
  }

  open func onDecline(_ call: Call, _ action: CXEndCallAction) {
    action.fulfill()
  }

  open func onEnd(_ call: Call, _ action: CXEndCallAction) {
    action.fulfill()
  }

  open func onTimeOut(_ call: Call) {}

  open func didActivateAudioSession(_ audioSession: AVAudioSession) {
    guard let rtc = Self.rtcAudioSession() else { return }
    _ = rtc.perform(NSSelectorFromString("audioSessionDidActivate:"), with: audioSession)
    rtc.setValue(true, forKey: "isAudioEnabled")
  }

  open func didDeactivateAudioSession(_ audioSession: AVAudioSession) {
    guard let rtc = Self.rtcAudioSession() else { return }
    _ = rtc.perform(NSSelectorFromString("audioSessionDidDeactivate:"), with: audioSession)
  }

  private static func rtcAudioSession() -> NSObject? {
    guard let cls = NSClassFromString("RTCAudioSession") as? NSObject.Type else { return nil }
    return cls.perform(NSSelectorFromString("sharedInstance"))?
      .takeUnretainedValue() as? NSObject
  }
}

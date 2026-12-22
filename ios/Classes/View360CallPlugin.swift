import Flutter

/// Entry point Flutter needs to link this pod. The native call support itself
/// lives in `View360CallAppDelegate`.
public class View360CallPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {}
}

import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private static let backupExclusionChannelName = "swiss.realunit.app/backup_exclusion"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// Under the UIScene lifecycle the scene, not the app delegate, owns the window, so the app
  /// delegate has no Flutter view controller at launch. The app's channels and the plugins are
  /// registered on the implicit engine the scene's `FlutterViewController` creates.
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    AppDelegate.registerBackupExclusionChannel(with: messenger)
    SeedKeyChannel.register(with: messenger)
  }

  private static func registerBackupExclusionChannel(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: backupExclusionChannelName,
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "excludeFromBackup" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let paths = call.arguments as? [String] else {
        result(
          FlutterError(
            code: "invalid_arguments",
            message: "excludeFromBackup expects a list of file paths",
            details: nil
          )
        )
        return
      }
      for path in paths {
        excludeFromBackup(path: path)
      }
      result(nil)
    }
  }

  /// Sets `NSURLIsExcludedFromBackupKey` on the file at `path` so it is left out
  /// of iCloud / iTunes / Finder backups. Best-effort: files that do not exist
  /// (e.g. a `-wal`/`-shm` sidecar not yet created) are skipped, and any failure
  /// to set the attribute is intentionally swallowed — the exclusion is
  /// defence-in-depth on an already-encrypted database, not a correctness
  /// invariant.
  private static func excludeFromBackup(path: String) {
    guard FileManager.default.fileExists(atPath: path) else { return }
    var url = URL(fileURLWithPath: path)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? url.setResourceValues(values)
  }
}

import Flutter
import GoogleMaps
import GoogleNavigation
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    provideGoogleMapsApiKeyIfConfigured()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }

  // Reads the key injected via ios/Flutter/Secrets.xcconfig (git-ignored); no-ops
  // if unset so a fresh checkout without a key still launches instead of crashing.
  private func provideGoogleMapsApiKeyIfConfigured() {
    guard let apiKey = Bundle.main.object(forInfoDictionaryKey: "GoogleMapsApiKey") as? String,
      !apiKey.isEmpty, !apiKey.hasPrefix("YOUR_")
    else { return }
    GMSServices.provideAPIKey(apiKey)
  }
}

import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var pending: FlutterResult?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RentGoPush") else { return }
    FlutterMethodChannel(name: "rentgo/push", binaryMessenger: registrar.messenger())
      .setMethodCallHandler { [weak self] call, result in
        guard call.method == "token", let self = self else { result(FlutterMethodNotImplemented); return }
        guard self.pending == nil else { result(FlutterError(code: "busy", message: "Registration in progress", details: nil)); return }
        self.pending = result
        let center = UNUserNotificationCenter.current()
        let finish: (Bool) -> Void = { allowed in
          DispatchQueue.main.async {
            if allowed { UIApplication.shared.registerForRemoteNotifications() }
            else { self.complete(FlutterError(code: "permission", message: "Allow notifications in Settings", details: nil)) }
          }
        }
        if call.arguments as? Bool == true {
          center.requestAuthorization(options: [.alert, .sound, .badge]) { allowed, _ in finish(allowed) }
        } else {
          center.getNotificationSettings { settings in finish(settings.authorizationStatus == .authorized) }
        }
      }
  }

  private func complete(_ value: Any) {
    let reply = pending
    pending = nil
    reply?(value)
  }

  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
    complete("apns:" + deviceToken.map { String(format: "%02x", $0) }.joined())
  }

  override func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
    complete(FlutterError(code: "registration", message: error.localizedDescription, details: nil))
  }
}

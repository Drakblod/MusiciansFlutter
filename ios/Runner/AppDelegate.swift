import Flutter
import UIKit
import GoogleMaps
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let key = Bundle.main.object(forInfoDictionaryKey: "MusiciansMapsKey") as? String,
       !key.isEmpty {
      GMSServices.provideAPIKey(key)
    }
    application.registerForRemoteNotifications()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let notifications = FlutterMethodChannel(
      name: "musicians/notifications", binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    notifications.setMethodCallHandler { call, result in
      switch call.method {
      case "clearDelivered":
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        result(nil)
      case "getSoundProfile":
        let sounds = [
          "notification_gig_request_v2",
          "notification_gig_response_v2",
          "notification_event_rsvp_v2",
          "notification_gig_confirmed_v2"
        ]
        let ready = sounds.allSatisfy {
          Bundle.main.url(forResource: $0, withExtension: "wav") != nil
        }
        result(ready ? "ios-v2" : nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

import Flutter
import UIKit
import UserNotifications

private let iosPushAppGroupId = "group.com.wintheyear.app"

/// Minimal APNs bridge for Flutter.
///
/// Notes:
/// - Silent pushes are "best effort" on iOS. They will not reliably arrive if the
///   user force-quits the app.
/// - This plugin stores the APNs device token and the last received remote focus
///   command id in the App Group so Dart can pick it up on next launch.
final class PushNotificationsPlugin: NSObject, FlutterPlugin {
  private static let channelName = "win_flutter/push_notifications"
  private static let tokenKey = "apns_device_token"
  private static let pendingCommandIdKey = "pending_remote_focus_command_id"
  private static let pendingCommandTimestampKey = "pending_remote_focus_command_timestamp"

  private static var channel: FlutterMethodChannel?

  /// Route of a tapped social push that Flutter has not read yet.
  private static var pendingNotificationRoute: String?

  /// The delegate for the notification center. The center keeps a weak
  /// reference only, so this property keeps the object alive.
  private static var notificationDelegate: SocialNotificationDelegate?

  private static var defaults: UserDefaults? {
    UserDefaults(suiteName: iosPushAppGroupId)
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    let instance = PushNotificationsPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
    PushNotificationsPlugin.channel = channel
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "register":
      DispatchQueue.main.async {
        UIApplication.shared.registerForRemoteNotifications()
      }
      result(nil)

    case "getToken":
      result(PushNotificationsPlugin.defaults?.string(forKey: Self.tokenKey))

    case "requestAlertPermission":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
        granted, _ in
        DispatchQueue.main.async { result(granted) }
      }

    case "getAuthorizationStatus":
      UNUserNotificationCenter.current().getNotificationSettings { settings in
        let status = Self.authorizationStatusName(settings.authorizationStatus)
        DispatchQueue.main.async { result(status) }
      }

    case "openNotificationSettings":
      DispatchQueue.main.async {
        // The deployment target is iOS 16, so the notification settings URL
        // (iOS 16+) is always available. It opens this app's notification page.
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString)
          ?? URL(string: UIApplication.openSettingsURLString)
        else {
          result(false)
          return
        }
        UIApplication.shared.open(url, options: [:]) { opened in
          result(opened)
        }
      }

    case "getApnsEnvironment":
      // Debug builds get sandbox tokens; TestFlight and App Store builds get
      // production tokens.
      #if DEBUG
        result("development")
      #else
        result("production")
      #endif

    case "getPendingNotificationRoute":
      // Return the route one time only. A later launch must not reuse it.
      let route = PushNotificationsPlugin.pendingNotificationRoute
      PushNotificationsPlugin.pendingNotificationRoute = nil
      result(route)

    case "getPendingRemoteFocusCommandId":
      result(PushNotificationsPlugin.defaults?.string(forKey: Self.pendingCommandIdKey))

    case "clearPendingRemoteFocusCommandId":
      PushNotificationsPlugin.defaults?.removeObject(forKey: Self.pendingCommandIdKey)
      PushNotificationsPlugin.defaults?.removeObject(forKey: Self.pendingCommandTimestampKey)
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// The wire name of an authorization status (docs/CREW_V2_SPEC.md).
  private static func authorizationStatusName(_ status: UNAuthorizationStatus) -> String {
    switch status {
    case .notDetermined: return "notDetermined"
    case .denied: return "denied"
    case .authorized: return "authorized"
    case .provisional: return "provisional"
    case .ephemeral: return "ephemeral"
    @unknown default: return "notDetermined"
    }
  }

  static func setDeviceToken(_ token: String) {
    defaults?.set(token, forKey: tokenKey)
    channel?.invokeMethod("onToken", arguments: ["token": token])
  }

  static func setPendingRemoteFocusCommandId(_ id: String) {
    defaults?.set(id, forKey: pendingCommandIdKey)
    defaults?.set(Date().timeIntervalSince1970, forKey: pendingCommandTimestampKey)
    channel?.invokeMethod("onRemoteFocusCommand", arguments: ["commandId": id])
  }

  /// Entry point from AppDelegate when a remote notification arrives.
  static func handleRemoteNotification(_ userInfo: [AnyHashable: Any]) {
    // Expected payload (sent by Edge Function):
    // {
    //   "aps": { "content-available": 1 },
    //   "remote_focus_command_id": "<uuid>"
    // }
    if let id = userInfo["remote_focus_command_id"] as? String, !id.isEmpty {
      setPendingRemoteFocusCommandId(id)
    }
  }

  // MARK: - Visible pushes (social)

  /// Returns the route of a social push, or nil if the payload has no valid route.
  /// A valid route is a non-empty string that starts with "/".
  static func socialRoute(from userInfo: [AnyHashable: Any]) -> String? {
    guard let route = userInfo["route"] as? String, route.hasPrefix("/") else { return nil }
    return route
  }

  /// Puts the social delegate in front of the current notification center delegate.
  /// Call this after Flutter sets its own delegate (after `super.didFinishLaunching`).
  static func installNotificationCenterDelegate() {
    let center = UNUserNotificationCenter.current()
    if center.delegate is SocialNotificationDelegate { return }
    let delegate = SocialNotificationDelegate(next: center.delegate)
    notificationDelegate = delegate
    center.delegate = delegate
  }

  static func handleNotificationTap(route: String) {
    // If Flutter can receive the call, send it now. Otherwise keep the route
    // for `getPendingNotificationRoute` (cold start). A delivered route is
    // not kept, so a later read cannot open it again.
    if let channel = channel {
      pendingNotificationRoute = nil
      channel.invokeMethod("onNotificationTap", arguments: ["route": route])
    } else {
      pendingNotificationRoute = route
    }
  }
}

/// Handles pushes that carry a `route` key. It passes all other notifications
/// (for example local notifications) to the delegate that was set before.
final class SocialNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
  private let next: UNUserNotificationCenterDelegate?

  init(next: UNUserNotificationCenterDelegate?) {
    self.next = next
    super.init()
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let userInfo = notification.request.content.userInfo
    if PushNotificationsPlugin.socialRoute(from: userInfo) != nil {
      if #available(iOS 14.0, *) {
        completionHandler([.banner, .sound])
      } else {
        completionHandler([.alert, .sound])
      }
      return
    }
    if let next = next,
      next.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:)))
    {
      next.userNotificationCenter?(
        center, willPresent: notification, withCompletionHandler: completionHandler)
    } else {
      completionHandler([])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let userInfo = response.notification.request.content.userInfo
    if let route = PushNotificationsPlugin.socialRoute(from: userInfo) {
      PushNotificationsPlugin.handleNotificationTap(route: route)
      completionHandler()
      return
    }
    if let next = next,
      next.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:)))
    {
      next.userNotificationCenter?(
        center, didReceive: response, withCompletionHandler: completionHandler)
    } else {
      completionHandler()
    }
  }
}

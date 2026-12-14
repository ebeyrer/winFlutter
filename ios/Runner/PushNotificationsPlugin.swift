import CallKit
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
      // Crew v2: notification actions and the call observer.
      if handleCrewCall(call, result: result) { return }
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
  /// It also registers the lock screen action categories (crew v2 R10).
  static func installNotificationCenterDelegate() {
    registerNotificationCategories()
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
    // A lock screen action button (crew v2 R10). It runs in the background.
    let actionId = response.actionIdentifier
    if PushNotificationsPlugin.notificationActionIds.contains(actionId) {
      PushNotificationsPlugin.handleNotificationAction(
        identifier: actionId, userInfo: userInfo, completion: completionHandler)
      return
    }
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

// MARK: - Crew v2: lock screen actions (R10) and the call observer (R16)

extension PushNotificationsPlugin {
  private static let pendingActionsKey = "pending_notification_actions"

  /// The longest time that a background action waits for Dart.
  private static let actionTimeoutSeconds: Double = 20

  /// The action ids of the categories below.
  static let notificationActionIds: Set<String> = [
    "REACT_CLOWN", "REACT_SKULL", "REACT_SNAIL", "REACT_TRY_AGAIN",
    "EXIT_STAY", "EXIT_RELEASE", "FRIEND_ACCEPT",
    "CREW_IN", "CREW_DECLINE", "CREW_REFEREE",
  ]

  /// Registers the categories that the `social_push` payloads name in
  /// `aps.category`. No action has the foreground option: each one runs in the
  /// background, and the app stays closed.
  static func registerNotificationCategories() {
    let quitAlert = UNNotificationCategory(
      identifier: "QUIT_ALERT",
      actions: [
        UNNotificationAction(identifier: "REACT_CLOWN", title: "🤡", options: []),
        UNNotificationAction(identifier: "REACT_SKULL", title: "💀", options: []),
        UNNotificationAction(identifier: "REACT_SNAIL", title: "🐌", options: []),
        UNNotificationAction(identifier: "REACT_TRY_AGAIN", title: "💪", options: []),
      ],
      intentIdentifiers: [],
      options: []
    )
    let exitRequest = UNNotificationCategory(
      identifier: "EXIT_REQUEST",
      actions: [
        UNNotificationAction(identifier: "EXIT_STAY", title: "Stay 💪", options: []),
        UNNotificationAction(identifier: "EXIT_RELEASE", title: "Let go", options: []),
      ],
      intentIdentifiers: [],
      options: []
    )
    let friendRequest = UNNotificationCategory(
      identifier: "FRIEND_REQUEST",
      actions: [
        UNNotificationAction(identifier: "FRIEND_ACCEPT", title: "Accept", options: [])
      ],
      intentIdentifiers: [],
      options: []
    )
    // Crew consent (R21, R22): the crew_started push is an invite.
    let crewInvite = UNNotificationCategory(
      identifier: "CREW_INVITE",
      actions: [
        UNNotificationAction(identifier: "CREW_IN", title: "I'm in", options: []),
        UNNotificationAction(identifier: "CREW_DECLINE", title: "Not tonight", options: []),
      ],
      intentIdentifiers: [],
      options: []
    )
    let refereeInvite = UNNotificationCategory(
      identifier: "REFEREE_INVITE",
      actions: [
        UNNotificationAction(identifier: "CREW_REFEREE", title: "I'm in + referee", options: []),
        UNNotificationAction(identifier: "CREW_DECLINE", title: "Not tonight", options: []),
      ],
      intentIdentifiers: [],
      options: []
    )
    UNUserNotificationCenter.current().setNotificationCategories(
      [quitAlert, exitRequest, friendRequest, crewInvite, refereeInvite])
  }

  // MARK: Pending action queue (UserDefaults, a JSON array)

  static func loadPendingActions() -> [[String: String]] {
    guard let raw = defaults?.string(forKey: pendingActionsKey),
      let data = raw.data(using: .utf8),
      let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: String]]
    else { return [] }
    return list
  }

  static func savePendingActions(_ list: [[String: String]]) {
    if list.isEmpty {
      defaults?.removeObject(forKey: pendingActionsKey)
      return
    }
    guard let data = try? JSONSerialization.data(withJSONObject: list),
      let raw = String(data: data, encoding: .utf8)
    else { return }
    defaults?.set(raw, forKey: pendingActionsKey)
  }

  static func removePendingActions(uids: Set<String>) {
    let rest = loadPendingActions().filter { entry in
      guard let uid = entry["uid"] else { return true }
      return !uids.contains(uid)
    }
    savePendingActions(rest)
  }

  /// Stores the action, then gives it to Dart if the engine runs.
  ///
  /// Dart answers true when the server got the action. Then the action
  /// leaves the queue. Else it stays for `getPendingNotificationActions` on
  /// the next start. The completion handler runs when Dart answers, or after
  /// a timeout; a background task keeps the app awake until then.
  static func handleNotificationAction(
    identifier: String,
    userInfo: [AnyHashable: Any],
    completion: @escaping () -> Void
  ) {
    let uid = UUID().uuidString
    var entry: [String: String] = ["action": identifier, "uid": uid]
    for key in ["alert_id", "request_id", "friendship_id", "session_id"] {
      if let value = userInfo[key] as? String, !value.isEmpty {
        entry[key] = value
      }
    }
    var list = loadPendingActions()
    list.append(entry)
    savePendingActions(list)

    guard let channel = channel else {
      completion()
      return
    }

    let app = UIApplication.shared
    var taskId = UIBackgroundTaskIdentifier.invalid
    var finished = false
    let finish: () -> Void = {
      if finished { return }
      finished = true
      completion()
      if taskId != .invalid {
        app.endBackgroundTask(taskId)
        taskId = .invalid
      }
    }
    taskId = app.beginBackgroundTask(withName: "NotificationAction") {
      finish()
    }

    DispatchQueue.main.async {
      channel.invokeMethod("onNotificationAction", arguments: entry) { result in
        if let handled = result as? Bool, handled {
          PushNotificationsPlugin.removePendingActions(uids: [uid])
        }
        finish()
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + actionTimeoutSeconds) {
      finish()
    }
  }

  // MARK: Stale exit request notice

  /// Posts a local notification that says a lock screen answer did not go
  /// out. Its identifier is the request's apns-collapse-id ("exit.<id>"), so
  /// it replaces the request in Notification Center. It has no actions.
  static func showRequestClosedNotice(requestId: String, body: String) {
    let content = UNMutableNotificationContent()
    content.title = "Win the Year"
    content.body = body
    content.threadIdentifier = "exit.\(requestId)"
    content.userInfo = ["route": "/crew/exit/\(requestId)", "request_id": requestId]
    if #available(iOS 15.0, *) {
      content.interruptionLevel = .active
    }
    let request = UNNotificationRequest(
      identifier: "exit.\(requestId)", content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
  }

  // MARK: Call observer (R16)

  private static var callObserver: CallStateObserver?

  static func startCallObserver() -> Bool {
    if callObserver == nil {
      let observer = CallStateObserver()
      observer.onChange = { active in
        PushNotificationsPlugin.channel?.invokeMethod(
          "onCallStateChanged", arguments: ["active": active])
      }
      callObserver = observer
    }
    return callObserver?.isCallActive ?? false
  }

  static func stopCallObserver() {
    callObserver?.onChange = nil
    callObserver = nil
  }

  /// Handles the crew v2 channel methods. Returns false for other methods.
  func handleCrewCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) -> Bool {
    switch call.method {
    case "getPendingNotificationActions":
      result(PushNotificationsPlugin.loadPendingActions())
      return true

    case "clearPendingNotificationActions":
      // With "uids", only those entries leave the queue. Else all of them.
      let args = call.arguments as? [String: Any]
      if let uids = args?["uids"] as? [String] {
        PushNotificationsPlugin.removePendingActions(uids: Set(uids))
      } else {
        PushNotificationsPlugin.savePendingActions([])
      }
      result(nil)
      return true

    case "showRequestClosedNotice":
      let args = call.arguments as? [String: Any]
      guard let requestId = args?["request_id"] as? String, !requestId.isEmpty else {
        result(nil)
        return true
      }
      let body = (args?["body"] as? String) ?? "That exit request is already over."
      PushNotificationsPlugin.showRequestClosedNotice(requestId: requestId, body: body)
      result(nil)
      return true

    case "startCallObserver":
      result(PushNotificationsPlugin.startCallObserver())
      return true

    case "stopCallObserver":
      PushNotificationsPlugin.stopCallObserver()
      result(nil)
      return true

    default:
      return false
    }
  }
}

/// Tells when a phone call (cellular or VoIP) is active. A call counts as
/// active when it is connected, or when it is outgoing, until it ends.
final class CallStateObserver: NSObject, CXCallObserverDelegate {
  private let observer = CXCallObserver()
  private var lastActive = false
  var onChange: ((Bool) -> Void)?

  override init() {
    super.init()
    // A nil queue means the main queue.
    observer.setDelegate(self, queue: nil)
    lastActive = isCallActive
  }

  var isCallActive: Bool {
    observer.calls.contains { call in
      !call.hasEnded && (call.hasConnected || call.isOutgoing)
    }
  }

  func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
    let active = isCallActive
    if active == lastActive { return }
    lastActive = active
    onChange?(active)
  }
}

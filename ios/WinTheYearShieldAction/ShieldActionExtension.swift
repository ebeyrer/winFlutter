//
//  ShieldActionExtension.swift
//  WinTheYearShieldAction
//
//  Created by Evan Beyrer on 2/7/26.
//

import ManagedSettings
import UserNotifications

/// Handles the two buttons on the Dumb Phone shield.
///
/// - Primary ("Open Win The Year"): iOS does not let a shield extension open
///   the containing app. So the extension posts a local notification, then
///   closes the blocked app. A tap on the notification opens the app on the
///   Today screen.
/// - Secondary ("Okay, fine"): the user accepts the block. The extension
///   closes the blocked app. (`.defer` only redraws the same shield, so the
///   button seemed to do nothing.)
///
/// The class name must match NSExtensionPrincipalClass in Info.plist.
class ShieldActionExtension: ShieldActionDelegate {
  override func handle(
    action: ShieldAction,
    for application: ApplicationToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    respond(to: action, completionHandler: completionHandler)
  }

  override func handle(
    action: ShieldAction,
    for webDomain: WebDomainToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    respond(to: action, completionHandler: completionHandler)
  }

  override func handle(
    action: ShieldAction,
    for category: ActivityCategoryToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    respond(to: action, completionHandler: completionHandler)
  }

  private func respond(
    to action: ShieldAction,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    switch action {
    case .primaryButtonPressed:
      postOpenAppNotification {
        completionHandler(.close)
      }
    case .secondaryButtonPressed:
      completionHandler(.close)
    @unknown default:
      completionHandler(.close)
    }
  }

  /// Posts a local notification that opens the app on the Today screen.
  ///
  /// The userInfo keys match the keys that flutter_local_notifications
  /// reads, so the app sends the tap to its normal deep link handler.
  private func postOpenAppNotification(then done: @escaping () -> Void) {
    let content = UNMutableNotificationContent()
    content.title = "Win The Year"
    content.body = "Tap to open Win The Year and get back to your focus."
    content.sound = nil
    content.userInfo = [
      "NotificationId": 990_001,
      "payload": "/today",
      "presentAlert": true,
      "presentSound": false,
      "presentBadge": false,
      "presentBanner": true,
      "presentList": true,
    ]
    let request = UNNotificationRequest(
      identifier: "shield_open_app",
      content: content,
      trigger: nil
    )
    UNUserNotificationCenter.current().add(request) { _ in
      done()
    }
  }
}

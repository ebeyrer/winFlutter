import UserNotifications

/// Pass-through Notification Service Extension.
///
/// Social pushes are text only: the server no longer sends
/// `mutable-content` or an `image_url`, so iOS does not start this
/// extension for them. A clown photo expires after 24 hours, and an image
/// attachment would outlive it in Notification Center. The photo is shown
/// only in the app while it is valid.
///
/// If an older server version still sends `mutable-content` with an
/// `image_url`, this extension ignores the URL, removes any attachment and
/// delivers the text.
final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttemptContent: UNNotificationContent?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            bestAttemptContent = request.content
            deliver()
            return
        }
        content.attachments = []
        var userInfo = content.userInfo
        userInfo.removeValue(forKey: "image_url")
        content.userInfo = userInfo
        bestAttemptContent = content
        deliver()
    }

    override func serviceExtensionTimeWillExpire() {
        deliver()
    }

    /// Calls the content handler one time only.
    private func deliver() {
        guard let handler = contentHandler else { return }
        contentHandler = nil
        if let content = bestAttemptContent {
            handler(content)
        }
    }
}

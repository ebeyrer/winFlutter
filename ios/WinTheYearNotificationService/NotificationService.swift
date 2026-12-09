import UserNotifications
import UniformTypeIdentifiers

/// Adds an image to a remote notification before iOS shows it.
///
/// The server sends `aps.mutable-content = 1` and a top-level `image_url`.
/// If `image_url` is an https URL, this extension downloads the image and
/// attaches it. If a step fails, the extension delivers the original content.
final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttemptContent: UNMutableNotificationContent?
    private var task: URLSessionDownloadTask?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        bestAttemptContent = content

        guard let urlString = request.content.userInfo["image_url"] as? String,
              let url = URL(string: urlString),
              url.scheme?.lowercased() == "https" else {
            deliver()
            return
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration)

        task = session.downloadTask(with: url) { [weak self] location, response, error in
            guard let self = self else { return }
            defer { session.finishTasksAndInvalidate() }
            guard error == nil,
                  let location = location,
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let ext = Self.fileExtension(response: http, url: url),
                  let attachment = Self.makeAttachment(from: location, fileExtension: ext) else {
                self.deliver()
                return
            }
            self.bestAttemptContent?.attachments = [attachment]
            self.deliver()
        }
        task?.resume()
    }

    override func serviceExtensionTimeWillExpire() {
        // iOS stops the extension soon. Stop the download and send the best content.
        task?.cancel()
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

    /// Gives "png" or "jpg". Uses the Content-Type first, then the URL path.
    /// Gives nil if the type is not an image type that this extension knows.
    private static func fileExtension(response: HTTPURLResponse, url: URL) -> String? {
        let mime = (response.mimeType ?? "").lowercased()
        switch mime {
        case "image/png":
            return "png"
        case "image/jpeg", "image/jpg", "image/pjpeg":
            return "jpg"
        default:
            break
        }
        switch url.pathExtension.lowercased() {
        case "png":
            return "png"
        case "jpg", "jpeg":
            return "jpg"
        default:
            return nil
        }
    }

    /// Moves the downloaded file to a temporary file with the correct extension
    /// and makes an attachment from it.
    private static func makeAttachment(from location: URL, fileExtension: String) -> UNNotificationAttachment? {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("image.\(fileExtension)")
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try fileManager.moveItem(at: location, to: fileURL)
            let type: UTType = fileExtension == "png" ? .png : .jpeg
            return try UNNotificationAttachment(
                identifier: "image",
                url: fileURL,
                options: [UNNotificationAttachmentOptionsTypeHintKey: type.identifier]
            )
        } catch {
            return nil
        }
    }
}

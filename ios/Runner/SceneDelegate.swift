import UIKit
import Flutter

@available(iOS 13.0, *)
class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?

  /// Invite route from the link that launched the app. Dart reads it once.
  private var initialInviteRoute: String?

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    // When using UIScene + a storyboard-defined FlutterViewController, register plugins
    // here (after the root VC exists) to avoid nil/invalid messenger crashes during
    // AppDelegate didFinishLaunching.
    //
    // Cold start: keep the invite route. The Dart side cannot receive a call yet,
    // so it asks for the route with the "getInitialRoute" method.
    initialInviteRoute = inviteRouteFromConnectionOptions(connectionOptions)

    guard let flutterViewController = window?.rootViewController as? FlutterViewController else {
      return
    }

    GeneratedPluginRegistrant.register(with: flutterViewController)

    // Dumb Phone Mode restriction engine method-channel.
    if let registrar = flutterViewController.registrar(forPlugin: "RestrictionEnginePlugin") {
      RestrictionEnginePlugin.register(with: registrar)
    }

    // Push notifications (APNs) method-channel.
    if let registrar = flutterViewController.registrar(forPlugin: "PushNotificationsPlugin") {
      PushNotificationsPlugin.register(with: registrar)
    }

    // Face landmarks (Apple Vision) method-channel for the clown cam.
    if let registrar = flutterViewController.registrar(forPlugin: "FaceLandmarksPlugin") {
      FaceLandmarksPlugin.register(with: registrar)
    }

    // The ARKit clown lens (a live face filter) for the clown cam.
    if let registrar = flutterViewController.registrar(forPlugin: "ClownLensPlugin") {
      ClownLensPlugin.register(with: registrar)
    }

    // Deep link channel: Dart asks here for the route of a cold start link.
    let deepLinkChannel = FlutterMethodChannel(
      name: "win_flutter/deep_link",
      binaryMessenger: flutterViewController.binaryMessenger
    )
    deepLinkChannel.setMethodCallHandler { [weak self] call, result in
      if call.method == "getInitialRoute" {
        let route = self?.initialInviteRoute
        self?.initialInviteRoute = nil
        result(route)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    // Cold start from a link that is not an invite (for example the Supabase
    // auth callback winflutter://auth-callback). With a UIScene, iOS does not
    // put the URL in the launch options, so the plugins (app_links) do not see
    // it. Send it to the plugins now that they are registered.
    for context in connectionOptions.urlContexts
    where inviteRoute(from: context.url) == nil && context.url.scheme != "wintheyear" {
      forwardURLToPlugins(context.url)
    }
  }

  /// Send a URL to the plugins that listen as application delegates (app_links).
  private func forwardURLToPlugins(_ url: URL) {
    _ = UIApplication.shared.delegate?.application?(
      UIApplication.shared,
      open: url,
      options: [:]
    )
  }

  // MARK: - Invite links

  /// Return the route `/add/<username>` for an invite URL, or nil for any other URL.
  ///
  /// Accepted forms:
  /// - https://<any host>/add/<username>
  /// - wintheyear://add/<username>
  /// The username must match [A-Za-z0-9_]{3,20}. The route uses lowercase.
  private func inviteRoute(from url: URL) -> String? {
    let components = url.pathComponents.filter { $0 != "/" }
    let username: String
    switch url.scheme?.lowercased() {
    case "https":
      guard components.count == 2, components[0] == "add" else { return nil }
      username = components[1]
    case "wintheyear":
      guard url.host?.lowercased() == "add", components.count == 1 else { return nil }
      username = components[0]
    default:
      return nil
    }

    let isValid = (3...20).contains(username.count) && username.unicodeScalars.allSatisfy {
      ($0.value >= 48 && $0.value <= 57)      // 0-9
        || ($0.value >= 65 && $0.value <= 90)   // A-Z
        || ($0.value >= 97 && $0.value <= 122)  // a-z
        || $0.value == 95                       // _
    }
    guard isValid else { return nil }
    return "/add/" + username.lowercased()
  }

  private func inviteRouteFromConnectionOptions(_ options: UIScene.ConnectionOptions) -> String? {
    for activity in options.userActivities where activity.activityType == NSUserActivityTypeBrowsingWeb {
      if let url = activity.webpageURL, let route = inviteRoute(from: url) {
        return route
      }
    }
    for context in options.urlContexts {
      if let route = inviteRoute(from: context.url) {
        return route
      }
    }
    return nil
  }

  /// Send a route to Dart while the app is running.
  private func sendRouteToFlutter(_ route: String) {
    guard let flutterViewController = window?.rootViewController as? FlutterViewController else {
      // The window is not ready. Keep the route for the "getInitialRoute" call.
      initialInviteRoute = route
      return
    }
    let channel = FlutterMethodChannel(
      name: "win_flutter/deep_link",
      binaryMessenger: flutterViewController.binaryMessenger
    )
    channel.invokeMethod("onDeepLink", arguments: ["route": route])
  }

  // Forward deep links to Flutter plugins when using a SceneDelegate.
  // (Many plugins register as UIApplicationDelegates and won't receive
  // scene(_:openURLContexts:) automatically.)
  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    guard let url = URLContexts.first?.url else { return }

    // Invite links: wintheyear://add/<username>
    if let route = inviteRoute(from: url) {
      sendRouteToFlutter(route)
      return
    }
    
    // Handle wintheyear:// deep links for shield navigation
    if handleWinTheYearDeepLink(url) {
      return
    }

    forwardURLToPlugins(url)
  }
  
  /// Handle wintheyear:// deep links (e.g., from shield "Open Win The Year" button)
  ///
  /// Supported paths:
  /// - wintheyear://today → Navigate to Today screen
  /// - wintheyear://focus → Navigate to Focus screen
  private func handleWinTheYearDeepLink(_ url: URL) -> Bool {
    guard url.scheme == "wintheyear" else { return false }
    
    // Store the intended route in App Group so Flutter can pick it up
    let route: String
    switch url.host?.lowercased() ?? url.path.lowercased() {
    case "today", "/today", "":
      route = "/today"
    case "focus", "/focus":
      route = "/focus"
    default:
      route = "/today"
    }
    
    // Write the pending route to App Group for Flutter to consume
    let appGroupId = "group.com.wintheyear.app"
    if let defaults = UserDefaults(suiteName: appGroupId) {
      defaults.set(route, forKey: "pending_deep_link_route")
      defaults.set(Date().timeIntervalSince1970, forKey: "pending_deep_link_timestamp")
    }
    
    // Send a notification to the Flutter engine via method channel
    if let flutterViewController = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "win_flutter/deep_link",
        binaryMessenger: flutterViewController.binaryMessenger
      )
      channel.invokeMethod("onDeepLink", arguments: ["route": route])
    }
    
    return true
  }

  func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    // Universal Links: https://<domain>/add/<username>
    if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
      let url = userActivity.webpageURL,
      let route = inviteRoute(from: url) {
      sendRouteToFlutter(route)
      return
    }

    _ = UIApplication.shared.delegate?.application?(
      UIApplication.shared,
      continue: userActivity,
      restorationHandler: { _ in }
    )
  }
}


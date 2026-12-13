import 'package:win_flutter/platform/push/push_notification_service.dart';

/// Counts the permission requests. It never talks to native code.
///
/// [status] is the answer of [getAuthorizationStatus]. A granted system
/// prompt moves it to authorized, a refused one to denied.
class FakePushNotificationService implements PushNotificationService {
  FakePushNotificationService({
    this.status = NotificationAuthStatus.notDetermined,
    this.grant = true,
  });

  NotificationAuthStatus status;

  /// The answer of the system prompt.
  bool grant;

  int permissionRequests = 0;
  int statusChecks = 0;
  int settingsOpened = 0;

  @override
  Future<bool> requestAlertPermission() async {
    permissionRequests++;
    status = grant
        ? NotificationAuthStatus.authorized
        : NotificationAuthStatus.denied;
    return grant;
  }

  @override
  Future<NotificationAuthStatus> getAuthorizationStatus() async {
    statusChecks++;
    return status;
  }

  @override
  Future<bool> openNotificationSettings() async {
    settingsOpened++;
    return true;
  }

  @override
  Future<String?> getApnsEnvironment() async => 'development';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

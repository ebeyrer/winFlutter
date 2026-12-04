import 'package:win_flutter/platform/push/push_notification_service.dart';

/// Counts the permission requests. It never talks to native code.
class FakePushNotificationService implements PushNotificationService {
  int permissionRequests = 0;

  @override
  Future<bool> requestAlertPermission() async {
    permissionRequests++;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

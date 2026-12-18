import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:win_flutter/app/crash_reporting.dart';

void main() {
  test('missing DSN skips Sentry and runs startup exactly once', () async {
    expect(reportingEnabled('  ', release: true), isFalse);
    expect(reportingEnabled('configured', release: false), isFalse);
    var starts = 0;
    await runWithCrashReporting('', () async {
      starts++;
    });
    expect(starts, 1);
    expect(Sentry.isEnabled, isFalse);
  });

  test('reports exception type without private content', () {
    final event = SentryEvent(
      user: SentryUser(email: 'private@example.org'),
      message: SentryMessage('private task'),
      request: SentryRequest(data: 'private reflection'),
      breadcrumbs: [Breadcrumb(message: 'private friend')],
      exceptions: [SentryException(type: 'StateError', value: 'private note')],
    );
    final photo = SentryAttachment.fromIntList([1], 'private.jpg');
    final hint = Hint.withAttachment(photo)
      ..screenshot = photo
      ..viewHierarchy = photo;
    final clean = sanitizeCrash(event, hint);
    expect(hint.attachments, isEmpty);
    expect(hint.screenshot, isNull);
    expect(hint.viewHierarchy, isNull);
    expect(jsonEncode(clean.toJson()), isNot(contains('private')));
    expect(clean.exceptions!.single.type, 'StateError');
  });
}

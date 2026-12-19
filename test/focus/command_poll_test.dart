import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/focus/command_poll.dart';

void main() {
  testWidgets('unanswered commands stop polling after two minutes',
      (tester) async {
    var calls = 0;
    var timeouts = 0;
    final poll = CommandPoll(
      read: () async {
        calls++;
        return null;
      },
      onUpdate: (_) => fail('unexpected update'),
      onTimeout: () => timeouts++,
    );
    addTearDown(poll.cancel);
    await tester.pump(const Duration(minutes: 2));
    expect(timeouts, 1);
    final count = calls;
    expect(count, greaterThan(1));
    await tester.pump(const Duration(minutes: 1));
    expect(calls, count);
  });
}

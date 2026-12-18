import 'dart:async';

import '../../data/focus/remote_focus_command_repository.dart';

/// One command at a time. Ignore late reads after cancellation or timeout.
class CommandPoll {
  Timer? _timer;
  Timer? _deadline;
  bool _reading = false;

  CommandPoll({
    required Future<RemoteFocusCommand?> Function() read,
    required void Function(RemoteFocusCommand) onUpdate,
    required void Function() onTimeout,
  }) {
    Future<void> poll() async {
      if (_reading) return;
      _reading = true;
      RemoteFocusCommand? row;
      try {
        row = await read();
      } catch (_) {
        // Transient failures retry until the same deadline.
        return;
      } finally {
        _reading = false;
      }
      if (row == null || _timer == null) return;
      if (const {'completed', 'failed', 'expired'}.contains(row.status)) {
        cancel();
      }
      onUpdate(row);
    }

    _deadline = Timer(const Duration(minutes: 2), () {
      cancel();
      onTimeout();
    });
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => poll());
    unawaited(poll());
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _deadline?.cancel();
  }
}

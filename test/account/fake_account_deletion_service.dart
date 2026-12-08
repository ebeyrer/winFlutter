import 'dart:async';

import 'package:win_flutter/features/account/account_deletion_service.dart';

/// A fake [AccountDeletionService] for widget tests.
///
/// - Set [error] to make [deleteAccount] throw.
/// - Set [gate] to hold [deleteAccount] until the test completes the gate.
class FakeAccountDeletionService implements AccountDeletionService {
  Object? error;
  Completer<void>? gate;
  int calls = 0;

  @override
  Future<void> deleteAccount() async {
    calls++;
    final g = gate;
    if (g != null) await g.future;
    final e = error;
    if (e != null) throw e;
  }
}

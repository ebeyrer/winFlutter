import 'package:flutter/material.dart';

/// How long an Undo snack bar stays before the action is committed.
const Duration kUndoSnackBarDuration = Duration(seconds: 5);

/// Shows [message] with an Undo action, for a delete that is not done yet.
///
/// The caller hides the item first. If the user taps Undo, [onUndo] runs and
/// nothing is deleted. Otherwise, [commit] runs once the snack bar closes:
/// after [kUndoSnackBarDuration], or earlier if another snack bar replaces
/// it. If [commit] fails, [onCommitError] runs (for example, to show the item
/// again).
void showUndoSnackBar(
  ScaffoldMessengerState messenger, {
  required String message,
  required VoidCallback onUndo,
  required Future<void> Function() commit,
  void Function(Object error)? onCommitError,
}) {
  var undone = false;
  final controller = messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      duration: kUndoSnackBarDuration,
      // With an action, a snack bar stays until closed by default.
      persist: false,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () {
          undone = true;
          onUndo();
        },
      ),
    ),
  );
  controller.closed.then((reason) async {
    if (undone || reason == SnackBarClosedReason.action) return;
    try {
      await commit();
    } catch (e) {
      onCommitError?.call(e);
    }
  });
}

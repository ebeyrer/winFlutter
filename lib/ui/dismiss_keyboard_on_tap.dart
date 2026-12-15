import 'package:flutter/widgets.dart';

/// Closes the keyboard when the user taps outside a text field.
///
/// On iOS and Android, a text field keeps the focus after a tap on another
/// part of the screen, so the keyboard stays up. This widget wraps the whole
/// app. A tap on a text field still goes to the field, because the field wins
/// the gesture.
class DismissKeyboardOnTap extends StatelessWidget {
  const DismissKeyboardOnTap({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      // Touch only. In the semantics tree this was an unlabeled tap action
      // over the whole screen; screen readers have their own way to close
      // the keyboard.
      excludeFromSemantics: true,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: child,
    );
  }
}

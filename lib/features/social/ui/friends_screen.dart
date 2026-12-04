import 'package:flutter/material.dart';

class FriendsScreen extends StatelessWidget {
  const FriendsScreen({super.key, this.addUsername});

  /// The username that the route `/add/:username` passes in.
  final String? addUsername;

  // A later task (Task 6) fills in this screen.
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Friends')));
  }
}

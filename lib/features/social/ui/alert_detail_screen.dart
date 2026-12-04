import 'package:flutter/material.dart';

class AlertDetailScreen extends StatelessWidget {
  const AlertDetailScreen({super.key, required this.alertId});

  final String alertId;

  // A later task (Task 11) fills in this screen.
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Alert')));
  }
}

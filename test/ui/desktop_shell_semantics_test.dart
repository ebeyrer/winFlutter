import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/ui/desktop_nav_shell.dart';

/// A sidebar, then a branch Navigator, like DesktopNavShell lays them out.
Widget _shell({required bool wrapped}) {
  final page = Navigator(
    onGenerateRoute: (_) => MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        body: TextButton(onPressed: () {}, child: const Text('Page button')),
      ),
    ),
  );
  return MaterialApp(
    home: Scaffold(
      body: Row(
        children: [
          SizedBox(
            width: 220,
            child: ListTile(title: const Text('Tasks'), onTap: () {}),
          ),
          Expanded(child: wrapped ? DesktopShellContent(child: page) : page),
        ],
      ),
    ),
  );
}

void main() {
  testWidgets('a bare branch Navigator hides the sidebar from screen readers',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_shell(wrapped: false));
    // This documents the Flutter behaviour the shell works around.
    expect(find.bySemanticsLabel('Tasks'), findsNothing);
    handle.dispose();
  });

  testWidgets('DesktopShellContent keeps the sidebar and the page readable',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_shell(wrapped: true));
    expect(find.bySemanticsLabel('Tasks'), findsOneWidget);
    expect(find.bySemanticsLabel('Page button'), findsOneWidget);
    handle.dispose();
  });
}

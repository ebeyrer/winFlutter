import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/data/tasks/task_details_models.dart';
import 'package:win_flutter/data/tasks/task_details_providers.dart';
import 'package:win_flutter/data/tasks/task_details_repository.dart';
import 'package:win_flutter/features/tasks/task_details_screen.dart';
import 'package:win_flutter/ui/components/skeleton.dart';

/// A repository whose details never arrive, so the screen stays loading.
class _PendingRepo implements TaskDetailsRepository {
  final _never = Completer<TaskDetails>();

  @override
  Future<TaskDetails> getDetails({required String taskId}) => _never.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('task details shows a skeleton while loading, not a spinner',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          envProvider.overrideWithValue(
            Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
          ),
          taskDetailsRepositoryProvider.overrideWithValue(_PendingRepo()),
        ],
        child: const MaterialApp(
          home: TaskDetailsScreen(taskId: 't1', ymd: ''),
        ),
      ),
    );
    // The skeleton pulses forever, so pump frames instead of settling.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(SkeletonBlock), findsWidgets);
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}

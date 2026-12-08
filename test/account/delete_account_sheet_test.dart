import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:win_flutter/app/errors.dart';
import 'package:win_flutter/features/account/account_deletion_service.dart';
import 'package:win_flutter/features/account/delete_account_sheet.dart';

import 'fake_account_deletion_service.dart';

/// Holds the result of [DeleteAccountSheet.show].
class _Result {
  bool? value;
}

Future<_Result> _open(
  WidgetTester tester, {
  required AccountDeletionService? service,
}) async {
  final result = _Result();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [accountDeletionServiceProvider.overrideWithValue(service)],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result.value = await DeleteAccountSheet.show(context);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return result;
}

Finder get _deleteButton => find.widgetWithText(FilledButton, 'Delete account');

bool _enabled(WidgetTester tester, Finder button) =>
    tester.widget<ButtonStyleButton>(button).onPressed != null;

void main() {
  late FakeAccountDeletionService service;

  setUp(() => service = FakeAccountDeletionService());

  testWidgets('says what is deleted and that it cannot be undone',
      (tester) async {
    await _open(tester, service: service);

    expect(find.text('Delete your account'), findsOneWidget);
    expect(
      find.textContaining(
        'tasks, notes, focus history, friends, crews and alerts',
      ),
      findsOneWidget,
    );
    expect(find.text('You cannot undo this.'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
  });

  testWidgets('the delete button is enabled only after DELETE is typed',
      (tester) async {
    await _open(tester, service: service);
    final field = find.byType(TextField);

    expect(_enabled(tester, _deleteButton), isFalse);

    await tester.enterText(field, 'delete');
    await tester.pump();
    expect(_enabled(tester, _deleteButton), isFalse);

    await tester.enterText(field, 'DELET');
    await tester.pump();
    expect(_enabled(tester, _deleteButton), isFalse);

    await tester.enterText(field, 'DELETE');
    await tester.pump();
    expect(_enabled(tester, _deleteButton), isTrue);
  });

  testWidgets('the delete button uses the error color', (tester) async {
    await _open(tester, service: service);
    await tester.enterText(find.byType(TextField), 'DELETE');
    await tester.pump();

    final context = tester.element(_deleteButton);
    final error = Theme.of(context).colorScheme.error;
    final style = tester.widget<FilledButton>(_deleteButton).style!;
    expect(style.backgroundColor!.resolve(<WidgetState>{}), error);
  });

  testWidgets('cancel closes the sheet and returns false', (tester) async {
    final result = await _open(tester, service: service);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Delete your account'), findsNothing);
    expect(result.value, isFalse);
    expect(service.calls, 0);
  });

  testWidgets('shows a busy state, then closes and returns true',
      (tester) async {
    service.gate = Completer<void>();
    final result = await _open(tester, service: service);

    await tester.enterText(find.byType(TextField), 'DELETE');
    await tester.pump();
    await tester.tap(_deleteButton);
    await tester.pump();

    expect(service.calls, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Delete account'), findsNothing);
    final cancel = find.widgetWithText(OutlinedButton, 'Cancel');
    expect(_enabled(tester, cancel), isFalse);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);

    service.gate!.complete();
    await tester.pumpAndSettle();

    expect(find.text('Delete your account'), findsNothing);
    expect(result.value, isTrue);
  });

  testWidgets('a failure shows an inline error and keeps the sheet open',
      (tester) async {
    service.error = const PostgrestException(message: 'boom', code: '500');
    final result = await _open(tester, service: service);

    await tester.enterText(find.byType(TextField), 'DELETE');
    await tester.pump();
    await tester.tap(_deleteButton);
    await tester.pumpAndSettle();

    expect(find.text('Delete your account'), findsOneWidget);
    expect(find.text(friendlyError(service.error!)), findsOneWidget);
    expect(_enabled(tester, _deleteButton), isTrue);
    expect(result.value, isNull);

    // A second try that succeeds clears the error.
    service.error = null;
    await tester.tap(_deleteButton);
    await tester.pumpAndSettle();
    expect(service.calls, 2);
    expect(result.value, isTrue);
  });

  testWidgets('with no service, shows an inline error', (tester) async {
    await _open(tester, service: null);

    await tester.enterText(find.byType(TextField), 'DELETE');
    await tester.pump();
    await tester.tap(_deleteButton);
    await tester.pump();

    expect(
      find.text('Account deletion is not available right now.'),
      findsOneWidget,
    );
  });
}

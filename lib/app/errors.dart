import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../platform/restriction_engine/restriction_engine.dart'
    show NoBlockedAppsSelectedException;
import '../ui/spacing.dart';

/// Generic copy that is safe to show to users in release builds.
const String kOfflineErrorMessage =
    "You're offline. Check your connection and try again.";
const String kRateLimitErrorMessage =
    'Too many attempts. Wait a minute and try again.';
const String kSignInErrorMessage = "Couldn't sign in. Try again.";
const String kServerErrorMessage =
    'Something went wrong on our side. Try again.';
const String kGenericErrorMessage = 'Something went wrong. Try again.';

/// [StateError] messages that the app writes for users. In release builds,
/// only these messages pass through [friendlyError]. All other [StateError]
/// messages are developer text and show as [kGenericErrorMessage].
/// The message when iOS has no blocked apps for a focus session.
const String kNoBlockedAppsMessage =
    'Choose the apps to block before you start a session.';

const Set<String> kUserFacingStateErrorMessages = {
  kNoBlockedAppsMessage,
  'No cameras available on this device.',
  'End time must be in the future.',
  'No emergency exceptions remaining for this session',
  'A daily note already exists for this date',
  'Note not found',
  'Tracker not found',
  'Policy not found',
};

/// The server content filter (App Review guideline 1.2) rejected a text.
/// The server raises `objectionable_content` with the field in `detail`.
bool isObjectionableContentError(Object error) =>
    error.toString().contains('objectionable_content');

/// Friendly copy for an `objectionable_content` error, by field.
String objectionableContentMessage(Object error) {
  final text = error.toString();
  if (text.contains('display_name')) {
    return "Your name has words we don't allow. Change it, then try again.";
  }
  if (text.contains('username')) {
    return "That username has words we don't allow. Pick another one.";
  }
  if (text.contains('stake_charity')) {
    return "That charity name has words we don't allow. Use another name.";
  }
  if (text.contains('reason')) {
    return "Your reason has words we don't allow. Use different words.";
  }
  return kObjectionableContentMessage;
}

const String kObjectionableContentMessage =
    "That text has words we don't allow. Use different words.";

/// The copy for a [NetworkFailure] in the short crew and social messages.
const String kNoConnectionMessage = 'No connection. Try again.';

/// A typed "the device could not reach the server" failure.
///
/// Code that talks to the network can throw it, and UI code can classify a
/// raw error with [NetworkFailure.fromError] instead of matching
/// `SocketException` text at each call site.
class NetworkFailure implements Exception {
  const NetworkFailure([this.cause]);

  /// The raw error, if this failure wraps one.
  final Object? cause;

  /// Returns a [NetworkFailure] when [error] is a lost or refused
  /// connection, otherwise null.
  ///
  /// It matches a [NetworkFailure], a [SocketException], the HTTP client's
  /// `ClientException` (Supabase does not export that type, so the check is
  /// by type name), and an error that wraps one of them in its text. Timeouts
  /// are not matched here; [isNetworkError] covers the wider set.
  static NetworkFailure? fromError(Object error) {
    if (error is NetworkFailure) return error;
    if (error is SocketException) return NetworkFailure(error);
    final type = error.runtimeType.toString();
    if (type == 'ClientException' || type == 'SocketException') {
      return NetworkFailure(error);
    }
    final text = error.toString();
    if (text.contains('SocketException') || text.contains('ClientException')) {
      return NetworkFailure(error);
    }
    return null;
  }

  /// True if [fromError] classifies [error] as a [NetworkFailure].
  static bool matches(Object error) => fromError(error) != null;

  @override
  String toString() =>
      cause == null ? 'NetworkFailure' : 'NetworkFailure: $cause';
}

/// Returns true if [error] looks like a network, socket or timeout failure.
bool isNetworkError(Object error) {
  if (error is NetworkFailure) return true;
  if (error is TimeoutException) return true;
  if (error is AuthRetryableFetchException) return true;
  final type = error.runtimeType.toString();
  if (type.contains('SocketException') ||
      type.contains('ClientException') ||
      type.contains('HandshakeException') ||
      type.contains('HttpException') ||
      type.contains('TimeoutException')) {
    return true;
  }
  final raw = error.toString().toLowerCase();
  return raw.contains('socketexception') ||
      raw.contains('clientexception') ||
      raw.contains('failed host lookup') ||
      raw.contains('network is unreachable') ||
      raw.contains('connection refused') ||
      raw.contains('connection reset') ||
      raw.contains('connection closed') ||
      raw.contains('timed out');
}

/// Map raw exceptions into concise, user-friendly messages.
///
/// Keep this small and boring; it is used in UI. In release builds
/// ([debug] is false) the result never contains backend names, file paths,
/// status codes or raw exception text. Developer hints show only in debug.
/// The [debug] parameter defaults to [kDebugMode]; tests can set it.
String friendlyError(Object error, {bool? debug}) {
  final isDebug = debug ?? kDebugMode;

  if (isNetworkError(error)) return kOfflineErrorMessage;

  if (error is NoBlockedAppsSelectedException) {
    return kNoBlockedAppsMessage;
  }

  if (error is StateError) {
    final msg = error.message.toString().trim();
    if (isDebug) {
      if (msg.isNotEmpty) return msg;
    } else if (kUserFacingStateErrorMessages.contains(msg)) {
      return msg;
    }
    return kGenericErrorMessage;
  }

  if (error is AuthException) {
    final msg = error.message.toLowerCase();
    if (msg.contains('invalid login credentials')) {
      return 'The email or password is not correct.';
    }
    if (msg.contains('user already registered')) {
      return 'That email is already registered. Try signing in instead.';
    }
    if (msg.contains('email not confirmed')) {
      return 'Confirm your email, then try again.';
    }
    if (error.statusCode == '429' ||
        msg.contains('rate limit') ||
        msg.contains('too many requests') ||
        (error.code ?? '').contains('rate_limit')) {
      return kRateLimitErrorMessage;
    }
    if (isDebug && error.message.trim().isNotEmpty) return error.message;
    return kSignInErrorMessage;
  }

  if (error is PostgrestException) {
    final msg = error.message.toLowerCase();
    final details = (error.details?.toString() ?? '').toLowerCase();
    final hint = (error.hint?.toString() ?? '').toLowerCase();
    final combined = '$msg $details $hint';

    if (msg.contains('objectionable_content')) {
      return objectionableContentMessage(error);
    }

    // Feedback constraints (keep these aligned with supabase migrations).
    if (combined.contains('user_feedback_description_length')) {
      return 'Your description is too long. Keep it under 280 characters, then try again.';
    }
    if (combined.contains('user_feedback_details_length')) {
      return 'Your details are too long. Keep them under 2000 characters, then try again.';
    }

    // Release builds never show schema, policy or function details.
    if (!isDebug) return kServerErrorMessage;

    // Common schema mismatch when the repo code is newer than the Supabase DB.
    bool looksLikeMissingColumn(String column) {
      final c = column.toLowerCase();
      if (!combined.contains(c)) return false;
      return combined.contains('does not exist') ||
          combined.contains('could not find the column') ||
          (combined.contains('column') && combined.contains('not found'));
    }

    // Common schema mismatch when the repo code is newer than the Supabase DB.
    if (looksLikeMissingColumn('in_progress')) {
      return 'Your Supabase schema is missing `tasks.in_progress`. Apply the migration in `supabase/migrations/20260112000000_add_tasks_in_progress.sql`, then restart the app.';
    }

    if (looksLikeMissingColumn('notes') ||
        looksLikeMissingColumn('next_step') ||
        looksLikeMissingColumn('estimated_minutes') ||
        looksLikeMissingColumn('actual_minutes')) {
      return 'Your Supabase schema is missing Task Details columns on `tasks`. Run `docs/SUPABASE_TASK_DETAILS_SCHEMA.sql` in the Supabase SQL editor, then restart the app.';
    }

    if (combined.contains('task_subtasks') &&
        (combined.contains('does not exist') ||
            combined.contains('could not find the table') ||
            (combined.contains('relation') &&
                combined.contains('does not exist')))) {
      return 'Your Supabase schema is missing the `task_subtasks` table. Run `docs/SUPABASE_TASK_DETAILS_SCHEMA.sql` in the Supabase SQL editor, then restart the app.';
    }

    if (combined.contains('permission denied') || combined.contains('rls')) {
      return 'Permission denied by the database (RLS). Check your Supabase policies, then try again.';
    }

    // Check for function/table not found errors
    if (combined.contains('function') &&
        (combined.contains('does not exist') ||
            combined.contains('not found'))) {
      if (combined.contains('is_admin')) {
        return 'The is_admin() function is missing. Apply the migration in supabase/migrations/20260115_000001_admin_users.sql, then restart the app.';
      }
      if (combined.contains('admin_list_users')) {
        return 'The admin_list_users() function is missing. Apply the migration in supabase/migrations/20260116_000001_admin_user_management.sql, then restart the app.';
      }
      return 'Database function not found. Make sure all migrations are applied.';
    }

    // Check for missing admin_users table
    if ((combined.contains('admin_users') ||
            combined.contains('admin users')) &&
        (combined.contains('does not exist') ||
            combined.contains('could not find the table') ||
            (combined.contains('relation') &&
                combined.contains('does not exist')))) {
      return 'The admin_users table is missing. Apply the migration in supabase/migrations/20260115_000001_admin_users.sql, then restart the app.';
    }

    // Check for missing user_feedback table
    if ((combined.contains('user_feedback') ||
            combined.contains('user feedback')) &&
        (combined.contains('does not exist') ||
            combined.contains('could not find the table') ||
            (combined.contains('relation') &&
                combined.contains('does not exist')))) {
      return 'The user_feedback table is missing. Apply the migration in supabase/migrations/20260112_000001_user_feedback.sql, then restart the app.';
    }

    // Keep it concise; raw details can be shown via `showErrorDialog` when needed.
    return kServerErrorMessage;
  }

  return kGenericErrorMessage;
}

Future<void> showErrorDialog(
  BuildContext context, {
  String title = 'Something went wrong',
  required Object error,
  String? message,

  /// Set to true only in dev/debug or when user explicitly requests "technical details".
  /// Avoid leaking stack traces and internal messages in production.
  bool includeRawDetails = false,
}) async {
  final friendly = message ?? friendlyError(error);
  final raw = error.toString();
  final showRaw = includeRawDetails &&
      raw.trim().isNotEmpty &&
      raw.trim() != friendly.trim();

  return showDialog<void>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(friendly),
              if (showRaw) ...[
                const SizedBox(height: 12),
                Text('Details', style: theme.textTheme.labelLarge),
                const SizedBox(height: AppSpace.s4),
                SelectableText(
                  raw,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      );
    },
  );
}

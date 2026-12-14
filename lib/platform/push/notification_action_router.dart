import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../data/social/social_models.dart';
import '../../data/social/social_repository.dart';

/// One lock screen action (crew v2 R10), as the native queue stores it.
class NotificationAction {
  const NotificationAction({
    required this.action,
    this.alertId,
    this.requestId,
    this.friendshipId,
    this.sessionId,
    this.uid,
  });

  final String action;
  final String? alertId;
  final String? requestId;
  final String? friendshipId;

  /// The crew session of a CREW_* action (crew consent R21, R22).
  final String? sessionId;

  /// The id of the entry in the native queue, or null.
  final String? uid;

  /// Reads a map of the native channel. Returns null if it has no action.
  static NotificationAction? fromMap(Object? raw) {
    if (raw is! Map) return null;
    String? read(String key) {
      final v = raw[key];
      if (v is! String) return null;
      final t = v.trim();
      return t.isEmpty ? null : t;
    }

    final action = read('action');
    if (action == null) return null;
    return NotificationAction(
      action: action,
      alertId: read('alert_id'),
      requestId: read('request_id'),
      friendshipId: read('friendship_id'),
      sessionId: read('session_id'),
      uid: read('uid'),
    );
  }

  @override
  String toString() => 'NotificationAction($action)';
}

/// Sends a lock screen action to the server.
///
/// It is pure Dart (no platform channel), so tests can drive it.
class NotificationActionRouter {
  NotificationActionRouter(
    this._repository, {
    bool Function(Object error)? isPermanentError,
    this.onRequestClosed,
  }) : _isPermanentError = isPermanentError ?? _defaultPermanent;

  final SocialRepository? Function() _repository;
  final bool Function(Object error) _isPermanentError;

  /// Called when an EXIT_* answer fails because the request is no longer
  /// open (`request_closed`: it expired, was withdrawn or was settled). The
  /// app tells the user that the answer did not go out.
  final FutureOr<void> Function(String requestId)? onRequestClosed;

  /// True if [e] is the `request_closed` error of `respond_exit_request`.
  static bool isRequestClosed(Object e) =>
      e.toString().contains('request_closed');

  static const String reactClown = 'REACT_CLOWN';
  static const String reactSkull = 'REACT_SKULL';
  static const String reactSnail = 'REACT_SNAIL';
  static const String reactTryAgain = 'REACT_TRY_AGAIN';
  static const String exitStay = 'EXIT_STAY';
  static const String exitRelease = 'EXIT_RELEASE';
  static const String friendAccept = 'FRIEND_ACCEPT';
  static const String crewIn = 'CREW_IN';
  static const String crewDecline = 'CREW_DECLINE';
  static const String crewReferee = 'CREW_REFEREE';

  /// The answer of a CREW_* action as (accept, referee), or null.
  /// CREW_REFEREE says "I'm in" and accepts the referee role.
  static (bool, bool?)? crewAnswerFor(String action) => switch (action) {
        crewIn => (true, null),
        crewDecline => (false, null),
        crewReferee => (true, true),
        _ => null,
      };

  /// The reaction of a REACT_* action, or null.
  static ReactionKey? reactionFor(String action) => switch (action) {
        reactClown => ReactionKey.clown,
        reactSkull => ReactionKey.skull,
        reactSnail => ReactionKey.snail,
        reactTryAgain => ReactionKey.tryAgain,
        _ => null,
      };

  /// The exit answer of an EXIT_* action, or null.
  static ExitResponseKind? exitResponseFor(String action) => switch (action) {
        exitStay => ExitResponseKind.stay,
        exitRelease => ExitResponseKind.release,
        _ => null,
      };

  /// A server error means that a retry cannot succeed (for example, the
  /// request expired or the user is not in the crew). A network error can.
  static bool _defaultPermanent(Object e) => e is PostgrestException;

  /// Sends [a] to the server.
  ///
  /// Returns true if the action is done and must leave the queue: it went
  /// out, the server rejected it for good, or it is not valid. Returns false
  /// if a later try can succeed (no repository yet, or a network error).
  Future<bool> handle(NotificationAction a) async {
    final crew = crewAnswerFor(a.action);
    if (crew != null) return _handleCrew(a, crew);
    final reaction = reactionFor(a.action);
    final exit = exitResponseFor(a.action);
    final isFriend = a.action == friendAccept;
    if (reaction == null && exit == null && !isFriend) return true;

    final String? id;
    if (reaction != null) {
      id = a.alertId;
    } else if (exit != null) {
      id = a.requestId;
    } else {
      id = a.friendshipId;
    }
    if (id == null) return true;

    final repo = _repository();
    if (repo == null) return false;
    try {
      if (reaction != null) {
        await repo.react(id, reaction);
      } else if (exit != null) {
        await repo.respondExitRequest(id, exit);
      } else {
        await repo.respond(id, accept: true);
      }
      return true;
    } catch (e) {
      if (exit != null && isRequestClosed(e)) {
        try {
          await onRequestClosed?.call(id);
        } catch (_) {
          // The notice is best effort. The action is done either way.
        }
        return true;
      }
      return _isPermanentError(e);
    }
  }

  Future<bool> _handleCrew(NotificationAction a, (bool, bool?) answer) async {
    final id = a.sessionId;
    if (id == null) return true;
    final repo = _repository();
    if (repo == null) return false;
    try {
      await repo.answerCrewInvite(id, accept: answer.$1, referee: answer.$2);
      return true;
    } catch (e) {
      return _isPermanentError(e);
    }
  }

  /// Sends each action in order. Returns the uids of the actions that are
  /// done (see [handle]).
  Future<List<String>> handleAll(Iterable<NotificationAction> actions) async {
    final done = <String>[];
    for (final a in actions) {
      if (await handle(a)) {
        final uid = a.uid;
        if (uid != null) done.add(uid);
      }
    }
    return done;
  }
}

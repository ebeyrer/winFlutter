import 'social_models.dart';

/// Access to the social features: friends, crews, quit alerts and reactions.
abstract interface class SocialRepository {
  /// Returns my profile, or null if I have none or I am not signed in.
  Future<Profile?> myProfile();

  /// Claims a username. The server overwrites the display name with [displayName].
  Future<Profile> claimUsername(String username, {String? displayName});
  Future<void> setDiscoverable(bool value);

  Future<List<Profile>> search(String query);
  Future<Profile?> profileByUsername(String username);

  /// Returns my friend edges. It hides declined requests that I received.
  /// It shows a declined request that I sent as pending.
  ///
  /// It hides a declined request that I cancelled.
  Future<List<FriendEdge>> friendEdges();
  Future<void> sendRequest(String userId);
  Future<void> respond(String friendshipId, {required bool accept});
  Future<void> removeFriend(String userId);
  Future<void> block(String userId);
  Future<void> unblock(String userId);
  Future<void> report(String userId, String reason);

  Future<List<Profile>> matchContacts(List<String> normalizedEmails);

  Future<void> startCrewSession({
    required String sessionId,
    required DateTime plannedEndAt,
    required List<String> memberIds,
    String? taskTitle,
    required bool hideTaskName,
  });
  Future<void> heartbeat(String sessionId);

  /// Ends the crew session. [endedAt] is the time of the end on this device.
  /// If it is null, the server uses the time when it gets the call.
  Future<void> endCrewSession(
    String sessionId, {
    required bool completed,
    DateTime? endedAt,
  });

  /// Returns the alerts where I am owner or crew member, newest first.
  Future<List<QuitAlert>> alerts();
  Future<QuitAlert?> alert(String id);
  Future<List<Reaction>> reactions(String alertId);
  Future<void> react(String alertId, ReactionKey key);

  /// Uploads the clown photo of a crew session. A second upload replaces it.
  Future<void> uploadClownPhoto(String sessionId, List<int> bytes);

  /// Attaches the uploaded photo to the alert of the session.
  /// Returns the alert id, or null if the session has no alert or no photo.
  Future<String?> attachAlertPhoto(String sessionId);

  /// Returns a short-lived URL for the photo at [path], or null.
  Future<String?> clownPhotoUrl(String path);

  /// Sends the IANA time zone of this device (for example "Europe/Berlin").
  /// The server uses it to settle the day results.
  Future<void> setTimezone(String timezone);

  /// True if friends see my day results and get an alert when I lose a day.
  /// The default is true.
  Future<bool> shareDayResults();
  Future<void> setShareDayResults(bool value);

  /// Returns the day results of [userIds] from [since] (a local date), newest
  /// first. RLS returns only my rows and the rows of friends who share them.
  Future<List<DayResult>> dayResults(
    List<String> userIds, {
    required DateTime since,
  });

  /// Returns my ledger rows of [date] (a local date). These are the
  /// Must-Wins that left that day before the server settled it.
  Future<List<DayLedgerEntry>> myDayTaskLedger({required DateTime date});
}

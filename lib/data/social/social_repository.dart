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
  /// Reports a user. With [alertId] (and the alert's [photoPath]), the
  /// report names the content: the server stores the alert text and keeps
  /// the photo for review after it expires.
  Future<void> report(
    String userId,
    String reason, {
    String? alertId,
    String? photoPath,
  });

  /// True if the server content filter allows [text] (App Review 1.2).
  /// The server checks again on save; this is for early feedback.
  Future<bool> isContentAllowed(String text);

  Future<List<Profile>> matchContacts(List<String> normalizedEmails);

  Future<void> startCrewSession({
    required String sessionId,
    required DateTime plannedEndAt,
    required List<String> memberIds,
    String? taskTitle,
    required bool hideTaskName,
    CrewStake? stake,
  });
  Future<void> heartbeat(String sessionId);

  /// Ends the crew session. [endedAt] is the time of the end on this device.
  /// If it is null, the server uses the time when it gets the call.
  ///
  /// [reason] overrides [completed] when it is set (crew v2 reasons
  /// `approved_exit` and `interrupted`).
  ///
  /// [pausedSeconds] is the call pause time that this device measured. The
  /// server credits at most this much pause (a failed resume call must not
  /// move the planned end). Null: the server uses its own pause time.
  Future<void> endCrewSession(
    String sessionId, {
    required bool completed,
    DateTime? endedAt,
    CrewEndReason? reason,
    int? pausedSeconds,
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

  // -------------------------------------------------------------------------
  // Crew v2 (docs/CREW_V2_SPEC.md)
  // -------------------------------------------------------------------------

  /// Asks the crew to let me end the session (R8 talk-down, R17 emergency).
  Future<ExitRequest> requestExit(
    String sessionId,
    ExitRequestKind kind, {
    String? reason,
  });

  /// A crew member answers an exit request.
  Future<ExitRequest> respondExitRequest(
    String requestId,
    ExitResponseKind response,
  );

  /// The owner withdraws the request (the owner stays).
  Future<void> withdrawExitRequest(String requestId);

  /// The request with its answers. The owner and the crew can read it.
  Future<ExitRequest?> exitRequestStatus(String requestId);

  /// The number of emergency exits that I can still use in 30 days (R17).
  Future<int> emergencyExitsLeft();

  /// Pauses the crew session for a phone call (R16).
  Future<void> pauseCrewSession(String sessionId);
  Future<void> resumeCrewSession(String sessionId);

  /// My shared streaks with my friends (R9).
  Future<List<CrewStreak>> crewStreaks();

  /// Open sessions of friends where I am a crew member.
  Future<List<CrewActivity>> crewActivity();

  /// My crew session for the focus session [sessionId], or null if that
  /// session has no crew. The Mac uses it for a session the iPhone runs.
  Future<OwnCrewSession?> myCrewSession(String sessionId);

  /// Pledges where I am the owner or the referee (R11).
  Future<List<StakePledge>> stakePledges();
  Future<void> markStakePaid(String pledgeId);
  Future<void> confirmStakePaid(String pledgeId);
  Future<void> forgiveStake(String pledgeId);

  /// The counts for the Crew tab badge (R6).
  Future<SocialBadgeCounts> badgeCounts();
  Future<void> markAlertsSeen();

  // Crew consent (R21 to R25).

  /// Open sessions of friends that wait for my answer.
  Future<List<CrewInvite>> crewInvites();

  /// Says "I'm in" ([accept] true) or "Not tonight". For the referee of a
  /// waiting stake, [referee] true accepts the role and false declines it;
  /// null leaves it open.
  Future<CrewInviteAnswer> answerCrewInvite(
    String sessionId, {
    required bool accept,
    bool? referee,
  });

  /// Leaves the crew of a friend's ongoing session.
  Future<void> leaveCrew(String sessionId);

  /// The answers to my own session, or null if there is none.
  Future<CrewRsvps?> crewRsvps(String sessionId);

  /// My settings about each friend (friend id -> settings).
  Future<Map<String, FriendSettings>> friendSettings();
  Future<void> setFriendSettings(String friendId, FriendSettings settings);

  /// My friends who said "never make me referee" about me.
  Future<Set<String>> refereeOptOuts();

  /// "Tell me when friends struggle" (level 3 alerts of friends not on my
  /// crew). Off by default.
  Future<bool> notifyFriendStruggles();
  Future<void> setNotifyFriendStruggles(bool value);
}

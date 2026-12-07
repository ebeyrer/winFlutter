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
}

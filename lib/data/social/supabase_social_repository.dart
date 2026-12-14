import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/social/clown_photo_store.dart';
import 'social_models.dart';
import 'social_repository.dart';

class SupabaseSocialRepository implements SocialRepository {
  SupabaseSocialRepository(this._client);

  final SupabaseClient _client;

  static const _profileColumns =
      'user_id,username,display_name,discoverable_by_email';
  static const _photoBucket = 'clown-photos';
  static const _alertLimit = 50;

  String? get _userIdOrNull => _client.auth.currentSession?.user.id;

  String _requireUserId() {
    final uid = _userIdOrNull;
    if (uid == null || uid.isEmpty) {
      throw const AuthException('Not signed in');
    }
    return uid;
  }

  List<Map<String, dynamic>> _rows(Object? data) =>
      (data as List).cast<Map<String, dynamic>>();

  /// Loads the profiles for [ids]. The result maps user id to profile.
  Future<Map<String, Profile>> _profilesByIds(Iterable<String> ids) async {
    final unique = ids.toSet().toList();
    if (unique.isEmpty) return {};
    final data = await _client
        .from('profiles')
        .select(_profileColumns)
        .inFilter('user_id', unique);
    return {
      for (final row in _rows(data))
        row['user_id'] as String: Profile.fromJson(row),
    };
  }

  @override
  Future<Profile?> myProfile() async {
    final uid = _userIdOrNull;
    if (uid == null || uid.isEmpty) return null;
    final row = await _client
        .from('profiles')
        .select(_profileColumns)
        .eq('user_id', uid)
        .maybeSingle();
    return row == null ? null : Profile.fromJson(row);
  }

  @override
  Future<Profile> claimUsername(String username, {String? displayName}) async {
    _requireUserId();
    final data = await _client.rpc<dynamic>(
      'claim_username',
      params: {
        'p_username': username,
        'p_display_name': displayName,
      },
    );
    return Profile.fromJson(Map<String, dynamic>.from(data as Map));
  }

  @override
  Future<void> setDiscoverable(bool value) async {
    final uid = _requireUserId();
    await _client
        .from('profiles')
        .update({'discoverable_by_email': value}).eq('user_id', uid);
  }

  @override
  Future<List<Profile>> search(String query) async {
    _requireUserId();
    final data = await _client.rpc<dynamic>(
      'search_profiles',
      params: {
        'p_query': query,
      },
    );
    return _rows(data).map(Profile.fromJson).toList();
  }

  @override
  Future<Profile?> profileByUsername(String username) async {
    _requireUserId();
    final row = await _client
        .from('profiles')
        .select(_profileColumns)
        .eq('username', username.trim().toLowerCase())
        .maybeSingle();
    return row == null ? null : Profile.fromJson(row);
  }

  @override
  Future<List<FriendEdge>> friendEdges() async {
    final me = _requireUserId();
    final data = await _client
        .from('friendships')
        .select('id,requester_id,addressee_id,status,requester_cancelled')
        .order('created_at', ascending: false);
    final rows = _rows(data).where((r) {
      // A decline stays silent for the requester. The addressee does not see it.
      // A declined request that the requester cancelled is not visible.
      final declined = r['status'] == 'declined';
      if (declined && r['addressee_id'] == me) return false;
      return !(declined && r['requester_cancelled'] == true);
    }).toList();
    final profiles = await _profilesByIds(
      rows.map(
        (r) => (r['requester_id'] == me ? r['addressee_id'] : r['requester_id'])
            as String,
      ),
    );
    final edges = <FriendEdge>[];
    for (final r in rows) {
      final incoming = r['addressee_id'] == me;
      final otherId =
          (incoming ? r['requester_id'] : r['addressee_id']) as String;
      final other = profiles[otherId];
      if (other == null) continue;
      var status = FriendStatus.values.byName(r['status'] as String);
      if (status == FriendStatus.declined) status = FriendStatus.pending;
      edges.add(
        FriendEdge(
          id: r['id'] as String,
          other: other,
          status: status,
          incoming: incoming,
        ),
      );
    }
    return edges;
  }

  @override
  Future<void> sendRequest(String userId) async {
    await _client
        .rpc<dynamic>('send_friend_request', params: {'p_addressee': userId});
  }

  @override
  Future<void> respond(String friendshipId, {required bool accept}) async {
    await _client.rpc<dynamic>(
      'respond_friend_request',
      params: {
        'p_friendship': friendshipId,
        'p_accept': accept,
      },
    );
  }

  @override
  Future<void> removeFriend(String userId) async {
    await _client.rpc<dynamic>('remove_friend', params: {'p_other': userId});
  }

  @override
  Future<void> block(String userId) async {
    await _client.rpc<dynamic>('block_user', params: {'p_other': userId});
  }

  @override
  Future<void> unblock(String userId) async {
    await _client.rpc<dynamic>('unblock_user', params: {'p_other': userId});
  }

  @override
  Future<void> report(
    String userId,
    String reason, {
    String? alertId,
    String? photoPath,
  }) async {
    final me = _requireUserId();
    try {
      await _client.rpc<dynamic>(
        'report_content',
        params: {
          'p_reported_user': userId,
          'p_reason': reason,
          'p_alert_id': alertId,
          'p_photo_path': photoPath,
        },
      );
    } on PostgrestException catch (e) {
      // An older database has no report_content. Keep the plain report.
      if (e.code != 'PGRST202') rethrow;
      await _client.from('user_feedback').insert({
        'user_id': me,
        'kind': 'user_report',
        'description': reason,
        'context': {
          'reported_user_id': userId,
          if (alertId != null) 'alert_id': alertId,
          if (photoPath != null) 'photo_path': photoPath,
        },
      });
    }
  }

  @override
  Future<bool> isContentAllowed(String text) async {
    _requireUserId();
    final data = await _client.rpc<dynamic>(
      'content_is_objectionable',
      params: {'p_text': text},
    );
    return data != true;
  }

  @override
  Future<List<Profile>> matchContacts(List<String> normalizedEmails) async {
    _requireUserId();
    final data = await _client.rpc<dynamic>(
      'match_contacts',
      params: {
        'p_emails': normalizedEmails,
      },
    );
    return _rows(data).map(Profile.fromJson).toList();
  }

  @override
  Future<void> startCrewSession({
    required String sessionId,
    required DateTime plannedEndAt,
    required List<String> memberIds,
    String? taskTitle,
    required bool hideTaskName,
    CrewStake? stake,
  }) async {
    await _client.rpc<dynamic>(
      'start_crew_session',
      params: {
        'p_session_id': sessionId,
        'p_planned_end_at': plannedEndAt.toUtc().toIso8601String(),
        'p_member_ids': memberIds,
        'p_task_title': hideTaskName ? null : taskTitle,
        'p_hide_task_name': hideTaskName,
        // The server corrects the device clock with this value.
        'p_client_now': DateTime.now().toUtc().toIso8601String(),
        if (stake != null && stake.isValid) ...{
          'p_stake_cents': stake.amountCents,
          'p_stake_charity': stake.charity.trim(),
          'p_stake_referee': stake.refereeId,
        },
      },
    );
  }

  @override
  Future<void> heartbeat(String sessionId) async {
    await _client.rpc<dynamic>(
      'crew_session_heartbeat',
      params: {'p_session_id': sessionId},
    );
  }

  @override
  Future<void> endCrewSession(
    String sessionId, {
    required bool completed,
    DateTime? endedAt,
    CrewEndReason? reason,
    int? pausedSeconds,
  }) async {
    await _client.rpc<dynamic>(
      'end_crew_session',
      params: {
        'p_session_id': sessionId,
        'p_reason': (reason ??
                (completed ? CrewEndReason.completed : CrewEndReason.earlyExit))
            .wire,
        if (endedAt != null) ...{
          'p_ended_at': endedAt.toUtc().toIso8601String(),
          // The server corrects the device clock with this value.
          'p_client_now': DateTime.now().toUtc().toIso8601String(),
        },
        if (pausedSeconds != null) 'p_client_paused_seconds': pausedSeconds,
      },
    );
  }

  Future<List<QuitAlert>> _attachOwners(List<Map<String, dynamic>> rows) async {
    final owners =
        await _profilesByIds(rows.map((r) => r['owner_id'] as String));
    return [
      for (final r in rows)
        if (owners[r['owner_id']] != null)
          QuitAlert.fromJson(r, owners[r['owner_id']]!),
    ];
  }

  static const _alertColumns =
      'id,session_id,owner_id,kind,minutes_left,minutes_in,task_title,created_at,'
      'day,must_wins_total,must_wins_done,photo_path,escalation_level,'
      'photo_expires_at';

  @override
  Future<List<QuitAlert>> alerts() async {
    _requireUserId();
    final data = await _client
        .from('quit_alerts')
        .select(_alertColumns)
        .order('created_at', ascending: false)
        .limit(_alertLimit);
    return _attachOwners(_rows(data));
  }

  @override
  Future<QuitAlert?> alert(String id) async {
    _requireUserId();
    final data = await _client
        .from('quit_alerts')
        .select(_alertColumns)
        .eq('id', id)
        .limit(1);
    final list = await _attachOwners(_rows(data));
    return list.isEmpty ? null : list.first;
  }

  @override
  Future<List<Reaction>> reactions(String alertId) async {
    _requireUserId();
    final data = await _client
        .from('reactions')
        .select('alert_id,reactor_id,reaction_key,created_at')
        .eq('alert_id', alertId)
        .order('created_at', ascending: false);
    final rows = _rows(data);
    final reactors =
        await _profilesByIds(rows.map((r) => r['reactor_id'] as String));
    return [
      for (final r in rows)
        if (reactors[r['reactor_id']] != null)
          Reaction.fromJson(r, reactors[r['reactor_id']]!),
    ];
  }

  @override
  Future<void> react(String alertId, ReactionKey key) async {
    await _client.rpc<dynamic>(
      'react_to_alert',
      params: {
        'p_alert_id': alertId,
        'p_key': key.wire,
      },
    );
  }

  @override
  Future<void> uploadClownPhoto(String sessionId, List<int> bytes) async {
    final uid = _requireUserId();
    await _client.storage.from(_photoBucket).uploadBinary(
          ClownPhotoStore.storagePath(uid, sessionId),
          Uint8List.fromList(bytes),
          fileOptions: const FileOptions(
            contentType: ClownPhotoStore.contentType,
            upsert: true,
          ),
        );
  }

  @override
  Future<String?> attachAlertPhoto(String sessionId) async {
    _requireUserId();
    final data = await _client.rpc<dynamic>(
      'attach_alert_photo',
      params: {'p_session_id': sessionId},
    );
    return data as String?;
  }

  @override
  Future<String?> clownPhotoUrl(String path) async {
    _requireUserId();
    return _client.storage.from(_photoBucket).createSignedUrl(path, 3600);
  }

  @override
  Future<void> setTimezone(String timezone) async {
    _requireUserId();
    await _client.rpc<dynamic>(
      'set_my_timezone',
      params: {'p_tz': timezone},
    );
  }

  @override
  Future<bool> shareDayResults() async {
    final uid = _userIdOrNull;
    if (uid == null || uid.isEmpty) return false;
    final row = await _client
        .from('day_settings')
        .select('share_day_results')
        .eq('user_id', uid)
        .maybeSingle();
    return (row?['share_day_results'] as bool?) ?? false;
  }

  @override
  Future<void> setShareDayResults(bool value) async {
    _requireUserId();
    await _client.rpc<dynamic>(
      'set_share_day_results',
      params: {'p_value': value},
    );
  }

  @override
  Future<List<DayResult>> dayResults(
    List<String> userIds, {
    required DateTime since,
  }) async {
    _requireUserId();
    if (userIds.isEmpty) return const [];
    final y = since.year.toString().padLeft(4, '0');
    final m = since.month.toString().padLeft(2, '0');
    final d = since.day.toString().padLeft(2, '0');
    final data = await _client
        .from('day_results')
        .select('user_id,date,result,must_wins_total,must_wins_done')
        .inFilter('user_id', userIds.toSet().toList())
        .gte('date', '$y-$m-$d')
        .order('date', ascending: false);
    return _rows(data).map(DayResult.fromJson).toList();
  }

  @override
  Future<List<DayLedgerEntry>> myDayTaskLedger({required DateTime date}) async {
    final uid = _requireUserId();
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    final data = await _client
        .from('day_task_ledger')
        .select('task_id,date,completed')
        .eq('user_id', uid)
        .eq('date', '$y-$m-$d');
    return _rows(data).map(DayLedgerEntry.fromJson).toList();
  }

  // -------------------------------------------------------------------------
  // Crew v2 (docs/CREW_V2_SPEC.md)
  // -------------------------------------------------------------------------

  Map<String, dynamic> _one(dynamic data) {
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is List && data.isNotEmpty && data.first is Map) {
      return Map<String, dynamic>.from(data.first as Map);
    }
    throw StateError('Unexpected RPC result: $data');
  }

  @override
  Future<ExitRequest> requestExit(
    String sessionId,
    ExitRequestKind kind, {
    String? reason,
  }) async {
    _requireUserId();
    final data = await _client.rpc<dynamic>('request_exit', params: {
      'p_session_id': sessionId,
      'p_kind': kind.wire,
      'p_reason': (reason == null || reason.trim().isEmpty) ? null : reason.trim(),
    });
    return ExitRequest.fromJson(_one(data));
  }

  @override
  Future<ExitRequest> respondExitRequest(
    String requestId,
    ExitResponseKind response,
  ) async {
    _requireUserId();
    final data = await _client.rpc<dynamic>('respond_exit_request', params: {
      'p_request_id': requestId,
      'p_response': response.wire,
    });
    return ExitRequest.fromJson(_one(data));
  }

  @override
  Future<void> withdrawExitRequest(String requestId) async {
    _requireUserId();
    await _client.rpc<dynamic>('withdraw_exit_request',
        params: {'p_request_id': requestId});
  }

  @override
  Future<ExitRequest?> exitRequestStatus(String requestId) async {
    _requireUserId();
    final data = await _client.rpc<dynamic>('exit_request_status',
        params: {'p_request_id': requestId});
    if (data == null) return null;
    return ExitRequest.fromJson(_one(data));
  }

  @override
  Future<int> emergencyExitsLeft() async {
    _requireUserId();
    final data = await _client.rpc<dynamic>('emergency_exits_left');
    return (data as num?)?.toInt() ?? 0;
  }

  @override
  Future<void> pauseCrewSession(String sessionId) async {
    _requireUserId();
    await _client.rpc<dynamic>('pause_crew_session',
        params: {'p_session_id': sessionId});
  }

  @override
  Future<void> resumeCrewSession(String sessionId) async {
    _requireUserId();
    await _client.rpc<dynamic>('resume_crew_session',
        params: {'p_session_id': sessionId});
  }

  @override
  Future<List<CrewStreak>> crewStreaks() async {
    _requireUserId();
    final data = await _client.rpc<dynamic>('my_crew_streaks');
    return [for (final r in _rows(data)) CrewStreak.fromJson(r)];
  }

  @override
  Future<List<CrewActivity>> crewActivity() async {
    _requireUserId();
    final data = await _client.rpc<dynamic>('crew_activity');
    return [for (final r in _rows(data)) CrewActivity.fromJson(r)];
  }

  @override
  Future<OwnCrewSession?> myCrewSession(String sessionId) async {
    final uid = _requireUserId();
    final row = await _client
        .from('crew_sessions')
        .select(
          'session_id,planned_end_at,task_title,hide_task_name,stake_cents,'
          'stake_charity,paused_at,ended_at,crew_members(member_id)',
        )
        .eq('session_id', sessionId)
        .eq('owner_id', uid)
        .maybeSingle();
    return row == null ? null : OwnCrewSession.fromJson(row);
  }

  @override
  Future<List<StakePledge>> stakePledges() async {
    _requireUserId();
    final data = await _client.rpc<dynamic>('my_stake_pledges');
    return [for (final r in _rows(data)) StakePledge.fromJson(r)];
  }

  @override
  Future<void> markStakePaid(String pledgeId) async {
    _requireUserId();
    await _client.rpc<dynamic>('mark_stake_paid', params: {'p_pledge_id': pledgeId});
  }

  @override
  Future<void> confirmStakePaid(String pledgeId) async {
    _requireUserId();
    await _client
        .rpc<dynamic>('confirm_stake_paid', params: {'p_pledge_id': pledgeId});
  }

  @override
  Future<void> forgiveStake(String pledgeId) async {
    _requireUserId();
    await _client.rpc<dynamic>('forgive_stake', params: {'p_pledge_id': pledgeId});
  }

  @override
  Future<List<CrewInvite>> crewInvites() async {
    _requireUserId();
    final data = await _client.rpc<dynamic>('my_crew_invites');
    return [for (final r in _rows(data)) CrewInvite.fromJson(r)];
  }

  @override
  Future<CrewInviteAnswer> answerCrewInvite(
    String sessionId, {
    required bool accept,
    bool? referee,
  }) async {
    _requireUserId();
    final data = await _client.rpc<dynamic>(
      'answer_crew_invite',
      params: {
        'p_session_id': sessionId,
        'p_in': accept,
        'p_referee': referee,
      },
    );
    return CrewInviteAnswer.fromJson(_one(data));
  }

  @override
  Future<void> leaveCrew(String sessionId) async {
    _requireUserId();
    await _client.rpc<dynamic>('leave_crew', params: {'p_session_id': sessionId});
  }

  @override
  Future<CrewRsvps?> crewRsvps(String sessionId) async {
    _requireUserId();
    try {
      final data = await _client
          .rpc<dynamic>('crew_rsvps', params: {'p_session_id': sessionId});
      if (data == null) return null;
      return CrewRsvps.fromJson(_one(data));
    } on PostgrestException catch (e) {
      if (e.message.contains('session_not_found')) return null;
      rethrow;
    }
  }

  @override
  Future<Map<String, FriendSettings>> friendSettings() async {
    _requireUserId();
    final data = await _client.rpc<dynamic>('my_friend_settings');
    return {
      for (final r in _rows(data))
        r['friend_id'] as String: FriendSettings(
          muted: (r['muted'] as bool?) ?? false,
          quitOnly: (r['quit_only'] as bool?) ?? false,
          neverReferee: (r['never_referee'] as bool?) ?? false,
        ),
    };
  }

  @override
  Future<void> setFriendSettings(
    String friendId,
    FriendSettings settings,
  ) async {
    _requireUserId();
    await _client.rpc<dynamic>(
      'set_friend_settings',
      params: {
        'p_friend': friendId,
        'p_muted': settings.muted,
        'p_quit_only': settings.quitOnly,
        'p_never_referee': settings.neverReferee,
      },
    );
  }

  @override
  Future<Set<String>> refereeOptOuts() async {
    _requireUserId();
    final data = await _client.rpc<dynamic>('referee_opt_outs');
    if (data is! List) return const {};
    // PostgREST returns a set of uuids as plain values; a row map also works.
    return {
      for (final v in data)
        if (v is String)
          v
        else if (v is Map && v['referee_opt_outs'] is String)
          v['referee_opt_outs'] as String,
    };
  }

  @override
  Future<bool> notifyFriendStruggles() async {
    _requireUserId();
    final data = await _client.rpc<dynamic>('my_social_settings');
    if (data == null) return false;
    return (_one(data)['notify_friend_struggles'] as bool?) ?? false;
  }

  @override
  Future<void> setNotifyFriendStruggles(bool value) async {
    _requireUserId();
    await _client.rpc<dynamic>(
      'set_notify_friend_struggles',
      params: {'p_value': value},
    );
  }

  @override
  Future<SocialBadgeCounts> badgeCounts() async {
    if (_userIdOrNull == null) return SocialBadgeCounts.zero;
    final data = await _client.rpc<dynamic>('social_badge_counts');
    if (data == null) return SocialBadgeCounts.zero;
    return SocialBadgeCounts.fromJson(_one(data));
  }

  @override
  Future<void> markAlertsSeen() async {
    _requireUserId();
    await _client.rpc<dynamic>('mark_alerts_seen');
  }
}

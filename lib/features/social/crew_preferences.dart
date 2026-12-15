import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart' show sharedPreferencesProvider;
import '../../data/social/social_models.dart' show CrewStake;
import '../../data/social/social_providers.dart' show socialUserIdProvider;

/// Returns the SharedPreferences key of [base] for one user.
///
/// The crew state of one user is not visible to a different user on the same
/// device. With no user id, the key is null. Then the callers do not read or
/// write the value. A shared key for all users does not exist.
String? userScopedKey(String base, String? userId) =>
    userId == null ? null : '$base.$userId';

/// The crew for one focus session.
///
/// An empty [memberIds] list is valid. Then no crew session starts.
class CrewChoice {
  const CrewChoice({
    required this.memberIds,
    required this.hideTaskName,
    this.stake,
  });

  static const CrewChoice none =
      CrewChoice(memberIds: <String>[], hideTaskName: false);

  final List<String> memberIds;
  final bool hideTaskName;

  /// The optional money stake (R11). Its referee is always in [memberIds].
  final CrewStake? stake;

  /// The same choice with only [ids]. It drops the stake if its referee
  /// is not in [ids].
  CrewChoice withMembers(List<String> ids) {
    final s = stake;
    return CrewChoice(
      memberIds: ids,
      hideTaskName: hideTaskName,
      stake: s != null && ids.contains(s.refereeId) ? s : null,
    );
  }
}

/// The wire form of [choice] for a remote start command (the Mac sends it to
/// the iPhone). An empty member list means a solo session.
Map<String, Object?> crewChoiceToWire(CrewChoice choice) {
  final stake = choice.stake;
  return {
    'member_ids': List<String>.of(choice.memberIds),
    'hide_task_name': choice.hideTaskName,
    if (stake != null && stake.isValid)
      'stake': {
        'amount_cents': stake.amountCents,
        'charity': stake.charity.trim(),
        'referee_id': stake.refereeId,
      },
  };
}

/// Reads the crew of a remote start command. Returns null if [wire] is null
/// or has no member list; the iPhone then uses its last crew.
CrewChoice? crewChoiceFromWire(Map<String, Object?>? wire) {
  if (wire == null) return null;
  final raw = wire['member_ids'];
  if (raw is! List) return null;
  final ids = List<String>.unmodifiable(raw.whereType<String>());
  CrewStake? stake;
  final s = wire['stake'];
  if (s is Map) {
    final cents = s['amount_cents'];
    final charity = s['charity'];
    final referee = s['referee_id'];
    if (cents is num && charity is String && referee is String) {
      final candidate = CrewStake(
        amountCents: cents.toInt(),
        charity: charity,
        refereeId: referee,
      );
      if (candidate.isValid && ids.contains(referee)) stake = candidate;
    }
  }
  return CrewChoice(
    memberIds: ids,
    hideTaskName: wire['hide_task_name'] == true,
    stake: stake,
  );
}

/// The stake form values that the crew picker shows next time (R11).
class StakeDraft {
  const StakeDraft({
    required this.enabled,
    this.amountCents,
    this.charity = '',
    this.refereeId,
  });

  static const StakeDraft empty = StakeDraft(enabled: false);

  final bool enabled;
  final int? amountCents;
  final String charity;
  final String? refereeId;
}

/// Keeps the last crew choice of one user on the device.
class CrewPreferences {
  CrewPreferences(this._prefs, {String? userId}) : _userId = userId;

  static const String lastCrewKey = 'social.lastCrew';
  static const String hideTaskNameKey = 'social.hideTaskName';

  /// The last stake (R11). [stakeOnKey] is false when the user turned the
  /// stake off; the other values then stay as form defaults.
  static const String stakeOnKey = 'social.stakeOn';
  static const String stakeCentsKey = 'social.stakeCents';
  static const String stakeCharityKey = 'social.stakeCharity';
  static const String stakeRefereeKey = 'social.stakeReferee';

  final SharedPreferences _prefs;
  final String? _userId;

  String? get _lastCrewKey => userScopedKey(lastCrewKey, _userId);
  String? get _hideTaskNameKey => userScopedKey(hideTaskNameKey, _userId);

  /// Returns [CrewChoice.none] if no user is signed in.
  Future<CrewChoice> load() async {
    final crewKey = _lastCrewKey;
    final hideKey = _hideTaskNameKey;
    if (crewKey == null || hideKey == null) return CrewChoice.none;
    final members = List<String>.unmodifiable(
      _prefs.getStringList(crewKey) ?? const <String>[],
    );
    final draft = loadStakeDraft();
    CrewStake? stake;
    final cents = draft.amountCents;
    final referee = draft.refereeId;
    if (draft.enabled && cents != null && referee != null) {
      final s = CrewStake(
        amountCents: cents,
        charity: draft.charity,
        refereeId: referee,
      );
      if (s.isValid && members.contains(referee)) stake = s;
    }
    return CrewChoice(
      memberIds: members,
      hideTaskName: _prefs.getBool(hideKey) ?? false,
      stake: stake,
    );
  }

  /// The last stake values, also when the stake is off.
  StakeDraft loadStakeDraft() {
    String? k(String base) => userScopedKey(base, _userId);
    final onKey = k(stakeOnKey);
    if (onKey == null) return StakeDraft.empty;
    return StakeDraft(
      enabled: _prefs.getBool(onKey) ?? false,
      amountCents: _prefs.getInt(k(stakeCentsKey)!),
      charity: _prefs.getString(k(stakeCharityKey)!) ?? '',
      refereeId: _prefs.getString(k(stakeRefereeKey)!),
    );
  }

  /// Does nothing if no user is signed in.
  Future<void> save(CrewChoice choice) async {
    final crewKey = _lastCrewKey;
    final hideKey = _hideTaskNameKey;
    if (crewKey == null || hideKey == null) return;
    await _prefs.setStringList(crewKey, List.of(choice.memberIds));
    await _prefs.setBool(hideKey, choice.hideTaskName);
    final stake = choice.stake;
    final onKey = userScopedKey(stakeOnKey, _userId)!;
    if (stake == null) {
      // Keep the amount and charity as defaults for the next stake.
      await _prefs.setBool(onKey, false);
      return;
    }
    await _prefs.setBool(onKey, true);
    await _prefs.setInt(
      userScopedKey(stakeCentsKey, _userId)!,
      stake.amountCents,
    );
    await _prefs.setString(
      userScopedKey(stakeCharityKey, _userId)!,
      stake.charity.trim(),
    );
    await _prefs.setString(
      userScopedKey(stakeRefereeKey, _userId)!,
      stake.refereeId,
    );
  }
}

final crewPreferencesProvider = Provider<CrewPreferences>((ref) {
  return CrewPreferences(
    ref.watch(sharedPreferencesProvider),
    userId: ref.watch(socialUserIdProvider),
  );
});

/// The crew that the UI chose for the next focus session.
///
/// The crew session service reads this value at start and then clears it.
/// If it is null, the service uses the last saved crew (remote start).
/// A user change clears it.
final pendingCrewChoiceProvider = StateProvider<CrewChoice?>((ref) {
  ref.watch(socialUserIdProvider);
  return null;
});

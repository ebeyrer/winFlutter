import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/env.dart';
import '../../app/supabase.dart';
import 'social_models.dart';
import 'social_repository.dart';
import 'supabase_social_repository.dart';

/// The social repository.
///
/// Returns null in demo mode or if Supabase is not initialized.
final socialRepositoryProvider = Provider<SocialRepository?>((ref) {
  final env = ref.watch(envProvider);
  final supabase = ref.watch(supabaseProvider);

  if (env.demoMode) return null;
  if (!supabase.isInitialized) return null;

  return SupabaseSocialRepository(Supabase.instance.client);
});

/// My profile. Returns null if I have none or the repository is unavailable.
final myProfileProvider = FutureProvider<Profile?>((ref) async {
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return null;
  return repo.myProfile();
});

final friendEdgesProvider = FutureProvider<List<FriendEdge>>((ref) async {
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return const [];
  return repo.friendEdges();
});

/// The accepted friends. It derives from [friendEdgesProvider].
final acceptedFriendsProvider = FutureProvider<List<Profile>>((ref) async {
  final edges = await ref.watch(friendEdgesProvider.future);
  return [
    for (final e in edges)
      if (e.status == FriendStatus.accepted) e.other,
  ];
});

final alertsProvider = FutureProvider<List<QuitAlert>>((ref) async {
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return const [];
  return repo.alerts();
});

final alertProvider =
    FutureProvider.family<QuitAlert?, String>((ref, id) async {
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return null;
  return repo.alert(id);
});

final reactionsProvider =
    FutureProvider.family<List<Reaction>, String>((ref, alertId) async {
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return const [];
  return repo.reactions(alertId);
});

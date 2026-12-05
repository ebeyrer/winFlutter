import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/auth.dart';
import '../../app/env.dart';
import '../../app/supabase.dart';
import 'social_models.dart';
import 'social_repository.dart';
import 'supabase_social_repository.dart';

/// The id of the signed-in user, or null.
///
/// The social providers and the per-user local state watch this provider.
/// Thus a sign-in as a different user gives fresh data.
final socialUserIdProvider = Provider<String?>((ref) {
  return ref.watch(authStateProvider.select((a) => a.valueOrNull?.userId));
});

/// The social repository.
///
/// Returns null in demo mode or if Supabase is not initialized.
final socialRepositoryProvider = Provider<SocialRepository?>((ref) {
  final env = ref.watch(envProvider);
  final supabase = ref.watch(supabaseProvider);
  // A new user makes a new repository. Thus each provider that watches this
  // provider loads fresh data.
  ref.watch(socialUserIdProvider);

  if (env.demoMode) return null;
  if (!supabase.isInitialized) return null;

  return SupabaseSocialRepository(Supabase.instance.client);
});

/// My profile. Returns null if I have none or the repository is unavailable.
final myProfileProvider = FutureProvider<Profile?>((ref) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return null;
  return repo.myProfile();
});

final friendEdgesProvider = FutureProvider<List<FriendEdge>>((ref) async {
  ref.watch(socialUserIdProvider);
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

/// AutoDispose: the alerts screen loads fresh data each time it opens.
final alertsProvider =
    FutureProvider.autoDispose<List<QuitAlert>>((ref) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return const [];
  return repo.alerts();
});

/// AutoDispose: a push tap opens the alert with fresh data.
final alertProvider =
    FutureProvider.autoDispose.family<QuitAlert?, String>((ref, id) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return null;
  return repo.alert(id);
});

/// AutoDispose: a push tap shows a new reaction.
final reactionsProvider = FutureProvider.autoDispose
    .family<List<Reaction>, String>((ref, alertId) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return const [];
  return repo.reactions(alertId);
});

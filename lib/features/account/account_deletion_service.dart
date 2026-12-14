import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/env.dart';
import '../../app/supabase.dart';
import '../auth/apple_sign_in.dart';
import 'sign_out_service.dart';

/// One step of the account deletion.
typedef AccountDeletionStep = Future<void> Function();

/// Deletes the account of the signed-in user (Apple guideline 5.1.1(v)).
///
/// The steps, in this order:
/// 0. Delete the clown photos of the user from Storage. A failure here does
///    not stop the deletion: the RPC also deletes the photo rows.
/// 0b. If the user signed in with Apple, ask the `apple_siwa` Edge Function
///    to revoke the Apple token (Apple guideline 5.1.1(v)). The function
///    reads the refresh token, which only the service role can read. A
///    failure here does not stop the deletion. The function logs it.
/// 1. Call the RPC `public.delete_my_account()`. The server deletes all the
///    data of the user and the `auth.users` row.
/// 2. Sign out on this device.
/// 3. Clear the local data with [SignOutService.clearUserData] (the same
///    clear as sign-out), then clear all the secure storage.
///
/// If step 1 fails, [deleteAccount] throws and the steps 2 and 3 do not run.
/// If step 1 succeeds, a failure in step 2 or 3 does not throw, because the
/// account is already gone on the server.
class AccountDeletionService {
  /// Uses [client] for the RPC and the sign-out, and [signOutService] for
  /// the local clear.
  AccountDeletionService(SupabaseClient client, SignOutService signOutService)
      : this.withSteps(
          deletePhotos: () => deleteClownPhotos(client),
          revokeApple: isAppleLinkedUser(client.auth.currentUser)
              ? () => revokeAppleToken(client)
              : null,
          deleteRemote: () => client.rpc<void>('delete_my_account'),
          signOut: () => client.auth.signOut(scope: SignOutScope.local),
          clearLocalData: () => clearAllLocalData(signOutService),
        );

  /// Uses the given steps. Tests use this constructor.
  AccountDeletionService.withSteps({
    AccountDeletionStep? deletePhotos,
    AccountDeletionStep? revokeApple,
    required AccountDeletionStep deleteRemote,
    required AccountDeletionStep signOut,
    required AccountDeletionStep clearLocalData,
  })  : _deletePhotos = deletePhotos,
        _revokeApple = revokeApple,
        _deleteRemote = deleteRemote,
        _signOut = signOut,
        _clearLocalData = clearLocalData;

  final AccountDeletionStep? _deletePhotos;
  final AccountDeletionStep? _revokeApple;
  final AccountDeletionStep _deleteRemote;
  final AccountDeletionStep _signOut;
  final AccountDeletionStep _clearLocalData;

  /// Deletes the account. Throws if the server does not delete it.
  Future<void> deleteAccount() async {
    final deletePhotos = _deletePhotos;
    if (deletePhotos != null) {
      try {
        await deletePhotos();
      } catch (e) {
        debugPrint('Account deletion: photo delete failed: $e');
      }
    }

    // The revoke must come before the RPC. The RPC deletes the user, and
    // the stored Apple token goes with the user.
    final revokeApple = _revokeApple;
    if (revokeApple != null) {
      try {
        await revokeApple();
      } catch (e) {
        debugPrint('Account deletion: Apple token revoke failed: $e');
      }
    }

    await _deleteRemote();

    try {
      await _signOut();
    } catch (e) {
      debugPrint('Account deletion: local sign-out failed: $e');
    }

    try {
      await _clearLocalData();
    } catch (e) {
      debugPrint('Account deletion: local data clear failed: $e');
    }
  }
}

/// Deletes the files in the folder of the user in the `clown-photos` bucket.
///
/// SQL deletes only the rows of the files. The Storage API also deletes the
/// stored files.
Future<void> deleteClownPhotos(SupabaseClient client) async {
  final uid = client.auth.currentUser?.id;
  if (uid == null) return;
  final bucket = client.storage.from('clown-photos');
  // Delete in pages of 100 files until the folder is empty.
  for (var i = 0; i < 100; i++) {
    final files = await bucket.list(
      path: uid,
      searchOptions: const SearchOptions(limit: 100),
    );
    if (files.isEmpty) return;
    await bucket.remove([for (final f in files) '$uid/${f.name}']);
  }
}

/// Asks the `apple_siwa` Edge Function to revoke the Apple token of the
/// signed-in user.
///
/// The function returns 200 also when Apple refuses the revoke. It logs the
/// failure, because the account deletion must continue.
Future<void> revokeAppleToken(SupabaseClient client) async {
  await client.functions.invoke(
    kAppleSiwaFunction,
    body: const {'action': 'revoke'},
  );
}

/// The secure storage options of `linear_integration_controller.dart`.
///
/// On iOS and macOS, `deleteAll` deletes only the items of one keychain
/// account. Thus the clear step uses these options and the default options.
const FlutterSecureStorage _appSecureStorage = FlutterSecureStorage(
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
    accountName: 'com.winFlutter.credentials',
  ),
  aOptions: AndroidOptions(
    encryptedSharedPreferences: true,
    resetOnError: true,
  ),
  mOptions: MacOsOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
    accountName: 'com.winFlutter.credentials',
  ),
);

/// Clears all the local data of the app on this device.
///
/// With [signOutService], the clear of sign-out runs: the device settings
/// stay, and the user state in memory resets. With no service, all of
/// SharedPreferences is cleared.
Future<void> clearAllLocalData([SignOutService? signOutService]) async {
  if (signOutService != null) {
    // The account is gone: its queued crew ends cannot be sent.
    await signOutService.clearUserData(keepCrewOutbox: false);
  } else {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  }

  await const FlutterSecureStorage().deleteAll();
  await _appSecureStorage.deleteAll();
}

/// The account deletion service.
///
/// Returns null in demo mode or if Supabase is not initialized.
final accountDeletionServiceProvider = Provider<AccountDeletionService?>((ref) {
  final env = ref.watch(envProvider);
  final supabase = ref.watch(supabaseProvider);

  final signOutService = ref.watch(signOutServiceProvider);

  if (env.demoMode) return null;
  if (!supabase.isInitialized) return null;
  if (signOutService == null) return null;

  return AccountDeletionService(Supabase.instance.client, signOutService);
});

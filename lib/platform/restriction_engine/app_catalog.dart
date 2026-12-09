import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One app that the user can open from the launcher (Android only).
class InstalledApp {
  const InstalledApp({
    required this.id,
    required this.displayName,
    this.iconPng,
    this.alwaysAllowed = false,
  });

  /// The Android package name.
  final String id;
  final String displayName;
  final Uint8List? iconPng;

  /// True if a Focus session never blocks this app (for example the home
  /// screen, the phone app or a keyboard).
  final bool alwaysAllowed;
}

/// Lists the apps that the user can add to the allowed apps of a policy.
abstract class AppCatalog {
  Future<List<InstalledApp>> listLaunchableApps();
}

class MethodChannelAppCatalog implements AppCatalog {
  const MethodChannelAppCatalog();

  static const _channel = MethodChannel('win_flutter/restriction_engine');

  @override
  Future<List<InstalledApp>> listLaunchableApps() async {
    final raw = await _channel.invokeListMethod<Object?>('listLaunchableApps');
    return [
      for (final item in raw ?? const <Object?>[])
        if (item is Map)
          InstalledApp(
            id: (item['id'] as String?) ?? '',
            displayName: (item['displayName'] as String?) ??
                (item['id'] as String?) ??
                '',
            iconPng: item['iconPng'] as Uint8List?,
            alwaysAllowed: (item['alwaysAllowed'] as bool?) ?? false,
          ),
    ].where((a) => a.id.isNotEmpty).toList(growable: false);
  }
}

final appCatalogProvider =
    Provider<AppCatalog>((ref) => const MethodChannelAppCatalog());

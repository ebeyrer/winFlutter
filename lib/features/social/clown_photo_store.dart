import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// The photo store of the app. Tests override it with a temp folder.
final clownPhotoStoreProvider = Provider<ClownPhotoStore>((ref) {
  return ClownPhotoStore();
});

/// Keeps the clown photo of a focus session on the device until the app
/// uploads it to the crew.
///
/// The clown cam writes the photo before the session ends. The crew session
/// service reads it, uploads it, and then deletes it.
class ClownPhotoStore {
  ClownPhotoStore({Future<Directory> Function()? directory})
      : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;

  /// The photo format. The storage path uses the same extension.
  static const String extension = 'png';
  static const String contentType = 'image/png';

  /// The folder of the photos in the app support folder.
  static const String folderName = 'clown_photos';

  /// Returns the storage path of the photo in the `clown-photos` bucket.
  static String storagePath(String ownerId, String sessionId) =>
      '$ownerId/$sessionId.$extension';

  Future<File> _file(String sessionId) async {
    final dir = Directory('${(await _directory()).path}/$folderName');
    if (!await dir.exists()) await dir.create(recursive: true);
    final safe = sessionId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return File('${dir.path}/$safe.$extension');
  }

  Future<void> savePending(String sessionId, Uint8List bytes) async {
    final f = await _file(sessionId);
    await f.writeAsBytes(bytes, flush: true);
  }

  /// Returns the photo bytes, or null if no photo waits for [sessionId].
  Future<Uint8List?> pending(String sessionId) async {
    final f = await _file(sessionId);
    if (!await f.exists()) return null;
    return f.readAsBytes();
  }

  Future<void> clear(String sessionId) async {
    final f = await _file(sessionId);
    if (await f.exists()) await f.delete();
  }

  /// Deletes the photo folder and all the photos in it. Sign-out uses this.
  Future<void> deleteAll() async {
    final dir = Directory('${(await _directory()).path}/$folderName');
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}

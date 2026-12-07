import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Reads the email addresses from the contacts of the device.
abstract interface class ContactsReader {
  /// Asks for the contacts permission and returns the email addresses.
  ///
  /// Returns null if the user denies the permission.
  /// Returns an empty list if the device has no contact with an email.
  Future<List<String>?> readEmails();
}

/// True if this platform can read the contacts. Only iOS in this version.
///
/// Other platforms have no contacts usage text. On macOS, a contacts read
/// with no usage text stops the app.
bool get contactsSupported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Returns the emails in trimmed, lowercase form.
///
/// It drops empty strings and strings with no `@`. It removes duplicates.
List<String> normalizeEmails(Iterable<String> emails) {
  final seen = <String>{};
  for (final raw in emails) {
    final email = raw.trim().toLowerCase();
    if (email.isEmpty || !email.contains('@')) continue;
    seen.add(email);
  }
  return seen.toList();
}

/// The reader that uses the `flutter_contacts` plugin.
///
/// This is the only class that touches the plugin.
/// It reads email addresses only. It keeps no data.
class FlutterContactsReader implements ContactsReader {
  const FlutterContactsReader();

  @override
  Future<List<String>?> readEmails() async {
    // Do not touch the plugin off iOS.
    if (!contactsSupported) return null;
    try {
      final status = await FlutterContacts.permissions.request(
        PermissionType.read,
      );
      if (status != PermissionStatus.granted &&
          status != PermissionStatus.limited) {
        return null;
      }
      final contacts = await FlutterContacts.getAll(
        properties: {ContactProperty.email},
      );
      return normalizeEmails([
        for (final c in contacts)
          for (final e in c.emails) e.address,
      ]);
    } on MissingPluginException {
      // The platform does not support the plugin.
      return null;
    } on UnsupportedError {
      return null;
    }
  }
}

/// The contacts reader. Tests override it with a fake.
final contactsReaderProvider = Provider<ContactsReader>(
  (ref) => const FlutterContactsReader(),
);

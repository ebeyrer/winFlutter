import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/social/social_models.dart';

void main() {
  test('isValidUsername checks the format', () {
    expect(isValidUsername('evan_1'), isTrue);
    expect(isValidUsername('Ev'), isFalse);
    expect(isValidUsername('evan!'), isFalse);
    expect(isValidUsername('a' * 21), isFalse);
  });

  test('ReactionKey has wire, label and asset path', () {
    expect(ReactionKey.sadTrophy.wire, 'sad_trophy');
    expect(ReactionKey.sadTrophy.label, 'Sad trophy');
    expect(ReactionKey.sadTrophy.assetPath, 'assets/reactions/sad_trophy.png');
    expect(ReactionKey.fromWire('try_again'), ReactionKey.tryAgain);
  });

  test('AlertKind.fromWire maps the wire values', () {
    expect(AlertKind.fromWire('went_dark'), AlertKind.wentDark);
    expect(AlertKind.fromWire('early_exit'), AlertKind.earlyExit);
  });

  test('Profile label uses the username when no display name exists', () {
    const p = Profile(
      userId: 'u1',
      username: 'evan',
      displayName: null,
      discoverableByEmail: true,
    );
    expect(p.label, '@evan');
  });

  test('Profile.fromJson reads the columns', () {
    final p = Profile.fromJson({
      'user_id': 'u1',
      'username': 'evan',
      'display_name': 'Evan',
      'discoverable_by_email': false,
    });
    expect(p.label, 'Evan');
    expect(p.discoverableByEmail, isFalse);
  });
}

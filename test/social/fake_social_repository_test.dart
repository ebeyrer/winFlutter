import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/social/social_models.dart';

import 'fake_social_repository.dart';

const _evan = Profile(
  userId: 'u1',
  username: 'evan',
  displayName: null,
  discoverableByEmail: true,
);

void main() {
  test('block drops the edge and records the call', () async {
    final fake = FakeSocialRepository(
      edges: [
        const FriendEdge(
          id: 'f1',
          other: _evan,
          status: FriendStatus.accepted,
          incoming: false,
        ),
      ],
    );
    await fake.block('u1');
    expect(fake.calls, ['block:u1']);
    expect(await fake.friendEdges(), isEmpty);
  });

  test('react upserts the reaction of the caller', () async {
    final fake = FakeSocialRepository(me: _evan);
    await fake.react('a1', ReactionKey.clown);
    await fake.react('a1', ReactionKey.skull);
    final list = await fake.reactions('a1');
    expect(list.length, 1);
    expect(list.single.key, ReactionKey.skull);
    expect(fake.calls, ['react:a1:clown', 'react:a1:skull']);
  });

  test('offline makes each method throw SocketException', () async {
    final fake = FakeSocialRepository()..offline = true;
    expect(fake.heartbeat('s1'), throwsA(isA<SocketException>()));
    expect(fake.calls, isEmpty);
  });
}

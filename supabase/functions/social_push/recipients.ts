/// Pure helpers that choose the recipients and the devices of a social push.
/// They have no I/O. Thus Deno tests can check them.

export type BlockRow = { blocker_id: string; blocked_id: string };

export type DeviceRow = {
  id: string;
  user_id: string;
  push_token: string;
  /// R1: 'development', 'production' or null (unknown).
  apns_environment?: string | null;
  last_seen_at?: string | null;
  updated_at?: string | null;
  created_at?: string | null;
};

/// Returns the recipients that have no block with `otherId` in either direction.
/// Quit alert: `otherId` is the session owner. Reaction: `otherId` is the reactor.
export function withoutBlocked(
  recipientIds: string[],
  otherId: string,
  blocks: BlockRow[],
): string[] {
  return recipientIds.filter((id) =>
    !blocks.some((b) =>
      (b.blocker_id === otherId && b.blocked_id === id) ||
      (b.blocker_id === id && b.blocked_id === otherId)
    )
  );
}

export type FriendshipRow = { requester_id: string; addressee_id: string; status: string };

/// Returns the accepted friends of `userId`, with no duplicates.
/// Lost-day alert: `userId` is the alert owner.
export function acceptedFriendIds(userId: string, rows: FriendshipRow[]): string[] {
  const ids = new Set<string>();
  for (const r of rows) {
    if (r.status !== "accepted") continue;
    if (r.requester_id === userId && r.addressee_id !== userId) ids.add(r.addressee_id);
    else if (r.addressee_id === userId && r.requester_id !== userId) ids.add(r.requester_id);
  }
  return [...ids];
}

function seenAt(d: DeviceRow): number {
  const raw = d.last_seen_at ?? d.updated_at ?? d.created_at ?? null;
  const t = raw ? Date.parse(raw) : NaN;
  return Number.isNaN(t) ? 0 : t;
}

/// A sign-out does not delete the device row. Thus one push token can have
/// rows for more than one user. The token belongs to the user of its newest row.
///
/// `recipientDevices` are the device rows of the recipients.
/// `tokenRows` are all rows (of all users) with the same tokens.
/// Returns the recipient devices whose token has no newer row of a different
/// user, with one device for each token.
export function currentDevices(
  recipientDevices: DeviceRow[],
  tokenRows: DeviceRow[],
): DeviceRow[] {
  const result: DeviceRow[] = [];
  const tokens = new Set<string>();
  for (const d of recipientDevices) {
    if (tokens.has(d.push_token)) continue;
    const mine = seenAt(d);
    const newerOther = tokenRows.some((r) =>
      r.push_token === d.push_token && r.user_id !== d.user_id && seenAt(r) > mine
    );
    if (newerOther) continue;
    tokens.add(d.push_token);
    result.push(d);
  }
  return result;
}

/// R14 level 3: the crew plus all accepted friends of the owner, with no
/// duplicates and no owner. Levels 1 and 2 go to the crew only.
export function escalationRecipients(
  level: number,
  ownerId: string,
  crewIds: string[],
  friendIds: string[],
): string[] {
  const ids = new Set<string>(crewIds);
  if (level >= 3) { for (const f of friendIds) ids.add(f); }
  ids.delete(ownerId);
  return [...ids];
}

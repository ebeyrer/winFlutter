/// Pure copy logic for the social push messages.
/// This file has no network or database code. Deno tests cover it.

export type ReactionKey =
  | "clown"
  | "sad_trophy"
  | "weak"
  | "facepalm"
  | "snail"
  | "yawn"
  | "skull"
  | "try_again";

export const REACTION_LABELS: Record<ReactionKey, string> = {
  clown: "Clown",
  sad_trophy: "Sad trophy",
  weak: "Weak",
  facepalm: "Facepalm",
  snail: "Snail",
  yawn: "Yawn",
  skull: "Skull",
  try_again: "Try again",
};

export type AlertKind = "early_exit" | "went_dark" | "lost_day" | "interrupted";

export type ExitKind = "talk_down" | "emergency";

export type MessageInput =
  | { type: "friend_request"; actorName: string }
  | { type: "friend_accepted"; actorName: string }
  | {
    type: "crew_started";
    actorName: string;
    minutes: number;
    /// Set for the referee of a pending stake (R22).
    stake?: { amountCents: number; charity: string } | null;
  }
  | {
    type: "quit_alert";
    actorName: string;
    kind: AlertKind;
    minutes?: number;
    taskTitle?: string | null;
    /// early_exit only: true when the alert has a clown photo.
    hasPhoto?: boolean;
    /// early_exit only: R14 escalation level (1 to 3).
    escalationLevel?: number;
    /// early_exit only: the real number of quits in the last 7 days, this
    /// one included (not capped). Wins over the level in the copy.
    quitCount?: number;
    /// lost_day only.
    mustWinsDone?: number;
    mustWinsTotal?: number;
  }
  | { type: "photo_added"; actorName: string }
  | {
    type: "reaction";
    actorName: string;
    reactionKey: ReactionKey;
    /// The kind of the alert that got the reaction.
    alertKind?: AlertKind;
    /// All reactions to the alert, oldest first (the collapsed push). With
    /// two or more reactors the copy names them all.
    reactors?: Array<{ name: string; reactionKey: ReactionKey }>;
  }
  | {
    type: "exit_request";
    actorName: string;
    kind: ExitKind;
    minutesLeft: number;
  }
  | {
    /// The follow-up of an exit_request when it is no longer pending.
    type: "exit_closed";
    actorName: string;
    status: string;
  }
  | {
    type: "exit_response";
    actorName: string;
    kind: ExitKind;
    response: "stay" | "release";
  }
  | { type: "stake_owed"; actorName: string; amountCents: number; charity: string }
  /// R22: the referee said no or did not answer. actorName is the referee.
  | { type: "stake_off"; actorName: string; status: "declined" | "expired" };

function taskSuffix(taskTitle?: string | null): string {
  const task = (taskTitle ?? "").trim();
  return task.length > 0 ? ` Task: ${task}.` : "";
}

/// "1st", "2nd", "3rd", "4th", "11th", "21st"...
export function ordinal(n: number): string {
  const mod100 = n % 100;
  if (mod100 >= 11 && mod100 <= 13) return `${n}th`;
  switch (n % 10) {
    case 1:
      return `${n}st`;
    case 2:
      return `${n}nd`;
    case 3:
      return `${n}rd`;
    default:
      return `${n}th`;
  }
}

/// R14 copy: from the 2nd quit, name the count of quits this week.
/// quitCount is the real count (4th, 5th...). Without it, the level (max 3)
/// is used.
export function escalationSuffix(
  level: number | null | undefined,
  quitCount?: number | null,
): string {
  const n = typeof quitCount === "number" && quitCount >= 1
    ? Math.floor(quitCount)
    : Math.min(3, level ?? 1);
  return n >= 2 ? ` ${ordinal(n)} quit this week.` : "";
}

/// "Sam", "Sam and Alex", "Sam, Alex and Kim", "Sam, Alex and 2 others".
export function joinNames(names: string[]): string {
  if (names.length <= 1) return names[0] ?? "";
  if (names.length === 2) return `${names[0]} and ${names[1]}`;
  if (names.length === 3) return `${names[0]}, ${names[1]} and ${names[2]}`;
  return `${names[0]}, ${names[1]} and ${names.length - 2} others`;
}

/// 1000 -> "$10", 1050 -> "$10.50".
export function formatUsd(cents: number): string {
  const whole = Math.floor(cents / 100);
  const rest = cents % 100;
  return rest === 0 ? `$${whole}` : `$${whole}.${String(rest).padStart(2, "0")}`;
}

function unit(n: number): string {
  return `${n} min`;
}

export function buildMessage(input: MessageInput): string {
  const name = input.actorName;
  switch (input.type) {
    case "friend_request":
      return `${name} wants to be your accountability friend.`;
    case "friend_accepted":
      return `${name} accepted. You are crew now.`;
    case "crew_started":
      // R21: an invite, not a summons.
      if (input.stake) {
        return `${name} wants you on a ${input.minutes}-min session, and as referee for ${
          formatUsd(input.stake.amountCents)
        } to ${input.stake.charity}.`;
      }
      return `${name} wants you on a ${input.minutes}-min session.`;
    case "photo_added":
      return `${name} added a clown photo to the quit. See it.`;
    case "reaction": {
      const label = REACTION_LABELS[input.reactionKey];
      if (!label) throw new Error("unknown_reaction_key");
      const what = input.alertKind === "lost_day" ? "your lost day" : "your quit";
      const reactors = input.reactors ?? [];
      const names = [...new Set(reactors.map((r) => r.name))];
      if (names.length >= 2) {
        const labels = [...new Set(reactors.map((r) => REACTION_LABELS[r.reactionKey]))]
          .filter((l) => typeof l === "string");
        return `${joinNames(names)} reacted to ${what}: ${labels.join(", ")}`;
      }
      return `${name} reacted to ${what}: ${label}`;
    }
    case "exit_request": {
      // The free-text reason of an emergency is private. It never goes on
      // the lock screen; the app shows it to the crew.
      if (input.kind === "emergency") {
        return `${name} asks to leave focus for an emergency. Let them go?`;
      }
      return `${name} wants to quit focus with ${unit(input.minutesLeft)} left. Stay or let go?`;
    }
    case "exit_closed": {
      if (input.status === "withdrawn") return `${name} withdrew the exit request. Nothing to answer.`;
      if (input.status === "expired") return `${name}'s exit request expired. Nothing to answer.`;
      return `${name}'s exit request is settled. Nothing to answer.`;
    }
    case "exit_response": {
      if (input.response === "stay") return `${name} says: stay. You can finish this.`;
      if (input.kind === "emergency") return `${name} excused you. Go take care of it.`;
      return `${name} says: let go.`;
    }
    case "stake_owed":
      return `${name} quit early and owes ${
        formatUsd(input.amountCents)
      } to ${input.charity}. You are the referee.`;
    case "stake_off":
      return input.status === "declined"
        ? `No stake this time: ${name} said no.`
        : `No stake this time: ${name} did not answer.`;
    case "quit_alert": {
      const n = input.minutes ?? 0;
      if (input.kind === "early_exit") {
        const photo = input.hasPhoto ? " See the clown photo." : "";
        return `${name} quit focus ${n} min early.${
          escalationSuffix(input.escalationLevel, input.quitCount)
        }${
          taskSuffix(input.taskTitle)
        }${photo}`;
      }
      if (input.kind === "went_dark") {
        return `${name} never checked in from focus.${taskSuffix(input.taskTitle)}`;
      }
      if (input.kind === "lost_day") {
        const done = input.mustWinsDone ?? 0;
        const total = input.mustWinsTotal ?? 0;
        const noun = total === 1 ? "Must-Win" : "Must-Wins";
        return `${name} lost the day: ${done} of ${total} ${noun} done.`;
      }
      // interrupted alerts are feed only (R15). They never get a push.
      throw new Error("unknown_alert_kind");
    }
  }
}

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

export type MessageInput = {
  type: "friend_request" | "quit_alert" | "reaction";
  actorName: string;
  kind?: AlertKind;
  minutes?: number;
  taskTitle?: string | null;
  /// early_exit only: true when the alert has a clown photo.
  hasPhoto?: boolean;
  /// lost_day only.
  mustWinsDone?: number;
  mustWinsTotal?: number;
  reactionKey?: ReactionKey;
  /// reaction only: the kind of the alert that got the reaction.
  alertKind?: AlertKind;
};

export type AlertKind = "early_exit" | "went_dark" | "lost_day";

function taskSuffix(taskTitle?: string | null): string {
  const task = (taskTitle ?? "").trim();
  return task.length > 0 ? ` Task: ${task}.` : "";
}

export function buildMessage(input: MessageInput): string {
  const name = input.actorName;
  switch (input.type) {
    case "friend_request":
      return `${name} wants to be your accountability friend.`;
    case "reaction": {
      const label = input.reactionKey ? REACTION_LABELS[input.reactionKey] : undefined;
      if (!label) throw new Error("unknown_reaction_key");
      if (input.alertKind === "lost_day") {
        return `${name} reacted to your lost day: ${label}`;
      }
      return `${name} reacted to your quit: ${label}`;
    }
    case "quit_alert": {
      const n = input.minutes ?? 0;
      if (input.kind === "early_exit") {
        const photo = input.hasPhoto ? " See the clown photo." : "";
        return `${name} quit focus ${n} min early.${taskSuffix(input.taskTitle)}${photo}`;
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
      throw new Error("unknown_alert_kind");
    }
  }
}

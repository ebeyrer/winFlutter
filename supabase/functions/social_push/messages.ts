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
  kind?: "early_exit" | "went_dark";
  minutes?: number;
  taskTitle?: string | null;
  reactionKey?: ReactionKey;
};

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
      return `${name} reacted to your quit: ${label}`;
    }
    case "quit_alert": {
      const n = input.minutes ?? 0;
      if (input.kind === "early_exit") {
        return `${name} quit focus ${n} min early.${taskSuffix(input.taskTitle)}`;
      }
      if (input.kind === "went_dark") {
        return `${name} went dark ${n} min into focus.${taskSuffix(input.taskTitle)}`;
      }
      throw new Error("unknown_alert_kind");
    }
  }
}

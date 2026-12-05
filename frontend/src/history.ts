export type RunState =
  | "pending"
  | "checking"
  | "generating"
  | "complete"
  | "stopped"
  | "failed";
export type Turn = {
  id: string;
  prompt: string;
  reply: string;
  state: RunState;
  stage: number;
};
export type Conversation = { id: string; title: string; turns: Turn[] };

const key = (identity: string) =>
  `agent-guard:history:v1:${encodeURIComponent(identity)}`;
const states: RunState[] = [
  "pending",
  "checking",
  "generating",
  "complete",
  "stopped",
  "failed",
];
export function loadHistory(identity: string): Conversation[] {
  const raw = localStorage.getItem(key(identity));
  if (!raw) return [];
  const data: unknown = JSON.parse(raw);
  if (
    !Array.isArray(data) ||
    !data.every(
      (conversation) =>
        conversation &&
        typeof conversation.id === "string" &&
        typeof conversation.title === "string" &&
        Array.isArray(conversation.turns) &&
        conversation.turns.every(
          (turn: Turn) =>
            turn &&
            typeof turn.id === "string" &&
            typeof turn.prompt === "string" &&
            typeof turn.reply === "string" &&
            states.includes(turn.state) &&
            Number.isInteger(turn.stage) &&
            turn.stage >= 0 &&
            turn.stage <= 3,
        ),
    )
  ) {
    throw new Error("Invalid saved history");
  }
  return data.map((conversation: Conversation) => ({
    ...conversation,
    turns: conversation.turns.map((turn) => ({
      ...turn,
      state: ["pending", "checking", "generating"].includes(turn.state)
        ? "stopped"
        : turn.state,
    })),
  }));
}
export function saveHistory(identity: string, conversations: Conversation[]) {
  localStorage.setItem(key(identity), JSON.stringify(conversations));
}

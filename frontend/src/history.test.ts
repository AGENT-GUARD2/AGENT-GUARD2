import { beforeEach, expect, it } from "vitest";
import { loadHistory, saveHistory, type Conversation } from "./history";
const history: Conversation[] = [
  {
    id: "c1",
    title: "Hello",
    turns: [
      { id: "t1", prompt: "Hello", reply: "Hi", state: "generating", stage: 3 },
    ],
  },
];
beforeEach(() => localStorage.clear());
it("persists per account and marks interrupted work stopped on reload", () => {
  saveHistory("alice", history);
  expect(loadHistory("bob")).toEqual([]);
  expect(loadHistory("alice")[0].turns[0]).toMatchObject({
    reply: "Hi",
    state: "stopped",
    stage: 3,
  });
});
it("rejects corrupt saved data without replacing it", () => {
  localStorage.setItem("agent-guard:history:v1:alice", "not json");
  expect(() => loadHistory("alice")).toThrow();
  expect(localStorage.getItem("agent-guard:history:v1:alice")).toBe("not json");
});

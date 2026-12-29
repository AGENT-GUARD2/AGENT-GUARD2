import { describe, expect, it } from "vitest";
import {
  activity,
  activityLabel,
  currentActivity,
  updateActivity,
  type Activity,
} from "./activity";

const base: Activity = {
  id: "a1",
  kind: "model",
  state: "running",
  agent: "research",
  elapsedMs: 0,
};
describe("activity lifecycle", () => {
  it("keeps chronological starts, matches completions, and validates nesting", () => {
    const child: Activity = {
      ...base,
      id: "a2",
      kind: "tool",
      parentId: "a1",
      tool: "read_document",
    };
    let entries = updateActivity([], base);
    entries = updateActivity(entries, child);
    expect(currentActivity(entries)).toBe("Calling document reader");
    entries = updateActivity(entries, {
      ...child,
      state: "denied",
      elapsedMs: 21,
    });
    expect(entries.map((item) => item.id)).toEqual(["a1", "a2"]);
    expect(currentActivity(entries)).toBe("Research agent thinking");
    expect(() => updateActivity(entries, child)).toThrow();
    expect(() =>
      updateActivity(entries, {
        ...base,
        state: "succeeded",
        agent: "analysis",
      }),
    ).toThrow();
    expect(() => updateActivity([], { ...child, id: "a3" })).toThrow();
    expect(() => updateActivity([], { ...base, parentId: "a1" })).toThrow();
    expect(() => updateActivity([], { ...base, state: "succeeded" })).toThrow();
  });
  it.each([
    null,
    [],
    { ...base, prompt: "private" },
    { ...base, parentId: 1 },
    { ...base, tool: "unknown" },
    { ...base, elapsedMs: 1.5 },
  ])("rejects unsafe metadata", (value) => {
    expect(() => activity(value)).toThrow();
  });
  it("uses local labels only and gives a neutral initial state", () => {
    expect(currentActivity(undefined)).toBe("Waiting for activity");
    expect(activityLabel({ ...base, agent: "analysis" })).toBe(
      "Analysis agent thinking",
    );
    expect(activityLabel({ ...base, agent: "orchestrator" })).toBe(
      "Orchestrator thinking",
    );
    expect(activityLabel({ ...base, kind: "safety_output" })).toBe(
      "Checking answer safety",
    );
  });
});

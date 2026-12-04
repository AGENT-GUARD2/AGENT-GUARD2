import { setTimeout } from "node:timers/promises";

export async function* reply() {
  const text =
    "Demo response: This is a demonstration of the AGENT-GUARD chat interface. The agent is not connected yet. Your conversation stays in this browser tab and is not saved.";
  for (const word of text.split(" ")) {
    yield `${word} `;
    await setTimeout(35);
  }
}

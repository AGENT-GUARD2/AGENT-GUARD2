import { setTimeout } from "node:timers/promises";

export async function* reply() {
  const text =
    "This is a simulated response. The agent is not connected yet. Conversation history is saved in this browser and is not synced.";
  for (const word of text.split(" ")) {
    yield `${word} `;
    await setTimeout(35);
  }
}

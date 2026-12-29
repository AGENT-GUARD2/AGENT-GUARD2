import React from "react";
import { createRoot } from "react-dom/client";
import { App } from "../src/App";
import "../src/style.css";
import type { Auth } from "../src/auth";
const originalFetch = window.fetch;
const history: { id: string; title: string; turns: { id: string }[] }[] = [];
window.fetch = async (input, init) => {
  if (input === "/api/v1/me") return Response.json({ id: "local-preview" });
  if (input === "/api/v1/chat/history") {
    if (init?.method === "POST") {
      const data = JSON.parse(String(init.body));
      const entry = history.find(
        (item) => item.id === (data.conversation?.id ?? data.id),
      );
      if (data.action === "save") {
        const conversation = entry ?? { ...data.conversation, turns: [] };
        if (!entry) history.unshift(conversation);
        const index = conversation.turns.findIndex(
          (turn: { id: string }) => turn.id === data.turn.id,
        );
        if (index < 0) conversation.turns.push(data.turn);
        else conversation.turns[index] = data.turn;
      } else if (data.action === "rename" && entry) entry.title = data.title;
      else if (data.action === "delete" && entry)
        history.splice(history.indexOf(entry), 1);
      return Response.json({ ok: true });
    }
    return Response.json(history);
  }
  if (input === "/api/v1/chat/messages/stream") {
    const encoder = new TextEncoder();
    const text =
      "This is a simulated response. Activity events in this local preview are simulated.";
    const simulated = [
      {
        id: "a1",
        kind: "model",
        state: "running",
        agent: "orchestrator",
        elapsedMs: 0,
      },
      {
        id: "a1",
        kind: "model",
        state: "succeeded",
        agent: "orchestrator",
        elapsedMs: 600,
      },
      { id: "a2", kind: "safety_output", state: "running", elapsedMs: 0 },
      { id: "a2", kind: "safety_output", state: "succeeded", elapsedMs: 600 },
    ];
    let index = 0,
      offset = 0;
    return new Response(
      new ReadableStream({
        async pull(controller) {
          if (init?.signal?.aborted) {
            controller.close();
            return;
          }
          if (index < simulated.length) {
            await new Promise((resolve) => setTimeout(resolve, 600));
            controller.enqueue(
              encoder.encode(
                `event: status\ndata: ${JSON.stringify(simulated[index++])}\n\n`,
              ),
            );
          } else if (offset < text.length) {
            controller.enqueue(
              encoder.encode(
                `event: delta\ndata: ${JSON.stringify({ text: text.slice(offset, (offset += 24)) })}\n\n`,
              ),
            );
          } else {
            controller.enqueue(encoder.encode("event: done\ndata: {}\n\n"));
            controller.close();
          }
        },
      }),
      { headers: { "Content-Type": "text/event-stream" } },
    );
  }
  return originalFetch(input, init);
};
let signedIn =
  new URLSearchParams(window.location.search).get("view") === "chat";
const auth = {
  token: async () => {
    if (!signedIn) throw new Error("Signed out");
    return "local-preview";
  },
  login: async () => {
    signedIn = true;
    return "ready";
  },
  reset: async () => {},
  confirmReset: async () => {},
  replacePassword: async () => {
    signedIn = true;
  },
  logout: () => {
    signedIn = false;
  },
} as unknown as Auth;
const rootElement = document.getElementById("root");
if (!rootElement) throw new Error("Workspace root missing");
createRoot(rootElement).render(<App auth={auth} />);

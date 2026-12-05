import React from "react";
import { createRoot } from "react-dom/client";
import { App } from "../src/App";
import "../src/style.css";
import type { Auth } from "../src/auth";
const originalFetch = window.fetch;
window.fetch = async (input, init) => {
  if (input === "/api/v1/me") return Response.json({ id: "local-preview" });
  if (input === "/api/v1/chat/messages/stream") {
    const encoder = new TextEncoder();
    const text =
      "This is a simulated response. The agent and monitoring stages are not connected yet.";
    let index = 0;
    return new Response(
      new ReadableStream({
        async pull(controller) {
          if (init?.signal?.aborted) {
            controller.close();
            return;
          }
          if (index >= text.length) {
            controller.enqueue(
              encoder.encode('event: done\ndata: {"demo":true}\n\n'),
            );
            controller.close();
            return;
          }
          await new Promise((resolve) => setTimeout(resolve, 35));
          controller.enqueue(
            encoder.encode(
              `event: delta\ndata: ${JSON.stringify({ text: text.slice(index, (index += 4)) })}\n\n`,
            ),
          );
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
createRoot(document.getElementById("root")!).render(<App auth={auth} />);

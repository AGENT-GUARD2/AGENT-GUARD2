import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { reply } from "./reply.mjs";

export function validate(event) {
  if (!event.requestContext?.authorizer?.claims?.sub)
    return [401, "Authentication required"];
  try {
    if (
      event.isBase64Encoded ||
      typeof event.body !== "string" ||
      event.body.length > 64000
    )
      return [400, "Invalid message"];
    const body = JSON.parse(event.body);
    if (
      typeof body?.message !== "string" ||
      !body.message.trim() ||
      Array.from(body.message).length > 4000
    )
      return [400, "Message must contain 1–4,000 characters"];
  } catch {
    return [400, "Invalid message"];
  }
  return [200, null];
}

export async function serve(event, raw, wrap, generate = reply) {
  const [statusCode, error] = validate(event);
  const stream = wrap(raw, {
    statusCode,
    headers: {
      "Content-Type":
        statusCode === 200
          ? "text/event-stream; charset=utf-8"
          : "application/json",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
    },
  });
  if (error) {
    stream.end(JSON.stringify({ error }));
    return;
  }
  const frame = (name, data) =>
    `event: ${name}\ndata: ${JSON.stringify(data)}\n\n`;
  async function* events() {
    try {
      for await (const text of generate()) yield frame("delta", { text });
      yield frame("done", { demo: true });
    } catch {
      yield frame("error", {
        message: "Response interrupted. Please try again.",
      });
    }
  }
  // Pipeline handles backpressure and closes both ends when the client disconnects.
  await pipeline(Readable.from(events()), stream).catch(() => {});
}

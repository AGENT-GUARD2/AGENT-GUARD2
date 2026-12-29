import { activity, updateActivity, type Activity } from "./activity";

export class RateLimited extends Error {}

export async function readEvents(
  body: ReadableStream<Uint8Array>,
  delta: (text: string) => void,
  status?: (value: Activity) => void,
) {
  const reader = body.getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  const encoder = new TextEncoder();
  let entries: Activity[] = [];
  let answerBytes = 0,
    frames = 0;
  let buffer = "",
    done = false;
  const consume = () => {
    let end: number;
    while ((end = buffer.indexOf("\n\n")) !== -1) {
      if (end > 16384 || ++frames > 10000)
        throw new Error("Invalid response. Please try again.");
      const frame = buffer.slice(0, end);
      if (encoder.encode(frame).length + 2 > 16384)
        throw new Error("Invalid response. Please try again.");
      buffer = buffer.slice(end + 2);
      const lines = frame.split("\n");
      const name = lines
        .find((line) => line.startsWith("event:"))
        ?.slice(6)
        .trim();
      const value = lines
        .filter((line) => line.startsWith("data:"))
        .map((line) => line.slice(5).trimStart())
        .join("\n");
      if (!value) continue;
      const data = JSON.parse(value);
      if (name === "error" && data?.code === "rate_limited")
        throw new RateLimited();
      if (name === "error")
        throw new Error("Response interrupted. Please try again.");
      if (name === "done") {
        if (
          !data ||
          typeof data !== "object" ||
          Array.isArray(data) ||
          Object.keys(data).length ||
          !answerBytes
        )
          throw new Error("Invalid response. Please try again.");
        done = true;
        return;
      }
      if (name === "status") {
        const value = activity(data);
        entries = updateActivity(entries, value);
        status?.(value);
      } else if (
        name === "delta" &&
        typeof data?.text === "string" &&
        data.text.length > 0 &&
        Object.keys(data).length === 1 &&
        !/[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(^|[^\uD800-\uDBFF])[\uDC00-\uDFFF]/.test(
          data.text,
        )
      ) {
        answerBytes += encoder.encode(data.text).length;
        if (answerBytes > 200 * 1024)
          throw new Error("Invalid response. Please try again.");
        delta(data.text);
      } else throw new Error("Invalid response. Please try again.");
    }
  };
  try {
    while (!done) {
      const chunk = await reader.read();
      buffer += decoder.decode(chunk.value, { stream: !chunk.done });
      // Normalize after decoding so a CR/LF split across network chunks stays intact.
      buffer = buffer.replace(/\r\n/g, "\n");
      consume();
      if (buffer.length > 16384)
        throw new Error("Invalid response. Please try again.");
      if (chunk.done) break;
    }
    if (!done) throw new Error("Response interrupted. Please try again.");
  } finally {
    await reader.cancel().catch(() => {});
    reader.releaseLock();
  }
}

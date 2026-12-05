import test from "node:test";
import assert from "node:assert/strict";
import { Writable } from "node:stream";
import { serve, validate } from "./service.mjs";
import { reply } from "./reply.mjs";
const event = (body) => ({
  body: JSON.stringify(body),
  requestContext: { authorizer: { claims: { sub: "user" } } },
});

test("rejects unauthorized and malformed input before streaming", () => {
  assert.equal(validate({})[0], 401);
  for (const body of [
    null,
    {},
    { message: 1 },
    { message: "" },
    { message: "  " },
    { message: "a".repeat(4001) },
  ])
    assert.equal(validate(event(body))[0], 400);
  assert.equal(validate({ ...event({}), body: "{" })[0], 400);
  assert.equal(
    validate({ ...event({ message: "ok" }), isBase64Encoded: true })[0],
    400,
  );
  assert.equal(validate(event({ message: "😀".repeat(4000) }))[0], 200);
});
async function run(input, generate) {
  let output = "",
    metadata;
  const stream = new Writable({
    write(chunk, _, cb) {
      output += chunk.toString();
      cb();
    },
  });
  await serve(
    input,
    stream,
    (raw, meta) => {
      metadata = meta;
      return raw;
    },
    generate,
  );
  return { output, metadata };
}
test("streams deltas then done", async () => {
  const result = await run(event({ message: "hello" }), async function* () {
    yield "one";
    yield "two";
  });
  assert.equal(result.metadata.statusCode, 200);
  assert.match(result.output, /event: delta\ndata: {"text":"one"}/);
  assert.match(result.output, /event: done/);
});
test("errors are sanitized and rejected requests never call reply", async () => {
  const result = await run(event({ message: "ok" }), async function* () {
    throw new Error("private");
  });
  assert.match(result.output, /event: error/);
  assert.doesNotMatch(result.output, /private/);
  const rejected = await run({}, () => {
    throw new Error("must not run");
  });
  assert.equal(rejected.metadata.statusCode, 401);
});
test("demo service is deterministic and clearly labeled", async () => {
  let text = "";
  for await (const delta of reply()) text += delta;
  assert.match(text, /^This is a simulated response\./);
});

test("native handler wraps metadata and logs only operational fields", async () => {
  let metadata;
  globalThis.awslambda = {
    streamifyResponse: (handler) => handler,
    HttpResponseStream: {
      from(raw, meta) {
        metadata = meta;
        return raw;
      },
    },
  };
  const { handler } = await import("./handler.mjs");
  const messages = [];
  const original = console.info;
  console.info = (message) => messages.push(JSON.parse(message));
  try {
    const stream = new Writable({
      write(_chunk, _encoding, callback) {
        callback();
      },
    });
    await handler({}, stream, { awsRequestId: "request" });
    assert.equal(metadata.statusCode, 401);
    assert.deepEqual(Object.keys(messages[0]).sort(), [
      "durationMs",
      "requestId",
      "service",
    ]);
  } finally {
    console.info = original;
    delete globalThis.awslambda;
  }
});

test("disconnect under backpressure closes the generator promptly", async () => {
  let closed = false;
  const stream = new Writable({
    highWaterMark: 1,
    write(_chunk, _encoding, _callback) {
      this.destroy();
    },
  });
  await serve(
    event({ message: "hello" }),
    stream,
    (raw) => raw,
    async function* () {
      try {
        for (let index = 0; index < 10; index++) yield "chunk";
      } finally {
        closed = true;
      }
    },
  );
  assert.equal(stream.destroyed, true);
  assert.equal(closed, true);
});

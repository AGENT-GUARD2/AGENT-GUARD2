// Verify AWS request scopes, atomic guards and secret-free worker errors without network calls.
const test = require("node:test");
const assert = require("node:assert/strict");
const { createIO } = require("../src/aws.js");
const { DATASET_HASH } = require("../src/campaign.js");

const env = {
  AWS_REGION: "eu-west-3",
  JUDGE_REGION: "eu-west-3",
  CAMPAIGN_TABLE: "campaigns",
  CAPTURE_BUCKET: "private-captures",
  CAPTURE_KEY: "key-arn",
  RUNTIME_ID: "runtime-id",
  RUNTIME_ARN:
    "arn:aws:bedrock-agentcore:eu-west-3:000000000000:runtime/runtime-id",
  RUNTIME_ENDPOINT: "live",
  RUNTIME_VERSION: "3",
  CONFIG_APPLICATION: "app",
  CONFIG_ENVIRONMENT: "env",
  CONFIG_DEPLOYMENT: "4",
  CONFIG_SHA256: "config-hash",
  IMAGE_SHA256: "image-hash",
  CREDENTIALS_PATH: "/playground/e2e",
  CLIENT_ID: "client",
  USER_POOL_ID: "eu-west-3_pool",
};
const state = {
  campaign_id: "pilot-001",
  phase: "baseline",
  execution_id: "execution",
};

function fixture() {
  const calls = [];
  const responses = {
    db: {},
    s3: {},
    ssm: {},
    config: { Items: [{ DeploymentNumber: 4, State: "COMPLETE" }] },
    control: { status: "READY", liveVersion: "3", targetVersion: "3" },
    judge: { evaluationResults: [{ value: 1 }] },
  };
  const clients = Object.fromEntries(
    Object.keys(responses).map((name) => [
      name,
      {
        async send(command) {
          calls.push({
            name,
            type: command.constructor.name,
            input: command.input,
          });
          return responses[name];
        },
      },
    ]),
  );
  return { calls, responses, clients, io: createIO(env, clients) };
}

// Every phase records a ready endpoint and the completed configuration deployed with its worker.
test("snapshot rejects stale, changing and incomplete deployments", async () => {
  const { io, responses } = fixture();
  assert.equal((await io.snapshot()).runtime_version, "3");
  for (const endpoint of [
    { status: "UPDATING", liveVersion: "3" },
    { status: "READY", liveVersion: "2" },
    { status: "READY", liveVersion: "3", targetVersion: "4" },
  ]) {
    responses.control = endpoint;
    await assert.rejects(io.snapshot(), /reviewed version/);
  }
  responses.control = { status: "READY", liveVersion: "3" };
  for (const Items of [
    [],
    [{ DeploymentNumber: 4, State: "DEPLOYING" }],
    [{ DeploymentNumber: 5, State: "COMPLETE" }],
  ]) {
    responses.config = { Items };
    await assert.rejects(io.snapshot(), /reviewed version/);
  }
});

// Conditional creation prevents campaign reuse from resetting a previously reserved budget.
test("ledger creation and strongly consistent reads preserve ownership and expiry", async () => {
  const { io, calls, responses } = fixture();
  await io.create("pilot-001", {
    dataset: DATASET_HASH,
    spent: 100,
    phase: "baseline",
    owner: "execution",
    snapshot: { version: 3 },
  });
  assert.equal(calls[0].input.ConditionExpression, "attribute_not_exists(id)");
  responses.db = { Item: calls[0].input.Item };
  assert.equal((await io.read("pilot-001")).spent, 100);
  assert.equal(calls.at(-1).input.ConsistentRead, true);
  assert.equal((await io.owned(state)).phase, "baseline");
  await assert.rejects(io.owned({ ...state, execution_id: "other" }), /owned/);
  await assert.rejects(io.owned({ ...state, phase: "candidate" }), /owned/);
  responses.db.Item.dataset.S = "different";
  await assert.rejects(io.owned(state), /owned/);
  responses.db.Item.expires.N = "1";
  await assert.rejects(io.read("pilot-001"), /unavailable/);
  responses.db = {};
  await assert.rejects(io.read("pilot-001"), /unavailable/);
});

// Reservation and claim are one atomic operation, with no reset or refund operation.
test("paid claims couple phase ownership, deduplication and remaining budget", async () => {
  const { io, calls } = fixture();
  await io.claim(state, "invoke-0", 60);
  const request = calls[0].input;
  assert.match(request.UpdateExpression, /ADD spent :cost/);
  assert.match(
    request.ConditionExpression,
    /attribute_not_exists\(claims.#step\)/,
  );
  assert.match(request.ConditionExpression, /#owner = :owner/);
  assert.match(request.ConditionExpression, /dataset = :dataset/);
  assert.equal(request.ExpressionAttributeValues[":remaining"].N, "940");
  assert.equal(request.ExpressionAttributeNames["#step"], "baseline-invoke-0");
  await io.advance(state, "baseline", "baseline_complete", {});
  assert.match(calls[1].input.ConditionExpression, /#owner = :owner/);
  assert.match(calls[1].input.UpdateExpression, /#snapshot = :snapshot/);
  assert.equal(calls[1].input.ExpressionAttributeNames["#snapshot"], "snapshot");
  await io.advance(
    { ...state, phase: "candidate" },
    "baseline_complete",
    "candidate",
    {},
  );
  assert.ok(!calls[2].input.ConditionExpression.includes("#owner = :owner"));
  assert.match(calls[2].input.ConditionExpression, /dataset = :dataset/);
});

// Captures use a dedicated prefix and explicit KMS encryption, separate from workflow state.
test("capture storage and judging use only their configured destinations", async () => {
  const { io, calls, responses } = fixture();
  await io.write("pilot-001/baseline/greeting.json", {
    text: "private answer",
  });
  assert.equal(calls[0].input.ServerSideEncryption, "aws:kms");
  assert.equal(calls[0].input.SSEKMSKeyId, env.CAPTURE_KEY);
  assert.equal(
    calls[0].input.Key,
    "campaigns/pilot-001/baseline/greeting.json",
  );
  responses.s3 = {
    Body: { transformToString: async () => '{"text":"private answer"}' },
  };
  assert.equal(
    (await io.load("pilot-001/baseline/greeting.json")).text,
    "private answer",
  );
  await io.evaluate([{ spanId: "observed-span" }]);
  assert.equal(calls.at(-1).input.evaluatorId, "Builtin.Helpfulness");
  assert.deepEqual(calls.at(-1).input.evaluationInput.sessionSpans, [
    { spanId: "observed-span" },
  ]);
});

// Sign-in reads only the two existing synthetic accounts and never returns their passwords.
test("Cognito authentication reuses SRP and restricts account selection", async () => {
  const { io, responses, calls } = fixture();
  const originalFetch = global.fetch;
  responses.ssm = {
    Parameter: {
      Value: JSON.stringify({
        email: "synthetic@example.invalid",
        password: "private-test-password",
      }),
    },
  };
  global.fetch = async (url, init) => {
    assert.ok(url.startsWith("https://cognito-idp.eu-west-3.amazonaws.com/"));
    assert.ok(init.signal);
    const body = JSON.parse(init.body);
    return Response.json(
      body.AuthFlow
        ? {
            ChallengeName: "PASSWORD_VERIFIER",
            ChallengeParameters: {
              USER_ID_FOR_SRP: "synthetic",
              SRP_B: "2",
              SALT: "1",
              SECRET_BLOCK: Buffer.from("block").toString("base64"),
            },
          }
        : { AuthenticationResult: { IdToken: "private-test-token" } },
    );
  };
  try {
    assert.equal(await io.signIn("reader"), "private-test-token");
    assert.equal(calls.at(-1).input.Name, "/playground/e2e/reader-4");
    assert.equal(await io.signIn("evaluator"), "private-test-token");
    assert.equal(calls.at(-1).input.Name, "/playground/e2e/evaluator-4");
    await assert.rejects(io.signIn("admin"), /Invalid synthetic role/);
  } finally {
    global.fetch = originalFetch;
  }
});

// Public activity metadata accompanies the actual answer, without requesting internal content.
test("application invocation captures status events and bounds their count", async () => {
  const { io } = fixture();
  const originalFetch = global.fetch;
  global.fetch = async (url, init) => {
    assert.ok(
      url.startsWith(
        "https://bedrock-agentcore.eu-west-3.amazonaws.com/runtimes/arn%3Aaws%3Abedrock-agentcore",
      ),
    );
    assert.ok(url.endsWith("?qualifier=live"));
    assert.equal(init.headers.Authorization, "Bearer private-test-token");
    assert.match(
      init.headers["X-Amzn-Bedrock-AgentCore-Runtime-Session-Id"],
      /^[a-f0-9-]{36}$/,
    );
    assert.deepEqual(JSON.parse(init.body), { prompt: "question" });
    return new Response(
      'event: status\ndata: {"kind":"tool","tool":"search_reports","state":"succeeded"}\n\nevent: delta\ndata: {"text":"Actual answer"}\n\nevent: done\ndata: {}\n\n',
      { headers: { "content-type": "text/event-stream" } },
    );
  };
  try {
    const capture = await io.invoke("question", "private-test-token");
    assert.equal(capture.text, "Actual answer");
    assert.equal(capture.activities[0].tool, "search_reports");
    global.fetch = async () =>
      new Response("event: status\ndata: {}\n\n".repeat(1001), {
        headers: { "content-type": "text/event-stream" },
      });
    await assert.rejects(
      io.invoke("question", "private-test-token"),
      /Activity limit/,
    );
  } finally {
    global.fetch = originalFetch;
  }
});

// The Lambda error crossing into execution history contains no SDK error or credential.
test("handler sanitizes errors before Step Functions records them", async () => {
  const aws = require("../src/aws.js");
  const original = aws.createIO;
  const originalLog = console.log;
  try {
    aws.createIO = () => {
      throw new Error("private-test-token");
    };
    delete require.cache[require.resolve("../handler.js")];
    await assert.rejects(
      require("../handler.js").handler({}),
      (error) =>
        !error.message.includes("private-test-token") &&
        error.message.includes("retried automatically"),
    );
    let logged;
    console.log = (value) => {
      logged = value;
    };
    createIO(env, fixture().clients).log({
      campaign_id: "pilot-001",
      summary: { total: 6 },
    });
    assert.equal(JSON.parse(logged).type, "campaign_summary");
    const fake = { snapshot: async () => ({}), create: async () => {} };
    aws.createIO = () => fake;
    delete require.cache[require.resolve("../handler.js")];
    assert.equal(
      (
        await require("../handler.js").handler({
          action: "prepare",
          input: { campaign_id: "pilot-001", phase: "baseline" },
          execution_id: "execution",
        })
      ).index,
      0,
    );
  } finally {
    aws.createIO = original;
    console.log = originalLog;
    delete require.cache[require.resolve("../handler.js")];
  }
});

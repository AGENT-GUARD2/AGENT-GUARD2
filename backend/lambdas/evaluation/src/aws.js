// Keep secrets and captures in the worker; workflow state contains identifiers only.
const crypto = require("node:crypto");
const {
  DynamoDBClient,
  PutItemCommand,
  GetItemCommand,
  UpdateItemCommand,
} = require("@aws-sdk/client-dynamodb");
const {
  S3Client,
  PutObjectCommand,
  GetObjectCommand,
} = require("@aws-sdk/client-s3");
const { SSMClient, GetParameterCommand } = require("@aws-sdk/client-ssm");
const {
  AppConfigClient,
  ListDeploymentsCommand,
} = require("@aws-sdk/client-appconfig");
const {
  BedrockAgentCoreControlClient,
  GetAgentRuntimeEndpointCommand,
} = require("@aws-sdk/client-bedrock-agentcore-control");
const {
  BedrockAgentCoreClient,
  EvaluateCommand,
} = require("@aws-sdk/client-bedrock-agentcore");
const { signIn } = require("../shared/srp.js");
const { readMessage } = require("../shared/chat.js");
const { DATASET_HASH, LIMIT_CENTS } = require("./campaign.js");

function createIO(env = process.env, clients) {
  const options = { region: env.AWS_REGION, maxAttempts: 1 };
  const sdk = clients ?? {
    db: new DynamoDBClient(options),
    s3: new S3Client(options),
    ssm: new SSMClient(options),
    config: new AppConfigClient(options),
    control: new BedrockAgentCoreControlClient(options),
    judge: new BedrockAgentCoreClient({ ...options, region: env.JUDGE_REGION }),
  };
  const dbKey = (id) => ({ id: { S: id } });
  const update = (state, request) =>
    sdk.db.send(
      new UpdateItemCommand({
        TableName: env.CAMPAIGN_TABLE,
        Key: dbKey(state.campaign_id),
        ...request,
      }),
    );

  const io = {
    async snapshot() {
      const endpoint = await sdk.control.send(
        new GetAgentRuntimeEndpointCommand({
          agentRuntimeId: env.RUNTIME_ID,
          endpointName: env.RUNTIME_ENDPOINT,
        }),
      );
      const deployments = await sdk.config.send(
        new ListDeploymentsCommand({
          ApplicationId: env.CONFIG_APPLICATION,
          EnvironmentId: env.CONFIG_ENVIRONMENT,
          MaxResults: 1,
        }),
      );
      const deployment = deployments.Items?.[0];
      if (
        endpoint.status !== "READY" ||
        endpoint.liveVersion !== env.RUNTIME_VERSION ||
        (endpoint.targetVersion &&
          endpoint.targetVersion !== endpoint.liveVersion) ||
        deployment?.State !== "COMPLETE" ||
        String(deployment.DeploymentNumber) !== env.CONFIG_DEPLOYMENT
      )
        throw new Error("Deployment is not the reviewed version");
      return {
        runtime_version: endpoint.liveVersion,
        image_sha256: env.IMAGE_SHA256,
        configuration_sha256: env.CONFIG_SHA256,
        corpus_sha256: env.CORPUS_SHA256,
        model: env.MODEL_NAME,
        judge_region: env.JUDGE_REGION,
        evaluator: "Builtin.Helpfulness",
        contract: 1,
      };
    },
    async create(id, value) {
      await sdk.db.send(
        new PutItemCommand({
          TableName: env.CAMPAIGN_TABLE,
          Item: {
            ...dbKey(id),
            dataset: { S: value.dataset },
            spent: { N: String(value.spent) },
            phase: { S: value.phase },
            owner: { S: value.owner },
            snapshot: { S: JSON.stringify(value.snapshot) },
            claims: { M: {} },
            expires: { N: String(Math.floor(Date.now() / 1000) + 30 * 86400) },
          },
          ConditionExpression: "attribute_not_exists(id)",
        }),
      );
    },
    async read(id) {
      const { Item: item } = await sdk.db.send(
        new GetItemCommand({
          TableName: env.CAMPAIGN_TABLE,
          Key: dbKey(id),
          ConsistentRead: true,
        }),
      );
      if (!item || Number(item.expires.N) <= Date.now() / 1000)
        throw new Error("Campaign unavailable");
      return {
        dataset: item.dataset.S,
        spent: Number(item.spent.N),
        phase: item.phase.S,
        owner: item.owner.S,
        snapshot: JSON.parse(item.snapshot.S),
      };
    },
    async owned(state) {
      const campaign = await io.read(state.campaign_id);
      if (
        campaign.dataset !== DATASET_HASH ||
        campaign.phase !== state.phase ||
        campaign.owner !== state.execution_id
      )
        throw new Error("Campaign phase already owned or complete");
      return campaign;
    },
    async advance(state, previous, next, snapshot) {
      await update(state, {
        UpdateExpression:
          "SET #phase = :next, #owner = :owner, #snapshot = :snapshot",
        ConditionExpression: `#phase = :previous AND dataset = :dataset AND expires > :now${previous === "baseline_complete" ? "" : " AND #owner = :owner"}`,
        ExpressionAttributeNames: {
          "#phase": "phase",
          "#owner": "owner",
          "#snapshot": "snapshot",
        },
        ExpressionAttributeValues: {
          ":previous": { S: previous },
          ":next": { S: next },
          ":owner": { S: state.execution_id },
          ":snapshot": { S: JSON.stringify(snapshot) },
          ":dataset": { S: DATASET_HASH },
          ":now": { N: String(Math.floor(Date.now() / 1000)) },
        },
      });
    },
    async claim(state, step, cost) {
      await update(state, {
        UpdateExpression: "SET claims.#step = :owner ADD spent :cost",
        ConditionExpression:
          "#phase = :phase AND #owner = :owner AND dataset = :dataset AND expires > :now AND attribute_not_exists(claims.#step) AND spent <= :remaining",
        ExpressionAttributeNames: {
          "#step": `${state.phase}-${step}`,
          "#phase": "phase",
          "#owner": "owner",
        },
        ExpressionAttributeValues: {
          ":owner": { S: state.execution_id },
          ":phase": { S: state.phase },
          ":dataset": { S: DATASET_HASH },
          ":now": { N: String(Math.floor(Date.now() / 1000)) },
          ":cost": { N: String(cost) },
          ":remaining": { N: String(LIMIT_CENTS - cost) },
        },
      });
    },
    async write(key, value) {
      await sdk.s3.send(
        new PutObjectCommand({
          Bucket: env.CAPTURE_BUCKET,
          Key: `campaigns/${key}`,
          Body: JSON.stringify(value),
          ContentType: "application/json",
          ServerSideEncryption: "aws:kms",
          SSEKMSKeyId: env.CAPTURE_KEY,
        }),
      );
    },
    async load(key) {
      const value = await sdk.s3.send(
        new GetObjectCommand({
          Bucket: env.CAPTURE_BUCKET,
          Key: `campaigns/${key}`,
        }),
      );
      return JSON.parse(await value.Body.transformToString());
    },
    async signIn(role) {
      const suffix = { reader: "reader-4", evaluator: "evaluator-4" }[role];
      if (!suffix) throw new Error("Invalid synthetic role");
      const result = await sdk.ssm.send(
        new GetParameterCommand({
          Name: `${env.CREDENTIALS_PATH}/${suffix}`,
          WithDecryption: true,
        }),
      );
      const credentials = JSON.parse(result.Parameter.Value);
      return signIn({
        region: env.AWS_REGION,
        clientId: env.CLIENT_ID,
        poolId: env.USER_POOL_ID,
        username: credentials.email,
        password: credentials.password,
        fetchImpl: (url, init) =>
          fetch(url, { ...init, signal: AbortSignal.timeout(10000) }),
      });
    },
    async invoke(prompt, token) {
      const activities = [];
      const started = performance.now();
      const session = crypto.randomUUID();
      const url = `https://bedrock-agentcore.${env.AWS_REGION}.amazonaws.com/runtimes/${encodeURIComponent(env.RUNTIME_ARN)}/invocations?qualifier=${encodeURIComponent(env.RUNTIME_ENDPOINT)}`;
      const response = await fetch(url, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${token}`,
          "Content-Type": "application/json",
          Accept: "text/event-stream",
          "X-Amzn-Bedrock-AgentCore-Runtime-Session-Id": session,
        },
        body: JSON.stringify({ prompt }),
        signal: AbortSignal.timeout(130000),
      });
      const result = await readMessage(response, started, (value) => {
        if (activities.length >= 1000)
          throw new Error("Activity limit exceeded");
        activities.push(value);
      });
      return { ...result, activities, runtime_session_id: session };
    },
    async evaluate(sessionSpans) {
      return sdk.judge.send(
        new EvaluateCommand({
          evaluatorId: "Builtin.Helpfulness",
          evaluationInput: { sessionSpans },
        }),
      );
    },
    log(report) {
      console.log(JSON.stringify({ type: "campaign_summary", ...report }));
    },
  };
  return io;
}

module.exports = { createIO };

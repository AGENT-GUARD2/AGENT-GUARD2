// Verify Cognito SRP sign-in against a vector produced by amazon-cognito-identity-js.
const test = require("node:test");
const assert = require("node:assert/strict");
const vector = require("./srp-vector.json");
const { publicValue, passwordKey, signIn } = require("../src/srp.js");

// The public value matches the reference implementation for the same private value.
test("publicValue matches the reference library", () => {
  assert.equal(publicValue(BigInt(`0x${vector.a}`)), vector.publicA);
});

// The derived HKDF key matches the reference library byte for byte.
test("passwordKey matches the reference library", () => {
  const key = passwordKey({
    poolId: vector.poolId,
    username: vector.username,
    password: vector.password,
    a: BigInt(`0x${vector.a}`),
    serverB: vector.serverB,
    salt: vector.salt,
  });
  assert.equal(key.toString("hex"), vector.key);
});

// A zero server value is rejected as the SRP protocol requires.
test("passwordKey rejects a server value divisible by N", () => {
  assert.throws(
    () =>
      passwordKey({
        poolId: vector.poolId,
        username: vector.username,
        password: vector.password,
        a: 5n,
        serverB: "0",
        salt: vector.salt,
      }),
    /Invalid server value/,
  );
});

// signIn performs the two Cognito calls and returns only the ID token.
test("signIn returns the ID token after the password verifier challenge", async () => {
  const calls = [];
  const fetchImpl = async (url, init) => {
    const target = init.headers["X-Amz-Target"].split(".").pop();
    const body = JSON.parse(init.body);
    calls.push({ url, target, body });
    if (target === "InitiateAuth") {
      assert.equal(body.AuthFlow, "USER_SRP_AUTH");
      assert.equal(body.AuthParameters.USERNAME, vector.username);
      return Response.json({
        ChallengeName: "PASSWORD_VERIFIER",
        ChallengeParameters: {
          USER_ID_FOR_SRP: vector.username,
          SRP_B: vector.serverB,
          SALT: vector.salt,
          SECRET_BLOCK: Buffer.from("secret").toString("base64"),
        },
      });
    }
    assert.equal(body.ChallengeName, "PASSWORD_VERIFIER");
    assert.match(body.ChallengeResponses.PASSWORD_CLAIM_SIGNATURE, /^[A-Za-z0-9+/]+=*$/);
    assert.match(body.ChallengeResponses.TIMESTAMP, /^\w{3} \w{3} \d{1,2} \d\d:\d\d:\d\d UTC \d{4}$/);
    return Response.json({ AuthenticationResult: { IdToken: "id-token", AccessToken: "no" } });
  };
  const token = await signIn({
    region: "eu-west-3",
    clientId: "client",
    poolId: vector.poolId,
    username: vector.username,
    password: vector.password,
    fetchImpl,
  });
  assert.equal(token, "id-token");
  assert.equal(calls[0].url, "https://cognito-idp.eu-west-3.amazonaws.com/");
  assert.equal(calls.length, 2);
});

// A Cognito error response surfaces its error type without echoing credentials.
test("signIn reports the Cognito error type", async () => {
  const fetchImpl = async () =>
    Response.json({ __type: "NotAuthorizedException", message: "bad" }, { status: 400 });
  await assert.rejects(
    signIn({ region: "eu-west-3", clientId: "c", poolId: vector.poolId, username: "u", password: "p", fetchImpl }),
    (error) => error.message === "Cognito sign-in failed: NotAuthorizedException" && !error.message.includes("p@"),
  );
});

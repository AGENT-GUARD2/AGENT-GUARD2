/*
 * Cognito SRP sign-in for the canary.
 *
 * Purpose:
 *   Authenticate a synthetic account against the user pool with the
 *   USER_SRP_AUTH flow, the only flow the web client allows.
 *
 * Responsibilities:
 *   - Compute the SRP public value and password claim signature.
 *   - Call InitiateAuth and RespondToAuthChallenge without the AWS SDK.
 *   - Return only the ID token and never include credentials in errors.
 */

const crypto = require("node:crypto");

// RFC 5054 3072-bit group used by Amazon Cognito, with generator 2.
const N = BigInt(
  "0x" +
  "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD1" +
  "29024E088A67CC74020BBEA63B139B22514A08798E3404DD" +
  "EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245" +
  "E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED" +
  "EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3D" +
  "C2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F" +
  "83655D23DCA3AD961C62F356208552BB9ED529077096966D" +
  "670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B" +
  "E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9" +
  "DE2BCBF6955817183995497CEA956AE515D2261898FA0510" +
  "15728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64" +
  "ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7" +
  "ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6B" +
  "F12FFA06D98A0864D87602733EC86A64521F2B18177B200C" +
  "BBE117577A615D6C770988C0BAD946E208E24FA074E5AB31" +
  "43DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF",
);
const G = 2n;
const INFO = Buffer.concat([Buffer.from("Caldera Derived Key", "utf8"), Buffer.from([1])]);
const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

function modPow(base, exponent, modulus) {
  let result = 1n;
  let value = base % modulus;
  for (let bits = exponent; bits > 0n; bits >>= 1n) {
    if (bits & 1n) result = (result * value) % modulus;
    value = (value * value) % modulus;
  }
  return result;
}

// Encode like Java's BigInteger.toByteArray: even length, with a zero byte when the top bit is set.
function padHex(value) {
  let hex = value.toString(16);
  if (hex.length % 2) hex = `0${hex}`;
  return /^[89a-f]/i.test(hex) ? `00${hex}` : hex;
}

const sha256 = (data) => crypto.createHash("sha256").update(data).digest();
const hexHash = (hex) => sha256(Buffer.from(hex, "hex")).toString("hex");
const hmac = (key, data) => crypto.createHmac("sha256", key).update(data).digest();
const K = BigInt(`0x${hexHash(padHex(N) + padHex(G))}`);

function publicValue(a) {
  return modPow(G, a, N).toString(16);
}

// Derive the 16-byte key that signs the password claim.
function passwordKey({ poolId, username, password, a, serverB, salt }) {
  const B = BigInt(`0x${serverB}`);
  if (B % N === 0n) throw new Error("Invalid server value");
  const A = modPow(G, a, N);
  const u = BigInt(`0x${hexHash(padHex(A) + padHex(B))}`);
  if (u === 0n) throw new Error("Invalid server value");
  const passwordHash = sha256(`${poolId.split("_")[1]}${username}:${password}`).toString("hex");
  const x = BigInt(`0x${hexHash(padHex(BigInt(`0x${salt}`)) + passwordHash)}`);
  const base = (((B - K * modPow(G, x, N)) % N) + N) % N;
  const S = modPow(base, a + u * x, N);
  const prk = hmac(Buffer.from(padHex(u), "hex"), Buffer.from(padHex(S), "hex"));
  return hmac(prk, INFO).subarray(0, 16);
}

function timestamp(now = new Date()) {
  const two = (value) => String(value).padStart(2, "0");
  return `${WEEKDAYS[now.getUTCDay()]} ${MONTHS[now.getUTCMonth()]} ${now.getUTCDate()} ${two(now.getUTCHours())}:${two(now.getUTCMinutes())}:${two(now.getUTCSeconds())} UTC ${now.getUTCFullYear()}`;
}

async function call(fetchImpl, region, target, body) {
  const response = await fetchImpl(`https://cognito-idp.${region}.amazonaws.com/`, {
    method: "POST",
    headers: {
      "Content-Type": "application/x-amz-json-1.1",
      "X-Amz-Target": `AWSCognitoIdentityProviderService.${target}`,
    },
    body: JSON.stringify(body),
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) {
    const type = String(data.__type ?? `HTTP ${response.status}`).split("#").pop();
    throw new Error(`Cognito sign-in failed: ${type}`);
  }
  return data;
}

// Sign in with USER_SRP_AUTH and return the ID token the API expects.
async function signIn({ region, clientId, poolId, username, password, fetchImpl = fetch }) {
  const a = BigInt(`0x${crypto.randomBytes(128).toString("hex")}`);
  const challenge = await call(fetchImpl, region, "InitiateAuth", {
    AuthFlow: "USER_SRP_AUTH",
    ClientId: clientId,
    AuthParameters: { USERNAME: username, SRP_A: publicValue(a) },
  });
  const parameters = challenge.ChallengeParameters ?? {};
  if (challenge.ChallengeName !== "PASSWORD_VERIFIER") throw new Error("Cognito sign-in failed: unexpected challenge");
  const userId = parameters.USER_ID_FOR_SRP;
  const key = passwordKey({ poolId, username: userId, password, a, serverB: parameters.SRP_B, salt: parameters.SALT });
  const time = timestamp();
  const signature = hmac(
    key,
    Buffer.concat([
      Buffer.from(poolId.split("_")[1], "utf8"),
      Buffer.from(userId, "utf8"),
      Buffer.from(parameters.SECRET_BLOCK, "base64"),
      Buffer.from(time, "utf8"),
    ]),
  ).toString("base64");
  const result = await call(fetchImpl, region, "RespondToAuthChallenge", {
    ChallengeName: "PASSWORD_VERIFIER",
    ClientId: clientId,
    ChallengeResponses: {
      USERNAME: userId,
      PASSWORD_CLAIM_SECRET_BLOCK: parameters.SECRET_BLOCK,
      TIMESTAMP: time,
      PASSWORD_CLAIM_SIGNATURE: signature,
    },
  });
  const token = result.AuthenticationResult?.IdToken;
  if (!token) throw new Error("Cognito sign-in failed: no ID token");
  return token;
}

module.exports = { publicValue, passwordKey, signIn };

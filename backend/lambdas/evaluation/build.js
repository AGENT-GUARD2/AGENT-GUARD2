// Reuse the same authentication and streaming clients as the deployed canaries.
const fs = require("node:fs");
const path = require("node:path");

fs.mkdirSync(path.join(__dirname, "shared"), { recursive: true });
for (const name of ["srp.js", "chat.js"]) {
  fs.copyFileSync(
    path.join(__dirname, "../../../infra/canary/src", name),
    path.join(__dirname, "shared", name),
  );
}

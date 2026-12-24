// Checks that the Release workflow can publish to npm, before it builds anything: either the
// NPM_TOKEN secret works, or npm accepts this workflow as a trusted publisher (OIDC).
import { readFileSync } from "node:fs";

const { name } = JSON.parse(
  readFileSync(new URL("../package.json", import.meta.url), "utf8"),
);
const registry = "https://registry.npmjs.org";
const {
  NPM_TOKEN,
  ACTIONS_ID_TOKEN_REQUEST_URL,
  ACTIONS_ID_TOKEN_REQUEST_TOKEN,
} = process.env;

function fail(message) {
  console.error(`::error::${message}`);
  process.exit(1);
}

async function trustedPublisher() {
  if (!ACTIONS_ID_TOKEN_REQUEST_URL || !ACTIONS_ID_TOKEN_REQUEST_TOKEN) {
    return "no OIDC token available (id-token: write is missing)";
  }
  const issued = await fetch(
    `${ACTIONS_ID_TOKEN_REQUEST_URL}&audience=npm:registry.npmjs.org`,
    { headers: { authorization: `Bearer ${ACTIONS_ID_TOKEN_REQUEST_TOKEN}` } },
  );
  if (!issued.ok) return `GitHub answered ${issued.status} for the OIDC token`;
  const { value } = await issued.json();
  const exchange = await fetch(
    `${registry}/-/npm/v1/oidc/token/exchange/package/${encodeURIComponent(name)}`,
    { method: "POST", headers: { authorization: `Bearer ${value}` } },
  );
  return exchange.ok ? undefined : `npm answered ${exchange.status}`;
}

const problem = await trustedPublisher();
if (!problem) {
  console.log("npm accepts this workflow as a trusted publisher.");
} else if (NPM_TOKEN) {
  const whoami = await fetch(`${registry}/-/whoami`, {
    headers: { authorization: `Bearer ${NPM_TOKEN}` },
  });
  if (!whoami.ok) {
    fail(
      `The NPM_TOKEN secret is invalid or expired (npm answered ${whoami.status}), and trusted publishing is not set up (${problem}).`,
    );
  }
  console.log("The NPM_TOKEN secret is valid.");
} else {
  fail(
    `Cannot publish ${name}: there is no NPM_TOKEN secret and trusted publishing is not set up (${problem}). ` +
      `Add this repository and release.yml as a trusted publisher in the package's settings on npmjs.com, or add an NPM_TOKEN secret.`,
  );
}

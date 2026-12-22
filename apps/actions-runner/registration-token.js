// Mint a runner registration token from a GitHub App private key (never expires).
const fs = require('fs');
const crypto = require('crypto');

const repo = new URL(process.env.RUNNER_REPO_URL).pathname.slice(1);
const appId = fs.readFileSync('/github-app/app-id', 'utf8').trim();
const key = fs.readFileSync('/github-app/private-key.pem', 'utf8');

const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
const now = Math.floor(Date.now() / 1000);
const body = `${b64({ alg: 'RS256', typ: 'JWT' })}.${b64({ iat: now - 60, exp: now + 540, iss: appId })}`;
const jwt = `${body}.${crypto.sign('RSA-SHA256', Buffer.from(body), key).toString('base64url')}`;

async function api(method, path, token) {
  const res = await fetch(`https://api.github.com${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${token}`,
      Accept: 'application/vnd.github+json',
      'User-Agent': 'runner-registration',
    },
  });
  if (!res.ok) throw new Error(`${method} ${path}: ${res.status} ${await res.text()}`);
  return res.json();
}

(async () => {
  const { id } = await api('GET', `/repos/${repo}/installation`, jwt);
  const access = await api('POST', `/app/installations/${id}/access_tokens`, jwt);
  const reg = await api('POST', `/repos/${repo}/actions/runners/registration-token`, access.token);
  process.stdout.write(reg.token);
})().catch((e) => {
  console.error(e.message);
  process.exit(1);
});

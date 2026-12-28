#!/bin/bash
# Create the SOPS-encrypted GitHub App secret used by the ARC scale set
# hk-mahjong-runners (namespace arc-runners).
#
# Reuses the GitHub App already stored for apps/actions-runner unless
# app-id and private-key.pem are passed explicitly.
#
# The App must:
#   - have Repository permissions: Administration = Read and write
#     (required for repository-scoped runners)
#   - be installed on saxocellphone/hk-mahjong
#
# Usage:
#   scripts/setup-arc-github-app-secret.sh
#   scripts/setup-arc-github-app-secret.sh <app-id> <installation-id> <private-key.pem>
set -euo pipefail

cd "$(dirname "$0")/.."

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing required command: $1" >&2; exit 1; }; }
need sops
need python3

if [[ ! -f ./key.txt ]]; then
  echo "key.txt not found at repo root (SOPS age private key)" >&2
  exit 1
fi

outdir=infrastructure/gha-runner-scale-set
secret="$outdir/github-app-secret.yaml"
existing=apps/actions-runner/github-app-secret.yaml
repo=saxocellphone/hk-mahjong

app_id=""
installation_id=""
pem_file=""
tmpdir=""

cleanup() {
  if [[ -n ${tmpdir} && -d ${tmpdir} ]]; then
    rm -rf "$tmpdir"
  fi
}
trap cleanup EXIT

if [[ $# -eq 0 ]]; then
  [[ -f $existing ]] || {
    echo "missing $existing; pass app-id, installation-id, and private-key.pem" >&2
    exit 1
  }
  tmpdir=$(mktemp -d)
  SOPS_AGE_KEY_FILE=./key.txt sops -d "$existing" > "$tmpdir/existing.yaml"
  app_id=$(python3 - "$tmpdir/existing.yaml" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
m = re.search(r'(?m)^\s*app-id:\s*"?([^"\n]+)"?\s*$', text)
if not m:
    sys.exit("could not read app-id from decrypted actions-runner secret")
print(m.group(1).strip())
PY
)
  pem_file="$tmpdir/private-key.pem"
  python3 - "$tmpdir/existing.yaml" "$pem_file" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
m = re.search(r'(?ms)^\s*private-key\.pem:\s*\|\s*\n(.*)\Z', text)
if not m:
    sys.exit("could not read private-key.pem from decrypted actions-runner secret")
lines = []
for line in m.group(1).splitlines():
    if line.startswith("sops:"):
        break
    if line.startswith("    "):
        lines.append(line[4:])
    else:
        lines.append(line)
open(sys.argv[2], "w").write("\n".join(lines).rstrip() + "\n")
PY
  chmod 600 "$pem_file"
elif [[ $# -eq 3 && -f $3 ]]; then
  app_id=$1
  installation_id=$2
  pem_file=$(realpath "$3")
else
  echo "usage: $0" >&2
  echo "       $0 <app-id> <installation-id> <private-key.pem>" >&2
  exit 1
fi

if [[ -z $installation_id ]]; then
  need curl
  need openssl
  installation_id=$(python3 - "$app_id" "$pem_file" "$repo" <<'PY'
import base64, json, subprocess, sys, time, urllib.error, urllib.request

app_id, pem_path, repo = sys.argv[1], sys.argv[2], sys.argv[3]

def b64(obj):
    raw = json.dumps(obj, separators=(",", ":")).encode()
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()

now = int(time.time())
header_payload = (
    f"{b64({'alg': 'RS256', 'typ': 'JWT'})}."
    f"{b64({'iat': now - 60, 'exp': now + 540, 'iss': str(app_id)})}"
)
sig = subprocess.check_output(
    ["openssl", "dgst", "-sha256", "-sign", pem_path],
    input=header_payload.encode(),
)
jwt = header_payload + "." + base64.urlsafe_b64encode(sig).rstrip(b"=").decode()

req = urllib.request.Request(
    f"https://api.github.com/repos/{repo}/installation",
    headers={
        "Authorization": f"Bearer {jwt}",
        "Accept": "application/vnd.github+json",
        "User-Agent": "arc-github-app-setup",
    },
)
try:
    with urllib.request.urlopen(req) as resp:
        data = json.load(resp)
except urllib.error.HTTPError as e:
    body = e.read().decode()
    sys.stderr.write(
        f"GitHub App is not installed on {repo} (HTTP {e.code}). "
        "Install the App on that repository, confirm Administration: "
        "Read and write, then re-run.\n"
        f"{body}\n"
    )
    sys.exit(1)
print(data["id"])
PY
)
fi

umask 077
{
  printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: arc-github-app\n  namespace: arc-runners\ntype: Opaque\n'
  printf 'stringData:\n  github_app_id: "%s"\n  github_app_installation_id: "%s"\n  github_app_private_key: |\n' \
    "$app_id" "$installation_id"
  sed 's/^/    /' "$pem_file"
} > "$secret"

SOPS_AGE_KEY_FILE=./key.txt sops -e -i "$secret" || { rm -f "$secret"; exit 1; }

echo "Wrote encrypted $secret"
echo "Commit and push that file. Do not commit the private key PEM."
echo "runs-on label: hk-mahjong-runners"

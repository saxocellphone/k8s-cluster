#!/bin/bash
# One-time setup for automatic GitHub runner registration.
#
# First create a GitHub App (Settings > Developer settings > GitHub Apps):
#   Repository permissions: Administration = Read and write; no webhook.
#   Install it on saxocellphone/k8s-cluster-ops only, then download a private key.
#
# Usage: scripts/setup-runner-github-app.sh <app-id> <private-key.pem>
set -euo pipefail

[[ $# -eq 2 && -f $2 ]] || { echo "usage: $0 <app-id> <private-key.pem>" >&2; exit 1; }
app_id=$1
pem=$(realpath "$2")
cd "$(dirname "$0")/.."
dir=apps/actions-runner

(
  umask 077
  {
    printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: actions-runner-github-app\n  namespace: actions-runner\n'
    printf 'stringData:\n  app-id: "%s"\n  private-key.pem: |\n' "$app_id"
    sed 's/^/    /' "$pem"
  } > "$dir/github-app-secret.yaml"
)
sops -e -i "$dir/github-app-secret.yaml" || { rm -f "$dir/github-app-secret.yaml"; exit 1; }

cat > "$dir/secret-generator.yaml" <<'YAML'
apiVersion: viaduct.ai/v1
kind: ksops
metadata:
  name: actions-runner-secret-generator
  annotations:
    config.kubernetes.io/function: |
      exec:
        path: ksops
files:
  - ./github-app-secret.yaml
YAML
grep -q '^generators:' "$dir/kustomization.yaml" ||
  printf 'generators:\n  - secret-generator.yaml\n' >> "$dir/kustomization.yaml"

echo "Done. Commit and push $dir, then delete $pem."

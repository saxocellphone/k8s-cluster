# GitHub Actions Runner Controller — `hk-mahjong-runners`

Self-hosted runner scale set for [saxocellphone/hk-mahjong](https://github.com/saxocellphone/hk-mahjong).

| Piece | Where |
|---|---|
| Controller chart | `gha-runner-scale-set-controller` in namespace `arc-systems` |
| Scale set chart | `gha-runner-scale-set` in namespace `arc-runners` |
| `runs-on` label | `hk-mahjong-runners` |
| GitHub App secret | SOPS-encrypted `github-app-secret.yaml` (created by the setup script) |
| Runner placement | `talos-gpu-01` only |
| Listener placement | Anywhere except `carbon-node` and `talos-gpu-01` (listener pods run in `arc-systems`) |

The existing `apps/actions-runner` (`homelab-infra-runner`) is unchanged.

## Secret population

The encrypted `github-app-secret.yaml` is already in this directory. Re-run the setup script only when rotating the App credentials. Do **not** commit plaintext secrets.

1. Confirm the existing GitHub App used by `apps/actions-runner` (see `scripts/setup-runner-github-app.sh`) has **Repository permissions → Administration: Read and write**. That permission is required for repository-scoped runners. Metadata read is granted by default.
2. Install the App on `saxocellphone/hk-mahjong`. If you add the repo to the existing installation, the installation ID stays the same; a new installation gets a new ID.
3. From the repo root, with `key.txt` and `sops` available:

```bash
./scripts/setup-arc-github-app-secret.sh
```

The script decrypts `apps/actions-runner/github-app-secret.yaml`, looks up the installation ID for `saxocellphone/hk-mahjong`, writes `infrastructure/gha-runner-scale-set/github-app-secret.yaml`, and encrypts it with SOPS. Optional args: `<app-id> <installation-id> <private-key.pem>` if you are not reusing the existing App files.

4. Commit **only** the encrypted `github-app-secret.yaml`. Never commit the `.pem` or a decrypted copy (`*.dec.yaml` is gitignored).
5. Point hk-mahjong workflows at `runs-on: hk-mahjong-runners` (this GitOps repo does not change that application repo).

The controller creates the listener only after the `AutoscalingRunnerSet` registers with GitHub. Chart 0.15.1 renders `githubConfigSecret: arc-github-app`, pins the controller ServiceAccount to `arc-gha-rs-controller` in `arc-systems`, and stamps `app.kubernetes.io/version: "0.15.1"` so it matches the controller build. If no listener appears, check the controller logs and the `AutoscalingRunnerSet` status: registration fails closed when the App secret, installation, or Administration permission is wrong.

## Capacity

Runner pods schedule only on `talos-gpu-01` (~30.5Gi allocatable, 32 CPUs) and tolerate `accelerator=amd-strix-halo:NoSchedule`. `devbox-0` on that node requests 8Gi and is limited to 24Gi.

The runner pod is capped at **5Gi memory** with a Kubernetes 1.34 pod-level limit so the runner and DinD sidecar share that budget. Chart `gha-runner-scale-set` 0.15.1 copies `template.spec.resources` through to the runner pod. Container limits stay at or below 5Gi (runner 4Gi, DinD 3Gi). The full hk-mahjong suite peaks around 2.4GiB after [saxocellphone/hk-mahjong#115](https://github.com/saxocellphone/hk-mahjong/pull/115); DinD still needs room for Go image builds and a Postgres 16 service container. `devbox` 24Gi + runner 5Gi leaves a small margin under allocatable memory. Jobs are serialized (`minRunners: 0`, `maxRunners: 1`).

Work data and DinD image layers use 40Gi `emptyDir` volumes on the node's ephemeral disk (`EPHEMERAL` is capped at 400GiB). The previous 40Gi Longhorn work volume is gone: the claim was ephemeral anyway, and Longhorn instance-managers on `talos-gpu-01` have correlated with node hangs.

Validate rendered manifests with:

```bash
helm template hk-mahjong-runners \
  oci://ghcr.io/actions/actions-runner-controller-charts/gha-runner-scale-set \
  --version 0.15.1 \
  --namespace arc-runners \
  --kube-version 1.34.1 \
  -f infrastructure/gha-runner-scale-set/values.yaml
```

## Billing

GitHub documents that self-hosted runner usage is free and does not draw included compute:

- [GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions): “The following usage remains free independently and does not reduce the included compute usage: … Self-hosted runners.”
- [Billing and usage](https://docs.github.com/en/actions/concepts/billing-and-usage): “GitHub Actions usage is free for standard GitHub-hosted runners in public repositories, and for self-hosted runners.”
- [Self-hosted runners](https://docs.github.com/en/actions/concepts/runners/self-hosted-runners): “Are free to use with GitHub Actions, but you are responsible for the cost of maintaining your runner machines.”
- [Setting up budgets](https://docs.github.com/en/billing/how-tos/set-up-budgets): a spent Actions budget “block[s] … all GitHub-hosted runners”.

A GitHub-hosted spending-limit / failed-payment block on a private repo therefore does not apply to these self-hosted runners. Artifact and cache storage can still incur charges. If GitHub disables Actions on the account entirely, jobs will not start.

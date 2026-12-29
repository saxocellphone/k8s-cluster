# GitHub Actions Runner Controller — `hk-mahjong-runners`

Self-hosted runner scale set for [saxocellphone/hk-mahjong](https://github.com/saxocellphone/hk-mahjong).

| Piece | Where |
|---|---|
| Controller chart | `gha-runner-scale-set-controller` in namespace `arc-systems` |
| Scale set chart | `gha-runner-scale-set` in namespace `arc-runners` |
| `runs-on` label | `hk-mahjong-runners` |
| GitHub App secret | SOPS-encrypted `github-app-secret.yaml` (created by the setup script) |

The existing `apps/actions-runner` (`homelab-infra-runner`) is unchanged.

## Secret population (required before merge)

This environment cannot encrypt real values (`key.txt` is gitignored). Do **not** commit plaintext secrets.

1. Confirm the existing GitHub App used by `apps/actions-runner` (see `scripts/setup-runner-github-app.sh`) has **Repository permissions → Administration: Read and write**. That permission is required for repository-scoped runners. Metadata read is granted by default.
2. Install the App on `saxocellphone/hk-mahjong` (the current install is `k8s-cluster-ops` only). If you add the repo to the existing installation, the installation ID stays the same; a new installation gets a new ID.
3. From the repo root, with `key.txt` and `sops` available:

```bash
./scripts/setup-arc-github-app-secret.sh
```

The script decrypts `apps/actions-runner/github-app-secret.yaml`, looks up the installation ID for `saxocellphone/hk-mahjong`, writes `infrastructure/gha-runner-scale-set/github-app-secret.yaml`, and encrypts it with SOPS. Optional args: `<app-id> <installation-id> <private-key.pem>` if you are not reusing the existing App files.

4. Commit **only** the encrypted `github-app-secret.yaml`. Never commit the `.pem` or a decrypted copy (`*.dec.yaml` is gitignored).
5. After merge, point hk-mahjong workflows at `runs-on: hk-mahjong-runners` (this GitOps PR does not change that repo).

Until the encrypted secret exists, the `arc-runners` Application cannot sync.

## Capacity

`terraform/proxmox/vms.tf` sizes the eligible workers at 10 GiB (`talos-worker-pve191-01`) and 8 GiB (`talos-worker-pve226-01`, formerly `talos-gcx-zwd`). A 20 GiB runner memory limit cannot schedule there. The runner container requests 250m CPU / 2 GiB and is limited to 6 GiB. The DinD sidecar, which runs the Docker builds, requests 100m CPU / 1 GiB and is limited to 3 GiB. Heavy UI/screenshot tests that need 13–20 GiB will not fit until worker RAM is raised or placement is relaxed.

Jobs are serialized (`minRunners: 0`, `maxRunners: 1`). Work data uses a 40 GiB ephemeral Longhorn volume.

## Billing

GitHub documents that self-hosted runner usage is free and does not draw included compute:

- [GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions): “The following usage remains free independently and does not reduce the included compute usage: … Self-hosted runners.”
- [Billing and usage](https://docs.github.com/en/actions/concepts/billing-and-usage): “GitHub Actions usage is free for standard GitHub-hosted runners in public repositories, and for self-hosted runners.”
- [Self-hosted runners](https://docs.github.com/en/actions/concepts/runners/self-hosted-runners): “Are free to use with GitHub Actions, but you are responsible for the cost of maintaining your runner machines.”
- [Setting up budgets](https://docs.github.com/en/billing/how-tos/set-up-budgets): a spent Actions budget “block[s] … all GitHub-hosted runners”.

A GitHub-hosted spending-limit / failed-payment block on a private repo therefore does not apply to these self-hosted runners. Artifact and cache storage can still incur charges. If GitHub disables Actions on the account entirely, jobs will not start.

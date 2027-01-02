# k8s-cluster

GitOps repository for a homelab Kubernetes cluster managed by [Argo CD](https://argo-cd.readthedocs.io/).

## Cluster Overview

| Node | Role | OS | Host |
|---|---|---|---|
| talos-mru-smr | Control plane | Talos v1.11.5 | Proxmox `pve226` (VM 100) |
| talos-gcx-zwd | Worker (Longhorn) | Talos v1.11.5 | Proxmox `pve226` (VM 101) |
| talos-worker-pve191-01 | Worker (Longhorn) | Talos v1.11.5 | Proxmox `pve191` (VM 101) |
| carbon-node | Worker | Linux Mint 22.2 | Bare metal |
| talos-gpu-01 | Worker (Longhorn, GPU) | Talos v1.13.4 | Bare metal (Corsair AI Workstation 300 — AMD Strix Halo) |

All nodes are amd64 architecture.

## Repository Structure

```
k8s-cluster/
├── apps/                       # Application workloads (Kustomize)
│   ├── ai-inference/           #   Local LLM inference + chat/image UIs
│   ├── opencode/               #   OpenCode server (phone UI + multi-client API sandbox)
│   ├── torrenting/             #   VPN-protected media stack
│   ├── database/               #   PostgreSQL (CloudNativePG)
│   ├── memos/                  #   Note-taking
│   ├── mirotalkc2c/            #   WebRTC video conferencing
│   ├── coturn/                 #   TURN/STUN relay for WebRTC
│   ├── gaming/                 #   Game-server sandbox (Docker-in-Docker)
│   ├── hk-mahjong/             #   Hong Kong mahjong (static wasm)
│   ├── monorepo-platform/      #   Runko (maas-dev): runkod, web, Zoekt, git PVC
│   ├── cloudflared/            #   Cloudflare Tunnel (external access)
│   ├── terraform-state/        #   MinIO S3 backend for Terraform state
│   ├── amd-gpu-device-plugin/  #   AMD GPU scheduling
│   └── devbox/                 #   Strix Halo agent SSH devbox
├── argocd/                     # Argo CD Application definitions
│   ├── app-of-apps.yaml        #   Root Application
│   ├── apps/                   #   App Applications (torrenting, opencode, cluster-resources)
│   └── infrastructure/         #   Infrastructure Applications (Helm-based)
├── cluster/                    # Cluster-wide resources (Kustomize)
│   ├── persistent-volumes.yaml #   NFS PVs and PVCs
│   ├── storage-classes.yaml    #   local-storage StorageClass
│   ├── rbac.yaml               #   ClusterRoleBindings
│   └── prometheus-pv.yaml      #   Local PV for Prometheus
├── infrastructure/             # Helm values for infrastructure
│   ├── argocd/                 #   Argo CD
│   ├── ingress-nginx/          #   Ingress controller
│   ├── longhorn/               #   Distributed block storage
│   ├── metallb/                #   Bare-metal load balancer (+ CRs in resources/)
│   ├── monitoring/             #   kube-prometheus-stack (+ Grafana ingress)
│   └── nfs-provisioner/        #   NFS dynamic provisioner
├── scripts/                    # Operational scripts
│   ├── bootstrap-argocd.sh     #   Initial Argo CD installation
│   └── backup-postgres.sh      #   PostgreSQL backup
├── talos/                      # Talos machine configs (reference only, not Argo-managed)
├── .sops.yaml                  # SOPS encryption rules
└── key.txt                     # Age private key (NEVER committed, in .gitignore)
```

## How It Works

### Argo CD App-of-Apps

Argo CD watches this repo and automatically syncs cluster state from Git.

```
app-of-apps (argocd/app-of-apps.yaml)
├── argocd/apps/*            → directory apps (Kustomize): everything under apps/ and cluster/
└── argocd/infrastructure/*  → Helm components (multi-source: upstream chart + this repo's values)
```

See [Components](#components) for the full list.

**Plain-manifest apps** (torrenting, opencode, cluster-resources) use Kustomize with `kustomization.yaml` files that enumerate all resources.

**Infrastructure apps** use Helm charts with values stored in `infrastructure/<name>/values.yaml`. Argo CD uses multi-source Applications to reference both the upstream Helm chart and the values file from this repo.

### Sync Policies

- **selfHeal: true** on all apps -- manual `kubectl edit` changes get reverted automatically
- **prune: false** on workload apps -- removing a file from Git won't delete the resource (safety net)
- **prune: true** only on app-of-apps -- removing an Application YAML from `argocd/` deletes the Application

### Making Changes

1. Edit manifests or Helm values in this repo
2. Commit and push to `main`
3. Argo CD syncs automatically within seconds (see below)
4. Verify in Argo CD UI at http://argocd.k8s.home

### Fast Refresh via Git Hook

A local `post-commit` Git hook notifies Argo CD to refresh immediately after every commit, bypassing the default 3-minute polling interval. This uses a long-lived API token stored in `.argocd-token` (gitignored).

**How it works:** On each `git commit`, the hook sends a hard-refresh request to `http://argocd.k8s.home/api/v1/applications/app-of-apps`, which triggers Argo CD to re-fetch the repo and re-render all child Applications.

> **Note:** Argo CD syncs from the **remote** repo, so always `git push` before or right after committing for the refresh to pick up your changes.

**Setup on a new machine:**

```bash
# 1. Generate an API token (requires argocd CLI or curl)
ARGOCD_PASSWORD=$(kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d)
SESSION=$(curl -s http://argocd.k8s.home/api/v1/session \
  -H "Content-Type: application/json" \
  -d "{\"username\":\"admin\",\"password\":\"$ARGOCD_PASSWORD\"}" | python3 -c "import sys,json; print(json.load(sys.stdin)['token'])")
curl -s http://argocd.k8s.home/api/v1/account/admin/token \
  -H "Authorization: Bearer $SESSION" \
  -H "Content-Type: application/json" \
  -d '{"name":"git-hook"}' | python3 -c "import sys,json; print(json.load(sys.stdin)['token'])" > .argocd-token

# 2. The hook is already in .git/hooks/post-commit (created during bootstrap)
```

## Secret Management

Secrets are encrypted with [SOPS](https://github.com/getsops/sops) using [age](https://github.com/FiloSottile/age) encryption.

### Encrypted files

| File | Contents |
|---|---|
| `apps/torrenting/postgres/secret.yaml` | PostgreSQL credentials |
| `apps/torrenting/qbittorrent/secret.yaml` | ProtonVPN WireGuard config |
| `apps/opencode/secret.yaml` | OpenCode server basic auth, GitHub App key, optional LLM tokens |

### How it works

- `.sops.yaml` defines encryption rules: any file matching `*secret*.yaml` has its `data`/`stringData` fields encrypted
- The age private key (`key.txt`) is stored as a Kubernetes Secret (`sops-age`) in the `argocd` namespace
- Argo CD's repo-server uses [KSOPS](https://github.com/viaduct-ai/kustomize-sops) to decrypt secrets during kustomize builds
- Each directory with encrypted secrets has a `secret-generator.yaml` (KSOPS generator) referenced from `kustomization.yaml`

### Editing secrets

```bash
# Decrypt and edit in-place (requires key.txt)
SOPS_AGE_KEY_FILE=./key.txt sops apps/opencode/secret.yaml

# Encrypt a new secret file
SOPS_AGE_KEY_FILE=./key.txt sops -e -i path/to/new-secret.yaml
```

**Never commit unencrypted secrets.** The `.gitignore` excludes `key.txt` and `*.dec.yaml`.

## Components

### Applications (`apps/`)

| App | Purpose |
|---|---|
| ai-inference | Local LLM (HIPFire) with Open WebUI, ComfyUI, and a mode switcher |
| opencode | OpenCode `web` — DinD coding sandbox, OpenAPI multi-client; HTTP Basic Auth (CLI-friendly) |
| torrenting | VPN-protected media stack: qBittorrent (+ gluetun), Prowlarr, Radarr, Sonarr, Audiobookshelf |
| database | PostgreSQL cluster (CloudNativePG) backing app workloads |
| memos | Lightweight self-hosted note-taking |
| mirotalkc2c | Peer-to-peer WebRTC video conferencing |
| coturn | TURN/STUN relay that makes WebRTC work across NAT |
| gaming | Docker-in-Docker sandbox for game servers |
| hk-mahjong | Hong Kong mahjong: production on mahjongbirdy.com, dev on dev.mahjongbirdy.com |
| cloudflared | Cloudflare Tunnel exposing select services externally behind CF Access |
| terraform-state | MinIO (S3-compatible) backend for Terraform state |
| amd-gpu-device-plugin | Advertises AMD GPUs to the scheduler for the inference workloads |
| monorepo-platform | Runko (`maas-dev`): runkod, web UI, Zoekt, git-storage PVC; database on shared `platform-postgres` |
| devbox | Strix Halo (`talos-gpu-01`) agent SSH devbox for Claude Code, Codex, and Go/Node builds |

### Infrastructure (`infrastructure/`, Helm)

| Component | Purpose |
|---|---|
| Argo CD | GitOps controller — reconciles the whole cluster from this repo |
| ingress-nginx | Cluster ingress controller (`*.k8s.home`) |
| cert-manager | Issues and renews TLS certificates |
| MetalLB | Bare-metal LoadBalancer (LAN address pool) |
| Longhorn | Distributed block storage (Talos workers only) |
| nfs-provisioner | Dynamic PV provisioning from the NFS server |
| CloudNativePG | PostgreSQL operator |
| kube-prometheus-stack | Prometheus + Grafana monitoring and alerting |
| Rancher | Cluster management UI |
| ARC controller | GitHub Actions runner scale set controller (`arc-systems`) |
| ARC scale set | `hk-mahjong-runners` for saxocellphone/hk-mahjong CI (`arc-runners`; runner pods on `talos-gpu-01`) |

Internal services are reachable at `*.k8s.home`; a subset is exposed externally through the Cloudflare Tunnel.

## Storage

- **nfs-client** (default StorageClass) -- NFS volumes on the LAN NFS server
- **longhorn** -- Distributed block storage on iSCSI-enabled Talos workers (talos-gcx-zwd, talos-worker-pve191-01, talos-gpu-01)
- **local-storage** -- Node-pinned local volumes

## Bootstrapping

For a fresh cluster or to reinstall Argo CD:

```bash
# 1. Ensure key.txt is in the repo root
# 2. Run the bootstrap script
./scripts/bootstrap-argocd.sh

# 3. Get the admin password
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d
```

The bootstrap script:
1. Adds the Argo CD Helm repo
2. Installs Argo CD with values from `infrastructure/argocd/values.yaml`
3. Creates the `sops-age` secret from `key.txt`
4. Applies the `app-of-apps.yaml` root Application
5. Argo CD then discovers and syncs all other Applications automatically

## Talos Machine Configs

The `talos/` directory contains Talos Linux machine configurations for reference. These are **not managed by Argo CD** -- Talos has its own lifecycle via `talosctl`.

| File | Purpose |
|---|---|
| controlplane.yaml | Control plane node config |
| worker.yaml | Base worker node config |
| longhorn-worker-patch.yaml | Patch to enable iSCSI + Longhorn extensions |
| longhorn-disk-patch-gcx.yaml | Dedicated Longhorn disk for talos-gcx-zwd |
| longhorn-disk-patch-pik.yaml | Dedicated Longhorn disk for talos-pik-q76 |
| longhorn-schematic.yaml | Talos schematic with extensions |
| watchdog-patch-gpu.yaml | Hardware watchdog for talos-gpu-01 (5 minute timeout) |

## Adding a New Application

1. Create a directory under `apps/<name>/` with your manifests
2. Add a `kustomization.yaml` listing all resources
3. If the app has secrets: encrypt them with SOPS, add `secret-generator.yaml` KSOPS generators
4. Create an Argo CD Application definition in `argocd/apps/<name>.yaml`
5. Commit and push -- Argo CD picks it up via app-of-apps

## Adding a New Helm-based Infrastructure Component

1. Create `infrastructure/<name>/values.yaml` with Helm value overrides
2. Create an Argo CD Application definition in `argocd/infrastructure/<name>.yaml` with:
   - `source.repoURL` pointing to the upstream Helm chart repo
   - `source.helm.valueFiles` referencing the values file via `$values` ref
   - A second source pointing to this Git repo with `ref: values`
3. Commit and push

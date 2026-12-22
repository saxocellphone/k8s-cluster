#!/bin/bash
# Re-issue the admin client certificate in ./kubeconfig and ~/.kube/config when
# it is within RENEW_DAYS of expiry. Signs with the SOPS-encrypted cluster CA in
# talos/controlplane.yaml, so it needs key.txt but not talosctl.
#
#   scripts/renew-kubeconfig.sh            renew if needed
#   scripts/renew-kubeconfig.sh --install  also run daily via a systemd user timer
set -euo pipefail
umask 077

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SOPS_AGE_KEY_FILE="$repo/key.txt"
export PATH="$PATH:$HOME/.local/bin"
RENEW_DAYS=${RENEW_DAYS:-60}

if [[ ${1:-} == --install ]]; then
  units="$HOME/.config/systemd/user"
  mkdir -p "$units"
  printf '[Unit]\nDescription=Renew homelab kubeconfig certificate\n\n[Service]\nType=oneshot\nExecStart=%s\n' \
    "$repo/scripts/renew-kubeconfig.sh" > "$units/renew-kubeconfig.service"
  printf '[Unit]\nDescription=Daily kubeconfig renewal check\n\n[Timer]\nOnCalendar=daily\nPersistent=true\n\n[Install]\nWantedBy=timers.target\n' \
    > "$units/renew-kubeconfig.timer"
  systemctl --user daemon-reload
  systemctl --user enable --now renew-kubeconfig.timer
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ca() { sops -d --extract "[\"cluster\"][\"ca\"][\"$1\"]" "$repo/talos/controlplane.yaml" | base64 -d; }

for cfg in "$repo/kubeconfig" "$HOME/.kube/config"; do
  [[ -f $cfg ]] || continue
  # leave kubeconfigs for other clusters alone
  trusted=$(kubectl --kubeconfig="$cfg" config view --raw --minify -o jsonpath='{.clusters[0].cluster.certificate-authority-data}' | base64 -d)
  [[ $trusted == "$(ca crt)" ]] || continue
  if kubectl --kubeconfig="$cfg" config view --raw --minify -o jsonpath='{.users[0].user.client-certificate-data}' |
    base64 -d | openssl x509 -noout -checkend $((RENEW_DAYS * 86400)) >/dev/null; then
    continue
  fi
  openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$tmp/key"
  openssl req -new -key "$tmp/key" -subj "/O=system:masters/CN=admin" -out "$tmp/csr"
  printf 'keyUsage=critical,digitalSignature\nextendedKeyUsage=clientAuth\n' > "$tmp/ext"
  openssl x509 -req -in "$tmp/csr" -CA <(ca crt) -CAkey <(ca key) -set_serial "0x$(openssl rand -hex 16)" \
    -days 365 -extfile "$tmp/ext" -out "$tmp/crt" 2>/dev/null
  user=$(kubectl --kubeconfig="$cfg" config view --minify -o jsonpath='{.contexts[0].context.user}')
  kubectl --kubeconfig="$cfg" config set-credentials "$user" \
    --client-certificate="$tmp/crt" --client-key="$tmp/key" --embed-certs=true
  echo "renewed $cfg"
done

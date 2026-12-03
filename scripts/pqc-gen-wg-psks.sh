#!/usr/bin/env bash
# Generate 256-bit WireGuard pre-shared keys (PSKs) for OpenWrt wg0 hub/spokes
# (ultrapooper <-> cudypooper, minipooper01, interpooper).
#
# WireGuard mixes each 256-bit PSK into the Noise_IKpsk2 handshake for
# post-quantum resistance with zero extra RAM/CPU on embedded routers.
set -euo pipefail

gen_psk() {
  if command -v wg >/dev/null 2>&1; then
    wg genpsk
  elif command -v openssl >/dev/null 2>&1; then
    openssl rand -base64 32
  else
    head -c 32 /dev/urandom | base64 -w0
    echo
  fi
}

cat <<EOF
# Paste these under the 'wireguard:' map in:
#   sops ~/dev/nix-config-private/secrets/openwrt.yaml
#
# Then apply the router patch and deploy UltraPooper + spokes together via nuci:
#   git -C ~/dev/nix-config-private apply ~/nix-config/scripts/nix-config-private-pqc.patch
#   nix flake update private
#   nix run .#router-deploy-ultrapooper
#   nix run .#router-deploy-cudypooper
#   nix run .#router-deploy-minipooper01
#   nix run .#router-deploy-interpooper

wireguard:
  cudypooper_psk: "$(gen_psk)"
  minipooper01_psk: "$(gen_psk)"
  interpooper_psk: "$(gen_psk)"
EOF

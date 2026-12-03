#!/usr/bin/env bash
# Post-quantum sops/age migration helper (ML-KEM-768 + X25519 via age 1.3+).
#
# Run this yourself AFTER deploying the Phase 1 `sops.nix` changes (which create
# /var/lib/sops-nix/pq-key.{txt,pub} on every NixOS host).
#
# Modes:
#   ./scripts/pqc-migrate-sops.sh              # Dry-run: collect keys, print proposed .sops.yaml
#   ./scripts/pqc-migrate-sops.sh --apply      # Write .sops.yaml + run `sops updatekeys -y`
#
# Offline hosts: harvested keys are cached in ~/.cache/pqc-sops-host-keys.tsv so
# you can re-run as laptops come online without losing previously gathered keys.
set -euo pipefail

PRIVATE_DIR="${PRIVATE_DIR:-$HOME/dev/nix-config-private}"
USER_AGE_FILE="${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
CACHE_FILE="${CACHE_FILE:-$HOME/.cache/pqc-sops-host-keys.tsv}"
APPLY=0

for arg in "$@"; do
  case "$arg" in
    --apply) APPLY=1 ;;
    -h|--help)
      sed -n '2,14p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      exit 2
      ;;
  esac
done

# Fleet NixOS hosts matching nix-config-private/.sops.yaml
HOSTS=(
  elitedex
  hierro
  tungsten
  blacktop
  butthead
  lenovix
  hispanas
  snuffles
  z-turn
  kr260
  falk1
  quicksilver
)

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || { echo "error: missing required command '$1'" >&2; exit 1; }
}
require_cmd age-keygen
require_cmd sops
require_cmd ssh

# 1. Ensure user has a native PQ key (`AGE-SECRET-KEY-PQ-1...`) in $USER_AGE_FILE.
mkdir -p "$(dirname "$USER_AGE_FILE")"
if [[ ! -f "$USER_AGE_FILE" ]] || ! grep -q '^AGE-SECRET-KEY-PQ-1' "$USER_AGE_FILE"; then
  echo "==> Generating user post-quantum age key (ML-KEM-768 + X25519) in $USER_AGE_FILE ..."
  tmp_key=$(mktemp)
  trap 'rm -f "$tmp_key"' EXIT
  age-keygen -pq -o "$tmp_key" >/dev/null
  chmod 0600 "$tmp_key"
  {
    [[ -f "$USER_AGE_FILE" ]] && echo
    cat "$tmp_key"
  } >> "$USER_AGE_FILE"
  chmod 0600 "$USER_AGE_FILE"
  rm -f "$tmp_key"
  trap - EXIT
fi

USER_PQ_PUB=$(grep '^AGE-SECRET-KEY-PQ-1' "$USER_AGE_FILE" | head -n1 | age-keygen -y)
if [[ ! "$USER_PQ_PUB" =~ ^age1pq1 ]]; then
  echo "error: failed to derive age1pq1... public key from $USER_AGE_FILE" >&2
  exit 1
fi
echo "User PQ recipient: $USER_PQ_PUB"

# 2. Load any previously cached host PQ keys and probe live hosts over NetBird SSH.
mkdir -p "$(dirname "$CACHE_FILE")"
declare -A HOST_KEYS=()
if [[ -f "$CACHE_FILE" ]]; then
  while IFS=$'\t' read -r h k; do
    [[ -n "${h:-}" && "${k:-}" =~ ^age1pq1 ]] && HOST_KEYS["$h"]="$k"
  done < "$CACHE_FILE"
fi

echo "==> Collecting /var/lib/sops-nix/pq-key.pub from NixOS hosts ..."
MISSING=()
for h in "${HOSTS[@]}"; do
  target="${h}.netbird.cloud"
  if [[ "$(hostname -s)" == "$h" ]] && [[ -r /var/lib/sops-nix/pq-key.pub ]]; then
    pub=$(tr -d '[:space:]' < /var/lib/sops-nix/pq-key.pub)
  else
    pub=$(ssh -o BatchMode=yes -o ConnectTimeout=4 "$target" 'cat /var/lib/sops-nix/pq-key.pub' 2>/dev/null | tr -d '[:space:]' || true)
  fi

  if [[ "$pub" =~ ^age1pq1 ]]; then
    HOST_KEYS["$h"]="$pub"
    echo "  [OK]     $h -> ${pub:0:32}..."
  elif [[ -n "${HOST_KEYS[$h]:-}" ]]; then
    echo "  [CACHED] $h -> ${HOST_KEYS[$h]:0:32}..."
  else
    echo "  [MISS]   $h (offline or Phase 1 not deployed yet)"
    MISSING+=("$h")
  fi
done

# Persist cache
: > "$CACHE_FILE"
for h in "${HOSTS[@]}"; do
  if [[ -n "${HOST_KEYS[$h]:-}" ]]; then
    printf '%s\t%s\n' "$h" "${HOST_KEYS[$h]}" >> "$CACHE_FILE"
  fi
done

if (( ${#MISSING[@]} > 0 )); then
  echo
  echo "WARNING: Missing PQ host keys for: ${MISSING[*]}"
  echo "Deploy Phase 1 to those hosts first, then re-run this script."
  if (( APPLY == 1 )); then
    echo "Refusing --apply while hosts are missing (would lock them out of secrets)." >&2
    exit 1
  fi
fi

# 3. Render the new PQ-only .sops.yaml
anchor_for() { echo "${1//-/_}_pq"; }

render_sops_yaml() {
  cat <<EOF
# Post-quantum hybrid recipients (ML-KEM-768 + X25519 via age 1.3+ / sops 3.13+).
# Managed with nix-config/scripts/pqc-migrate-sops.sh.
keys:
  # User PQ key (~/.config/sops/age/keys.txt)
  - &user_pq ${USER_PQ_PUB}

  # NixOS host PQ keys (/var/lib/sops-nix/pq-key.txt)
EOF
  for h in "${HOSTS[@]}"; do
    local a; a=$(anchor_for "$h")
    local k="${HOST_KEYS[$h]:-TODO_DEPLOY_PHASE1_ON_${h}}"
    printf '  - &%s %s\n' "$a" "$k"
  done

  cat <<'EOF'

creation_rules:
  # Shared secrets - used by both home-manager (user key) and system services (host keys)
  - path_regex: 'secrets/(openrouter|opencodego|zai)\.yaml$'
    age:
      - *user_pq
EOF
  for h in "${HOSTS[@]}"; do printf '      - *%s\n' "$(anchor_for "$h")"; done

  cat <<'EOF'

  # Home-manager secrets - user PQ key only
  - path_regex: 'secrets/(git-credentials-age|beets|music|atuin|silverbullet|work)\.yaml$'
    age:
      - *user_pq

  # Agent "sauce" (binary-encrypted markdown, user-only)
  - path_regex: 'secrets/agents\.md$'
    age:
      - *user_pq

  # Router-fleet secrets (nuci decrypts with user_pq; NixOS hosts also read wifi/netbird)
  - path_regex: 'secrets/(wifi|openwrt|netbird)\.yaml$'
    age:
      - *user_pq
EOF
  for h in "${HOSTS[@]}"; do printf '      - *%s\n' "$(anchor_for "$h")"; done

  cat <<'EOF'

  # System/host secrets (catch-all)
  - path_regex: 'secrets/.*$'
    age:
      - *user_pq
EOF
  for h in "${HOSTS[@]}"; do printf '      - *%s\n' "$(anchor_for "$h")"; done
}

echo
if (( APPLY == 0 )); then
  echo "=== DRY RUN: Proposed $PRIVATE_DIR/.sops.yaml ==="
  render_sops_yaml
  echo
  echo "Re-run with --apply once all hosts show [OK]/[CACHED] to write .sops.yaml and run 'sops updatekeys -y'."
  exit 0
fi

if [[ ! -d "$PRIVATE_DIR/secrets" ]]; then
  echo "error: $PRIVATE_DIR/secrets not found" >&2
  exit 1
fi

echo "==> Writing $PRIVATE_DIR/.sops.yaml ..."
render_sops_yaml > "$PRIVATE_DIR/.sops.yaml"

echo "==> Re-encrypting all secrets in $PRIVATE_DIR/secrets with ML-KEM-768 + X25519 recipients ..."
(
  cd "$PRIVATE_DIR"
  for f in secrets/*; do
    [[ -f "$f" ]] || continue
    echo "  updating keys: $f"
    sops updatekeys -y "$f"
  done
)

echo
echo "Done! Next steps:"
echo "  1. Review:  git -C $PRIVATE_DIR diff --stat"
echo "  2. Commit:  git -C $PRIVATE_DIR commit -am 'pqc: migrate sops recipients to ML-KEM-768 + X25519 (age1pq1)'"
echo "  3. Update flake input in nix-config: nix flake update private"
echo "  4. Deploy & verify all hosts decrypt cleanly."
echo "  5. Phase 2 lockdown: uncomment 'sops.age.sshKeyPaths = lib.mkForce [ ];' in flake-modules/system/sops.nix."

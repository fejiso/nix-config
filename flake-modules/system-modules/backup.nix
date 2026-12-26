{ ... }: {
  flake.modules.nixos.backup =
{ config, lib, pkgs, hostname, inputs, ... }:

with lib;

let
  cfg = config.services.backup;
  kopia = pkgs.kopia;
  openssl = "${pkgs.openssl}/bin/openssl";
  # Snapshot these trees on every host.
  snapshotPaths = "/home /var/lib";
  # Global retention applied by each client to its own snapshots.
  retentionPolicy = "--keep-daily 7 --keep-weekly 4 --keep-monthly 12 --keep-annual 10";
  # Short retention for /var/lib on every host — machine/service state churns
  # fast and isn't worth long-term history. Every keep-* knob must be zeroed
  # explicitly, otherwise unset fields inherit the long-term global policy.
  varLibRetention = "--keep-latest 0 --keep-hourly 0 --keep-daily 7 --keep-weekly 0 --keep-monthly 0 --keep-annual 0";
  # Ignore-pattern flags built from services.backup.ignore (empty when unset).
  ignoreArgs = concatMapStringsSep " " (p: "--add-ignore " + escapeShellArg p) cfg.ignore;
  # Deterministic backup time from hostname hash — spreads hosts across
  # the day so they don't all hammer the server at midnight.
  hexMap = { "0"=0; "1"=1; "2"=2; "3"=3; "4"=4; "5"=5; "6"=6; "7"=7;
             "8"=8; "9"=9; "a"=10; "b"=11; "c"=12; "d"=13; "e"=14; "f"=15; };
  hexToInt = h: builtins.foldl' (acc: c: acc * 16 + hexMap.${c}) 0
    (lib.stringToCharacters h);
  hashMinutes = lib.mod (hexToInt (builtins.substring 0 8
    (builtins.hashString "sha256" hostname))) 1440;
  backupHour   = lib.fixedWidthString 2 "0" (toString (hashMinutes / 60));
  backupMinute = lib.fixedWidthString 2 "0" (toString (lib.mod hashMinutes 60));
in {
  options.services.backup = {
    enable = mkEnableOption "Kopia backup service";

    server = mkEnableOption "Kopia repository server role";

    repoPath = mkOption {
      type = types.str;
      default = "/var/lib/kopia-repo";
      description = "Location of the Kopia repository on the server (local path)";
    };

    serverAddress = mkOption {
      type = types.str;
      default = "https://butthead.netbird.cloud:51515";
      description = "Address of the Kopia server (used by remote clients over netbird)";
    };

    serverFingerprint = mkOption {
      type = types.str;
      default = "";
      description = ''
        SHA256 fingerprint of the Kopia server's TLS certificate (hex, no
        colons), as printed on server startup and written to
        <repoPath>/server-fingerprint. Required by remote clients to pin the
        server cert (kopia pins the fingerprint, so no hostname validation).
        Set once globally (system/base.nix) after the server's cert stabilises;
        it is a public value (embedded in the TLS cert).
      '';
    };

    clients = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = ''
        Hostnames of every NixOS host that backs up to this server (each is
        registered as backup-user@<hostname>). Server-only. Replaces the old
        NFS-shared known-clients/ auto-registration, which only worked for the
        handful of hosts that mounted the share.
      '';
    };

    ignore = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = ''
        Glob patterns to exclude from snapshots, applied to each client's global
        kopia policy (so they apply to every snapshot source). Patterns are
        matched relative to a source root — use a `**/` prefix to match at any
        depth, e.g. `"**/.cache"` or `"**/node_modules"`. Override per host.
      '';
    };
  };

  config = mkMerge [
    # Common — runs on every enabled host (server and remote clients).
    (mkIf cfg.enable {
      environment.systemPackages = [ kopia ];

      sops.secrets.kopia_repo_password = {
        sopsFile = "${inputs.private}/secrets/kopia.yaml";
        key = "repo_password";
      };
      sops.secrets.kopia_server_password = {
        sopsFile = "${inputs.private}/secrets/kopia.yaml";
        key = "server_password";
      };

      # Daily snapshot timer — applies to server-host and remote clients alike.
      systemd.timers.kopia-backup = {
        description = "Run Kopia backup daily";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "*-*-* ${backupHour}:${backupMinute}:00";
          Persistent = true;
          RandomizedDelaySec = "5m";
        };
      };
    })

    # Server role: run the kopia repository TCP server + register clients.
    (mkIf (cfg.enable && cfg.server) {
      systemd.tmpfiles.rules = [
        "d ${cfg.repoPath} 0755 root root -"
      ];

      # kopia-admin: run kopia against the server's DIRECT filesystem repo
      # (as root@<host> — the repo + maintenance owner), so admin operations
      # the backup-user-via-server context denies (maintenance, repository
      # change-password, repair, maintenance info) just work. Forwards args.
      environment.systemPackages =
        let
          kopiaAdmin = pkgs.writeShellScriptBin "kopia-admin" ''
            set -euo pipefail
            export KOPIA_PASSWORD="$(cat ${config.sops.secrets.kopia_repo_password.path})"
            exec ${kopia}/bin/kopia --config-file /var/lib/kopia/.config/kopia/repository.config "$@"
          '';
          kopiaDu = pkgs.writeShellScriptBin "kopia-du" ''
            set -euo pipefail
            export PATH="${lib.makeBinPath [ kopiaAdmin pkgs.coreutils ]}:$PATH"
            exec ${pkgs.python3}/bin/python3 ${../../scripts/kopia-du.py} \
              --kopia-cmd "${kopiaAdmin}/bin/kopia-admin" \
              --repo-config /var/lib/kopia/.config/kopia/repository.config \
              "$@"
          '';
        in [
          kopiaAdmin
          kopiaDu
        ];

      systemd.services.kopia-server = {
        description = "Kopia Repository Server";
        wantedBy = [ "multi-user.target" ];
        after = [ "sops-nix.service" "systemd-tmpfiles-setup.service" ];
        path = [ kopia pkgs.openssl ];
        serviceConfig = {
          Type = "simple";
          Restart = "always";
          RestartSec = "10";
          CacheDirectory = "kopia";
          StateDirectory = "kopia";
          MemoryHigh = "12G";
          MemoryMax = "16G";
        };
        environment = {
          HOME = "/var/lib/kopia";
          # Keep Go heap bounded during large index/manifest scans on busy hosts.
          GOMEMLIMIT = "10GiB";
          GOGC = "40";
          # Only ignores rewrite errors on already-deleted (ci.Deleted) tombstones
          # whose old short pack is missing, while still failing on live contents.
          KOPIA_IGNORE_MAINTENANCE_REWRITE_ERROR = "true";
        };
        script = ''
          export KOPIA_PASSWORD="$(cat ${config.sops.secrets.kopia_repo_password.path})"

          if [ ! -f "$HOME/.config/kopia/repository.config" ]; then
            if [ -f "${cfg.repoPath}/kopia.repository.f" ]; then
              echo "Found existing repository at ${cfg.repoPath}, connecting..."
              ${kopia}/bin/kopia repository connect filesystem --path ${cfg.repoPath}
            else
              echo "Creating new repository at ${cfg.repoPath}..."
              ${kopia}/bin/kopia repository create filesystem --path ${cfg.repoPath}
            fi
          fi

          CERT_FILE="$HOME/.config/kopia/server.crt"
          KEY_FILE="$HOME/.config/kopia/server.key"
          mkdir -p "$(dirname "$CERT_FILE")"
          if [ ! -f "$CERT_FILE" ]; then
            echo "Generating TLS certificate..."
            ${openssl} req -x509 -newkey rsa:4096 -keyout "$KEY_FILE" -out "$CERT_FILE" \
              -days 3650 -nodes -subj "/CN=${hostname}" \
              -addext "subjectAltName=DNS:${hostname},DNS:${hostname}.netbird.cloud"
          fi

          FINGERPRINT=$(${openssl} x509 -fingerprint -sha256 -noout -in "$CERT_FILE" | sed 's/.*=//;s/://g')
          echo "$FINGERPRINT" > ${cfg.repoPath}/server-fingerprint
          chmod 0644 ${cfg.repoPath}/server-fingerprint
          echo "Server fingerprint published: $FINGERPRINT"

          # Ensure this server host owns repository maintenance (kopia server
          # clients connect as backup-user@<host> and cannot run GC/maintenance).
          ${kopia}/bin/kopia maintenance set \
            --owner="root@${hostname}" \
            --enable-quick=true \
            --enable-full=true

          # Set repo-wide global policy (retention + ignores + mount boundary)
          # via the direct repo connection. All clients inherit these
          # automatically — they can't set global policies via the server.
          # --one-file-system=true prevents crossing NFS/bind/FUSE submounts
          # inside /home or /var/lib (e.g. elitedex ~/ROMs/ROMS -> 5.2T NFS,
          # butthead /var/lib/polystack-main).
          ${kopia}/bin/kopia policy set --global --clear-ignore
          ${kopia}/bin/kopia policy set --global \
            --one-file-system=true \
            --ignore-cache-dirs=true \
            --add-dot-ignore=.kopiaignore \
            ${retentionPolicy} ${ignoreArgs}

          # Per-source override: /var/lib on every client gets 1-week retention
          # (kept in sync with the clients list; each snapshot of /var/lib
          # prunes its own old snapshots against this policy).
          ${concatMapStringsSep "\n" (h: ''
            ${kopia}/bin/kopia policy set "backup-user@${h}:/var/lib" ${varLibRetention}
          '') cfg.clients}

          export KOPIA_SERVER_USERNAME="admin"
          export KOPIA_SERVER_PASSWORD="$(cat ${config.sops.secrets.kopia_server_password.path})"

          exec ${kopia}/bin/kopia server start --address 0.0.0.0:51515 \
            --tls-cert-file "$CERT_FILE" --tls-key-file "$KEY_FILE"
        '';
      };

      systemd.services.kopia-register-clients = {
        description = "Register Kopia backup clients";
        after = [ "kopia-server.service" "sops-nix.service" ];
        requires = [ "kopia-server.service" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        environment = {
          HOME = "/var/lib/kopia";
        };
        path = [ kopia pkgs.python3 pkgs.coreutils pkgs.gawk ];
        script = let
          ensureClient = h: ''
            echo "Syncing client user: ${h}"
            ${kopia}/bin/kopia server user set backup-user@${h} \
              --user-password-hash="$USER_HASH" \
              || ${kopia}/bin/kopia server user add backup-user@${h} \
                --user-password-hash="$USER_HASH"
          '';
          clientsList = concatStringsSep "\n" cfg.clients;
        in ''
          set -euo pipefail
          # Only write user manifests when the client roster or server password actually
          # changed — every `kopia server user set` creates a new manifest + index blob,
          # so re-running unconditionally floods the repo with thousands of index blobs.
          STAMP_FILE="/var/lib/kopia/.registered-clients.sha256"
          DESIRED_STAMP=$(
            {
              printf '%s\n' ${escapeShellArg clientsList}
              cat ${escapeShellArg config.sops.secrets.kopia_server_password.path}
            } | sha256sum | awk '{print $1}'
          )
          if [ -f "$STAMP_FILE" ] && [ "$(cat "$STAMP_FILE")" = "$DESIRED_STAMP" ]; then
            echo "Kopia client roster and server password unchanged; skipping user sync."
            exit 0
          fi

          export KOPIA_PASSWORD="$(cat ${config.sops.secrets.kopia_repo_password.path})"

          # Never put the plaintext client password on the kopia command line —
          # /proc/<pid>/cmdline is world-readable, so --user-password would leak
          # it to every local user. Instead, compute kopia's salted scrypt
          # user-hash in-memory (python reads the password from its environment,
          # which only root can inspect) and pass --user-password-hash. Format
          # (kopia internal/user/hash_password.go):
          # base64(json{passwordHashVersion:1,
          #   passwordHash: base64(salt[32] || scrypt-65536-8-1(pw, salt, 32))})
          USER_HASH=$(SERVER_PASS="$(cat ${config.sops.secrets.kopia_server_password.path})" \
            python3 -c '
          import base64, hashlib, json, os
          salt = os.urandom(32)
          key = hashlib.scrypt(os.environ["SERVER_PASS"].encode(), salt=salt,
                               n=65536, r=8, p=1, dklen=32, maxmem=2**28)
          print(base64.b64encode(json.dumps({
              "passwordHashVersion": 1,
              "passwordHash": base64.b64encode(salt + key).decode(),
          }).encode()).decode())
          ')
          ${concatMapStringsSep "\n" ensureClient cfg.clients}
          printf '%s\n' "$DESIRED_STAMP" > "$STAMP_FILE"
          chmod 0600 "$STAMP_FILE"
        '';
      };

      # Daily full repository maintenance + global snapshot expiration.
      # Crucial in `kopia server` deployments: clients connect via HTTPS as
      # restricted `backup-user@<host>` accounts (which cannot run repository
      # GC/maintenance, and offline/retired hosts never expire their own old
      # snapshots), while `kopia server start` itself does not run full GC
      # unless triggered as the direct repository maintenance owner.
      systemd.services.kopia-maintenance = {
        description = "Kopia Repository Expiration & Full Maintenance (GC)";
        after = [ "sops-nix.service" "kopia-server.service" ];
        wants = [ "kopia-server.service" ];
        environment = {
          HOME = "/var/lib/kopia";
          # Keep Go heap bounded during large index/manifest scans on busy hosts.
          GOMEMLIMIT = "10GiB";
          GOGC = "40";
          # Only ignores rewrite errors on already-deleted (ci.Deleted) tombstones
          # whose old short pack is missing, while still failing on live contents.
          KOPIA_IGNORE_MAINTENANCE_REWRITE_ERROR = "true";
        };
        path = [ kopia pkgs.curl ];
        serviceConfig = {
          Type = "oneshot";
          IOSchedulingClass = "idle";
          CPUSchedulingPolicy = "idle";
          MemoryHigh = "12G";
          MemoryMax = "16G";
        };
        script = ''
          set -euo pipefail
          export KOPIA_PASSWORD="$(cat ${config.sops.secrets.kopia_repo_password.path})"
          CFG="/var/lib/kopia/.config/kopia/repository.config"

          notify_failure() {
            local rc=$?
            local step="''${1:-unknown}"
            echo "kopia-maintenance FAILED at step '$step' (exit $rc)" >&2
            if [ -r ${escapeShellArg config.sops.secrets.pushover-app-token.path} ] && \
               [ -r ${escapeShellArg config.sops.secrets.pushover-user-key.path} ]; then
              ${pkgs.curl}/bin/curl -fsS --max-time 15 \
                --form-string "token=$(cat ${escapeShellArg config.sops.secrets.pushover-app-token.path})" \
                --form-string "user=$(cat ${escapeShellArg config.sops.secrets.pushover-user-key.path})" \
                --form-string "priority=1" \
                --form-string "title=Kopia GC/Maintenance Failed (${hostname})" \
                --form-string "message=kopia-maintenance.service failed during '$step' (exit $rc). Check: journalctl -u kopia-maintenance -n 80" \
                https://api.pushover.net/1/messages.json >/dev/null || true
            fi
            exit "$rc"
          }

          CURRENT_STEP="maintenance-set"
          trap 'notify_failure "$CURRENT_STEP"' ERR

          echo "Ensuring maintenance owner is root@${hostname}..."
          ${kopia}/bin/kopia --config-file "$CFG" maintenance set \
            --owner="root@${hostname}" \
            --enable-quick=true \
            --enable-full=true

          CURRENT_STEP="snapshot-expire"
          echo "Expiring snapshots across all hosts against retention policies..."
          ${kopia}/bin/kopia --config-file "$CFG" snapshot expire --all --delete

          CURRENT_STEP="maintenance-run-quick"
          echo "Running Kopia quick maintenance (epoch index compaction)..."
          ${kopia}/bin/kopia --config-file "$CFG" maintenance run --quick

          CURRENT_STEP="maintenance-run-full"
          echo "Running Kopia full maintenance (snapshot GC + pack compaction + blob deletion)..."
          ${kopia}/bin/kopia --config-file "$CFG" maintenance run --full

          CURRENT_STEP="snapshot-verify"
          echo "Verifying all live snapshot trees & content index entries..."
          ${kopia}/bin/kopia --config-file "$CFG" snapshot verify --parallel=8

          CURRENT_STEP="index-bloat-check"
          INDEX_COUNT="$(${kopia}/bin/kopia --config-file "$CFG" index list | wc -l)"
          echo "Active index blobs after full maintenance: $INDEX_COUNT"
          if [ "$INDEX_COUNT" -gt 500 ]; then
            echo "ERROR: Index blob count ($INDEX_COUNT > 500) indicates epoch compaction is not converging!" >&2
            false
          fi
        '';
      };

      systemd.timers.kopia-maintenance = {
        description = "Run Kopia repository expiration and full GC daily";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "*-*-* 04:30:00";
          Persistent = true;
          RandomizedDelaySec = "15m";
        };
      };

      networking.firewall.allowedTCPPorts = [ 51515 ];
    })

    # Server-host client: back this box up via localhost, bypassing netbird/NFS.
    # Reads the fingerprint from the local repo file (written by kopia-server),
    # so it tracks the cert automatically — no baked fingerprint needed here.
    (mkIf (cfg.enable && cfg.server) {
      systemd.services.kopia-backup = {
        description = "Kopia Backup Snapshot (server host)";
        after = [ "sops-nix.service" "kopia-server.service" ];
        wants = [ "kopia-server.service" ];
        environment = {
          HOME = "/root";
          KOPIA_LOG_DIR = "/var/log/kopia";
        };
        serviceConfig.LogsDirectory = [ "kopia" ];
        path = [ kopia ];
        script = ''
          export KOPIA_PASSWORD="$(cat ${config.sops.secrets.kopia_server_password.path})"

          FINGERPRINT_FILE="${cfg.repoPath}/server-fingerprint"
          for i in $(seq 1 60); do
            [ -f "$FINGERPRINT_FILE" ] && break
            echo "Waiting for server fingerprint... (attempt $i/60)"
            sleep 5
          done
          if [ ! -f "$FINGERPRINT_FILE" ]; then
            echo "Server fingerprint not found at $FINGERPRINT_FILE. Is the kopia server running?"
            exit 1
          fi
          FINGERPRINT=$(cat "$FINGERPRINT_FILE")

          if ! ${kopia}/bin/kopia repository status >/dev/null 2>&1; then
            echo "Kopia not connected. Attempting to connect to localhost..."
            for i in $(seq 1 12); do
              echo "Connecting to https://localhost:51515 (attempt $i/12)"
              if ${kopia}/bin/kopia repository connect server \
                --url https://localhost:51515 \
                --server-cert-fingerprint "$FINGERPRINT" \
                --override-hostname "$(hostname)" \
                --override-username "backup-user"; then
                break
              fi
              echo "Connection failed — waiting for user registration..."
              sleep 30
            done
            if ! ${kopia}/bin/kopia repository status >/dev/null 2>&1; then
              echo "Failed to connect after retries."
              exit 1
            fi
          fi

          echo "Starting kopia snapshot: ${snapshotPaths}"

          START_TIME=$(date +%s)
          ( while true; do
              sleep 600
              echo "[heartbeat] still snapshotting - $(( ($(date +%s) - START_TIME) / 60 ))min elapsed"
            done ) &
          HEARTBEAT_PID=$!
          trap 'kill "$HEARTBEAT_PID" 2>/dev/null || true' EXIT

          ${kopia}/bin/kopia --log-level=warning snapshot create ${snapshotPaths}
          SNAPSHOT_EXIT=$?

          kill "$HEARTBEAT_PID" 2>/dev/null || true
          trap - EXIT

          if [ $SNAPSHOT_EXIT -ne 0 ]; then
            echo "Snapshot FAILED (exit $SNAPSHOT_EXIT)"
            exit $SNAPSHOT_EXIT
          fi

          echo "Snapshot complete"
        '';
      };
    })

    # Remote clients: back up via the kopia server over netbird, pinning the
    # server cert by the fingerprint from config (services.backup.serverFingerprint).
    (mkIf (cfg.enable && !cfg.server) {
      systemd.services.kopia-backup = {
        description = "Kopia Backup Snapshot";
        after = [ "sops-nix.service" ];
        environment = {
          HOME = "/root";
          KOPIA_LOG_DIR = "/var/log/kopia";
        };
        serviceConfig.LogsDirectory = [ "kopia" ];
        path = [ kopia ];
        script = ''
          export KOPIA_PASSWORD="$(cat ${config.sops.secrets.kopia_server_password.path})"

          if [ -z "${cfg.serverFingerprint}" ]; then
            echo "services.backup.serverFingerprint is empty — set it (in system/base.nix) to the kopia server's TLS fingerprint." >&2
            exit 1
          fi

          if ! ${kopia}/bin/kopia repository status >/dev/null 2>&1; then
            echo "Kopia not connected. Attempting to connect to ${cfg.serverAddress}..."
            for i in $(seq 1 12); do
              echo "Connecting (attempt $i/12)"
              if ${kopia}/bin/kopia repository connect server \
                --url ${cfg.serverAddress} \
                --server-cert-fingerprint "${cfg.serverFingerprint}" \
                --override-hostname "$(hostname)" \
                --override-username "backup-user"; then
                break
              fi
              echo "Connection failed — waiting for server to register our user..."
              sleep 30
            done
            if ! ${kopia}/bin/kopia repository status >/dev/null 2>&1; then
              echo "Failed to connect after retries."
              exit 1
            fi
          fi

          echo "Starting kopia snapshot: ${snapshotPaths}"

          START_TIME=$(date +%s)
          ( while true; do
              sleep 600
              echo "[heartbeat] still snapshotting - $(( ($(date +%s) - START_TIME) / 60 ))min elapsed"
            done ) &
          HEARTBEAT_PID=$!
          trap 'kill "$HEARTBEAT_PID" 2>/dev/null || true' EXIT

          ${kopia}/bin/kopia --log-level=warning snapshot create ${snapshotPaths}
          SNAPSHOT_EXIT=$?

          kill "$HEARTBEAT_PID" 2>/dev/null || true
          trap - EXIT

          if [ $SNAPSHOT_EXIT -ne 0 ]; then
            echo "Snapshot FAILED (exit $SNAPSHOT_EXIT)"
            exit $SNAPSHOT_EXIT
          fi

          echo "Snapshot complete"
        '';
      };
    })
  ];
}
;
}

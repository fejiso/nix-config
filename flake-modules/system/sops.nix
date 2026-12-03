{ ... }: {
  flake.modules.nixos.cli =
{ inputs, lib, config, pkgs, ... }:
let
  hasUsersSecretFile = builtins.pathExists "${inputs.private}/secrets/users.yaml";
  pqKeyFile = "/var/lib/sops-nix/pq-key.txt";
  pqPubFile = "/var/lib/sops-nix/pq-key.pub";
in
{
  imports = [ inputs.sops-nix.nixosModules.sops ];

  # Phase 1 post-quantum migration (ML-KEM-768 + X25519 via age 1.3+):
  # Each host auto-generates a native PQ keypair at /var/lib/sops-nix/pq-key.txt
  # and exports its public `age1pq1...` recipient to /var/lib/sops-nix/pq-key.pub.
  # Classical SSH host-key fallback (`sops.age.sshKeyPaths`) remains enabled until
  # `scripts/pqc-migrate-sops.sh --apply` re-keys nix-config-private and every host
  # is verified; then set `sops.age.sshKeyPaths = lib.mkForce [ ];` for Phase 2.
  sops = {
    validateSopsFiles = false;

    age = {
      keyFile = pqKeyFile;
      generateKey = true;
    };

    secrets = {
      netbird-setup-key = {
        sopsFile = "${inputs.private}/secrets/netbird.yaml";
        key = "netbird_setup_key";
      };

      nordvpn-credentials = {
        sopsFile = "${inputs.private}/secrets/nordvpn.yaml";
        key = "credentials";
        mode = "0444";  # Make it readable by all so podman containers can access it
      };

      pushover-app-token = {
        sopsFile = "${inputs.private}/secrets/pushover.yaml";
        key = "app_token";
      };

      pushover-user-key = {
        sopsFile = "${inputs.private}/secrets/pushover.yaml";
        key = "user_key";
      };

      openclaw-gateway-token = {
        sopsFile = "${inputs.private}/secrets/openclaw.yaml";
        key = "gateway_token";
        mode = "0444";
      };

      openrouter-api-key = {
        sopsFile = "${inputs.private}/secrets/openrouter.yaml";
        key = "openrouter_api_key";
        mode = "0444";
      };

      opencodego-api-key = {
        sopsFile = "${inputs.private}/secrets/opencodego.yaml";
        key = "opencodego_api_key";
        mode = "0444";
      };

      kimi-api-key = {
        sopsFile = "${inputs.private}/secrets/kimi.yml";
        key = "kimi_api";
        mode = "0444";
      };

      paperless-secret-key = {
        sopsFile = "${inputs.private}/secrets/paperless.yaml";
        key = "secret_key";
        mode = "0444";
      };

      nix-builder-key = {
        sopsFile = "${inputs.private}/secrets/nix-builder.yaml";
        key = "private_key";
        owner = "nix-ssh";
        mode = "0400";
      };

      wifi-secrets = {
        sopsFile = "${inputs.private}/secrets/wifi.yaml";
        key = "";
        mode = "0400";
        # The sync unit is `wantedBy iwd.service`, so without this a wifi.yaml
        # edit + `nixos-rebuild switch` changes nothing: iwd isn't restarted
        # and the oneshot sync never re-runs. sops-nix restarts the sync when
        # the decrypted content actually changes at activation.
        restartUnits = [ "iwd-secrets-sync.service" ];
      };
    } // lib.optionalAttrs hasUsersSecretFile {
      z-247-password-hash = {
        sopsFile = "${inputs.private}/secrets/users.yaml";
        key = "z-247_password_hash";
        neededForUsers = true;
      };
    };
  };

  # Override sops-nix's default `generate-age-key` activation script (which runs
  # classical `age-keygen`) to generate a post-quantum hybrid ML-KEM-768 + X25519
  # keypair (`age-keygen -pq`) and publish the public `age1pq1...` recipient.
  system.activationScripts.generate-age-key = lib.mkForce (
    lib.stringAfter [ ] ''
      mkdir -p /var/lib/sops-nix
      chmod 0755 /var/lib/sops-nix
      if [[ ! -f ${lib.escapeShellArg pqKeyFile} ]]; then
        echo "generating machine-specific post-quantum age key (ML-KEM-768 + X25519)..."
        ${pkgs.age}/bin/age-keygen -pq -o ${lib.escapeShellArg pqKeyFile}
        chmod 0600 ${lib.escapeShellArg pqKeyFile}
      fi
      if [[ ! -f ${lib.escapeShellArg pqPubFile} ]]; then
        ${pkgs.age}/bin/age-keygen -y ${lib.escapeShellArg pqKeyFile} > ${lib.escapeShellArg pqPubFile}
        chmod 0644 ${lib.escapeShellArg pqPubFile}
      fi
    ''
  );
}
;
}

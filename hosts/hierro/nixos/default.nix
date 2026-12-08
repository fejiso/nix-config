{
  inputs,
  outputs,
  lib,
  config,
  pkgs,
  hostname,
  ...
}: {
  imports = [
    ./hardware-configuration.nix
    ./forgejo.nix
    ./n8n.nix
    ./nats.nix
    ./metrics.nix
    ./polystack.nix
  ];

  # Boot configuration
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.initrd.compressor = "xz";
  
  # Disable desktop/wayland services for server
  services.xserver.enable = lib.mkForce false;
  services.displayManager.sddm.enable = lib.mkForce false;
  services.pulseaudio.enable = lib.mkForce false;
  services.pipewire.enable = lib.mkForce false;
  
  # Network configuration
  networking.hostName = "hierro";

  # AMD Ryzen 9 3900 (Zen 2)
  hardware.cpu.tune = {
    cpu = "znver2";
    group = "x86-64-v3";
  };

  # Static IPv6 — Hetzner doesn't do SLAAC/DHCPv6; address lives in
  # secrets/network.yaml (sops) and is applied to enp41s0 after sops-nix runs.
  networking.interfaces.enp41s0.useDHCP = true; # Keep IPv4 DHCP working (interface exits NetworkManager)

  sops.secrets.hierro-ipv6 = {
    sopsFile = "${inputs.private}/secrets/network.yaml";
    key = "hierro/ipv6";
  };

  systemd.services.hierro-static-ipv6 = {
    description = "Configure Hetzner static IPv6 on enp41s0 from sops";
    after = [ "network-online.target" "sops-nix.service" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      addr=$(cat ${config.sops.secrets.hierro-ipv6.path})
      ${pkgs.iproute2}/bin/ip -6 addr replace "$addr" dev enp41s0
      ${pkgs.iproute2}/bin/ip -6 route replace default via fe80::1 dev enp41s0
    '';
  };

  # Enable development tools and aarch64 emulation
  development.enable = true;

  # Override SSH settings for server access
  services.openssh.settings = {
    PermitRootLogin = lib.mkForce "yes";
    PasswordAuthentication = lib.mkForce true;
    KbdInteractiveAuthentication = lib.mkForce true;
  };
  
  # Mount hispanas bcachefs pool at /mnt/hispanas over NetBird
  services.nfs-mounts.hispanas.enable = true;

  # Tdarr worker node (native NixOS service)
  services.tdarr-worker = {
    enable = true;
  };

  # OpenClaw AI assistant. Baseline = OpenCode Zen free models (key from
  # secrets/opencodego.yaml), OpenRouter deepseek-v4-flash as fallback; talk to
  # it via Telegram (bot token in secrets/openclaw.yaml).
  services.openclaw = {
    enable = true;
    port = 3080;
    dataDir = "/var/lib/openclaw";
    model = "opencode/big-pickle";
    modelFallbacks = [
      "opencode/nemotron-3-ultra-free"
      "openrouter/deepseek/deepseek-v4-flash"
    ];
    telegram.enable = true;
    # TODO: numeric Telegram user ID allowed to DM the bot (from @userinfobot)
    telegram.allowFrom = [ 000000000 ];
  };

  # Silverbullet runs as z-247's systemd USER service (see hosts/hierro/home);
  # keep the user manager alive on this headless host and open the port on the
  # netbird mesh only.
  systemd.services.enable-linger-z-247 = {
    description = "Enable lingering for z-247";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.systemd}/bin/loginctl enable-linger z-247";
    };
  };
  networking.firewall.interfaces.wt0.allowedTCPPorts = [ 3004 8888 10222 ]; # silverbullet (user service), atuin, taskchampion

  # Atuin sync server for the personal fleet. Clients get the address from the
  # global default in flake-modules/home/shell.nix; only reachable on the
  # netbird mesh (firewall opens 8888 on wt0 only).
  services.atuin = {
    enable = true;
    host = "0.0.0.0";
    port = 8888;
    # Personal single-user server; needed so each host can register its account.
    openRegistration = true;
    # Default: local postgres (database.createLocally = true).
  };

  # TaskChampion sync server for Taskwarrior 3 across the fleet + Android Fatto.
  # Exposed publicly at https://taskchampion.<meshDomain> (TLS terminated
  # directly on hierro via nginx + production LE, mirroring n8n.nix) and pinned
  # strictly to the sops-managed client_id UUID via --allow-client-id.
  services.taskchampion-sync-server = {
    enable = true;
    host = "0.0.0.0";
    port = 10222;
  };

  sops.secrets.taskwarrior-client-id =
    lib.mkIf (builtins.pathExists "${inputs.private}/secrets/taskwarrior.yaml") {
      sopsFile = "${inputs.private}/secrets/taskwarrior.yaml";
      key = "client_id";
    };

  systemd.services.taskchampion-sync-server =
    let
      tcfg = config.services.taskchampion-sync-server;
      hasSecret = builtins.pathExists "${inputs.private}/secrets/taskwarrior.yaml";
    in
    lib.mkIf hasSecret {
      after = [ "sops-nix.service" ];
      serviceConfig = {
        LoadCredential = [ "client-id:${config.sops.secrets.taskwarrior-client-id.path}" ];
        ExecStart = lib.mkForce (pkgs.writeShellScript "taskchampion-sync-server-start" ''
          set -euo pipefail
          CLIENT_ID="$(${pkgs.coreutils}/bin/tr -d '[:space:]' < "$CREDENTIALS_DIRECTORY/client-id")"
          exec ${lib.getExe tcfg.package} \
            --listen "${tcfg.host}:${toString tcfg.port}" \
            --data-dir ${lib.escapeShellArg tcfg.dataDir} \
            --snapshot-versions ${toString tcfg.snapshot.versions} \
            --snapshot-days ${toString tcfg.snapshot.days} \
            --allow-client-id "$CLIENT_ID"
        '');
      };
    };

  # Hourly flake builder — builds all host closures so nix-serve can distribute them
  systemd.services.nix-builder = {
    description = "Build all NixOS host configurations from flake";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    path = with pkgs; [ config.nix.package colmena gitMinimal openssh jq ];
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "nix-builder";
      ExecStart = "${pkgs.bash}/bin/bash ${../../../scripts/nix-builder.sh}";
      Nice = 19;
      IOSchedulingPriority = 7;
      CPUSchedulingPolicy = "batch";
    };
  };

  systemd.timers.nix-builder = {
    description = "Hourly NixOS flake build";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "hourly";
      Persistent = true;
      RandomizedDelaySec = "5min";
    };
  };

  # Local llama.cpp inference server — Qwen4-35B-A3B Heretic (SMX4_L + V2 DenseOnly
  # LoRA @ 1.5 + BF16 mmproj; 38.4 GiB fits comfortably in hierro's 128 GB RAM,
  # ~3.8B active params/token on 12 physical Zen 2 cores).
  services.llama-cpp = {
    enable = true;
    alias = "qwen4-35b-a3b-heretic-hierro";
    modelUrl = "https://huggingface.co/synthetic0x/Qwen4-35B-A3B-Heretic-GGUF/resolve/main/Qwen4-35B-A3B-Heretic-SMX4_L.gguf";
    mmprojUrl = "https://huggingface.co/synthetic0x/Qwen4-35B-A3B-Heretic-GGUF/resolve/main/mmproj-Qwen4-35B-A3B-Heretic-BF16.gguf";
    loraUrl = "https://huggingface.co/synthetic0x/Qwen4-35B-A3B-Heretic-GGUF/resolve/main/Qwen4-35B-A3B-Heretic-V2-DenseOnly.gguf";
    loraScale = "1.5";
    temp = "0.7";
    topP = "0.85";
    topK = "20";
    minP = "0.05";
    threads = 12;
    threadsBatch = 24;
  };

  # MeshCore OwlShack + Pinto(hispanas, #es-centro) <-> Dublin(lenovix, #ioi) selective bridge.
  # Allowlisted companion pubkeys, bridgedChannels, and local channels live in nix-config-private/meshcore.nix.
  services.owlstack =
    let
      privateMeshcore =
        if builtins.pathExists "${inputs.private}/meshcore.nix"
        then import "${inputs.private}/meshcore.nix"
        else { };
    in
    {
      enable = true;
      allowedCompanions = (privateMeshcore.allowedCompanions or [ ]) ++ [
        {
          name = "🟩🦅greenbird";
          pubKey = "04";
        }
        {
          name = "blackbird";
          pubKey = "8d227247520efa1e1390944d76a057aeeeeb1b0e4ddd2ec19ee00fcaf762cdaa";
        }
      ];
    } // lib.optionalAttrs (privateMeshcore ? bridgedChannels) {
      inherit (privateMeshcore) bridgedChannels;
    } // lib.optionalAttrs (privateMeshcore ? zeroHopChannels) {
      inherit (privateMeshcore) zeroHopChannels;
    } // lib.optionalAttrs (privateMeshcore ? extraChannels || privateMeshcore ? channels) {
      extraChannels = privateMeshcore.extraChannels or privateMeshcore.channels;
    } // lib.optionalAttrs (privateMeshcore ? allowlistFile) {
      inherit (privateMeshcore) allowlistFile;
    };

  # System state version
  system.stateVersion = "25.05";
}

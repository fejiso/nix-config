{
  inputs,
  outputs,
  lib,
  config,
  pkgs,
  hostname,
  ...
}:
{
  imports = [
    ./hardware-configuration.nix
    ./polystack.nix
    ./homepage.nix
    ./bor-node.nix
  ];

  # Enable quadlet-based containers
  services.quadlet-media.enable = true;
  services.quadlet-utils.enable = true;

  # Enable Kopia server
  services.backup = {
    server = true;
    repoPath = "/mnt/user/Backups/Kopia";
    # Every NixOS host backs up /home + /var/lib here. Each is registered as
    # backup-user@<hostname> by kopia-register-clients. butthead itself snapshots
    # via localhost (see backup.nix), so it must be registered here too.
    clients = [
      "elitedex" "lenovix" "hispanas" "a8" "blacktop" "tungsten" "hierro" "butthead" "snuffles" "quicksilver"
      "rpi3" "pine64" "xpi-s905x3" "z-turn" "kr260"
    ];
  };

  # Enable development tools
  development.enable = true;

  # Enable emulation
  emulation.enable = true;

  # Tiered SSD/HDD media storage (mergerfs + SnapRAID + ssd-migrate)
  services.media-storage.enable = true;

  # Nginx Proxy Manager (retired — declarative nginx ingress-public now serves 8002/44302)
  services.nginx-proxy-manager.enable = false;

  # Home Assistant OS VM
  services.haos-vm.enable = true;

  # bcachefs support (kernel module + bcachefs-tools; local patches C, F, G
  # applied globally in overlays/default.nix on top of 1.39.7 — see bcachefs-patchz.md)
  hardware.bcachefs-support.enable = true;

  # Local llama.cpp inference server — Inkling 2 Mini (UD-Q4_K_XL + mmproj)
  # EVGA RTX 3060 12GB (Ampere SM86) + Ryzen 9 5950X (16 physical Zen 3 cores),
  # native `--fit on` pins attention/KV + fitting MoE layers in GDDR6 VRAM and
  # spills remaining MoE experts into repacked AVX2 system RAM.
  services.llama-cpp = {
    enable = true;
    gpuBackend = "cuda";
    cudaArch = "86";
    threads = 16;
  };

  # SANE scanner support
  hardware.sane = {
    enable = true;
    extraBackends = [ pkgs.sane-airscan ];
  };

  # Enable TooGoodToGo watcher
  services.tgtg-watcher.enable = true;

  # Set I/O scheduler to "none" for all block devices (NVMe/SATA/virtio/mmc).
  # Devices without a "none" option silently ignore the write.
  services.udev.extraRules = ''
    ACTION=="add|change", KERNEL=="sd[a-z]*|nvme[0-9]*|mmcblk[0-9]*|vd[a-z]*", ATTR{queue/scheduler}="none"
  '';

  # Boot configuration
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.initrd.systemd.enable = true;
  boot.initrd.compressor = "xz";

  # Swap configuration with hibernation support
  swapDevices = [{
    device = "/swapfile";
  }];

  # Hibernation configuration
  boot.resumeDevice = "/dev/disk/by-uuid/2ae17721-d56e-4707-90af-9d17b37a14c7";
  boot.kernelParams = [ "resume_offset=3987983" "nvme_core.default_ps_max_latency_us=0" ];

  # Cap the writeback backlog so a burst can't queue gigabytes of dirty pages
  # and stall every writer (absolute caps override vm.dirty_ratio; 4.5G was
  # observed queued with the default 20%-of-RAM ratio on the QLC NVMe root)
  boot.kernel.sysctl = {
    "vm.dirty_bytes" = 1073741824; # 1 GiB
    "vm.dirty_background_bytes" = 268435456; # 256 MiB
  };

  # Host-specific networking
  networking.hostName = "butthead";

  # AMD Ryzen 9 5950X (Zen 3)
  hardware.cpu.tune = {
    cpu = "znver3";
    group = "x86-64-v3";
  };

  # Enable container support for media services
  boot.enableContainers = true;

  # SoundCork — local Bose SoundTouch cloud replacement (unlocks the SoundTouch
  # 30 after Bose's cloud shutdown). Module: flake-modules/system-modules/soundcork.nix.
  # Set baseUrl to butthead's LAN IP if the speaker can't resolve "butthead".
  services.soundcork.enable = true;

  # Enable Podman for nginx-proxy-manager
  virtualisation.podman = {
    enable = true;
    dockerCompat = false;
    extraPackages = [ pkgs.slirp4netns ];
    autoPrune.enable = true;
  };

  # Use podman for oci-containers
  virtualisation.oci-containers.backend = "podman";

  # Docker daemon — standard docker/docker-compose workflow (user in docker group)
  virtualisation.docker = {
    enable = true;
    autoPrune.enable = true;
  };

  # Enable libvirt for VM management
  virtualisation.libvirtd = {
    enable = true;
    qemu = {
      package = pkgs.qemu_kvm;
      runAsRoot = false;
      swtpm.enable = true;
    };
  };

  # Ensure setuid wrappers for rootless podman
  security.wrappers = {
    newuidmap = {
      source = "${pkgs.shadow}/bin/newuidmap";
      setuid = true;
      owner = "root";
      group = "root";
    };
    newgidmap = {
      source = "${pkgs.shadow}/bin/newgidmap";
      setuid = true;
      owner = "root";
      group = "root";
    };
  };

  # Configure containers.conf for pasta networking
  virtualisation.containers.containersConf.settings = {
    network = {
      default_rootless_network_cmd = "pasta";
      pasta_options = ["--map-gw"];
    };
  };

  # Enable ROCm for ML/LLM/AI workloads
  systemd.tmpfiles.rules = [
    "L+    /opt/rocm/hip   -    -    -     -    ${pkgs.rocmPackages.clr}"
  ];

  # AMD GPU (RX 500 series / Polaris / gfx803)
  # NVIDIA GPU (EVGA 3060 12GB) for ML workloads
  services.xserver.videoDrivers = [ "amdgpu" "nvidia" ];

  hardware.nvidia = {
    modesetting.enable = true;
    open = true;  # Ampere (GA106) supports open kernel modules
    nvidiaSettings = true;
    # Use the nixpkgs default (stable) driver so the userspace EGL/GLX stack
    # tracks the rest of nixpkgs instead of being frozen at an old version.
  };

  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      rocmPackages.clr.icd
    ];
  };

  # NVIDIA Container Toolkit (CDI) — GPU access in Docker & Podman containers.
  # Guard against live `colmena apply` across nvidia-x11 bumps before reboot:
  # `restartIfChanged = false` alone still fails `switch-to-configuration` (exit 4)
  # when a `KERNEL=="nvidia"` udev event or prior start put the unit in `failed`
  # state while old nvidia.ko is loaded. Wrap ExecStart via a drop-in (keeping
  # the base unit's ExecStart intact and reaching `active (exited)` so Podman's
  # `Requires=` stays satisfied) to run `/run/booted-system`'s matching CDI
  # generator until reboot.
  hardware.nvidia-container-toolkit.enable = true;
  systemd.services.nvidia-container-toolkit-cdi-generator.restartIfChanged = false;
  systemd.units."nvidia-container-toolkit-cdi-generator.service.d/live-switch-guard.conf".text =
    let
      wrapper = pkgs.writeShellScript "nvidia-cdi-live-switch-wrapper" ''
        set -euo pipefail
        expected=${lib.escapeShellArg config.hardware.nvidia.package.version}
        loaded="$(cat /sys/module/nvidia/version 2>/dev/null || true)"
        current_exec="$(sed -n 's/^ExecStart=//p' /etc/systemd/system/nvidia-container-toolkit-cdi-generator.service | head -n1)"
        if [ -z "$loaded" ] || [ "$loaded" = "$expected" ]; then
          exec "$current_exec"
        fi
        echo "nvidia.ko ($loaded) != userspace ($expected) (reboot pending); keeping/generating booted CDI spec" >&2
        booted_exec="$(sed -n 's/^ExecStart=//p' /run/booted-system/etc/systemd/system/nvidia-container-toolkit-cdi-generator.service 2>/dev/null | head -n1)"
        if [ -n "$booted_exec" ] && [ -x "$booted_exec" ]; then
          "$booted_exec" || true
        fi
        exit 0
      '';
    in
    ''
      [Service]
      RuntimeDirectoryPreserve=yes
      ExecStart=
      ExecStart=${wrapper}
    '';

  # ROCm on pre-Vega: override GFX version to gfx803 and limit HW queues for stability
  environment.variables = {
    HSA_OVERRIDE_GFX_VERSION = "8.0.3";
    GPU_MAX_HW_QUEUES = "1";
  };

  # Mount hispanas bcachefs pool at /mnt/hispanas over NetBird
  services.nfs-mounts.hispanas.enable = true;

  # Tdarr requires identical /mnt/* paths on the server and every node.
  # butthead owns the NFS exports, so expose the local mergerfs directories via
  # bind mounts instead of NFS-mounting butthead's own Netbird address.
  fileSystems = {
    "/mnt/Series" = lib.mkForce {
      device = "/mnt/user/Series";
      fsType = "none";
      options = [ "bind" "rw" ];
      depends = [ "/mnt/user" ];
    };

    "/mnt/Movies" = lib.mkForce {
      device = "/mnt/user/Movies";
      fsType = "none";
      options = [ "bind" "rw" ];
      depends = [ "/mnt/user" ];
    };

    "/mnt/downloadtemp" = lib.mkForce {
      device = "/mnt/user/downloadtemp";
      fsType = "none";
      options = [ "bind" "rw" ];
      depends = [ "/mnt/user" ];
    };
  };

  # Tdarr transcoding server and worker (native NixOS services).
  # Uses the unified /mnt/* paths shared (identically) across all nodes.
  services.tdarr-worker = {
    enable = true;
    serverEnabled = true;
  };

  # Additional packages for media server functionality
  environment.systemPackages = with pkgs; [
    # Container management tools
    shadow  # Required for rootless Podman (newuidmap/newgidmap)

    # Media tools
    groupTune.ffmpeg
    mediainfo

    # Monitoring
    ncdu
    iotop

    # ROCm for ML/AI
    rocmPackages.rocm-smi
    rocmPackages.rocminfo

    # NVIDIA/CUDA for ML/AI
    nvtopPackages.nvidia
    cudaPackages.cudatoolkit

    # Docker/container tools
    docker-compose
    podman-compose

    # Scanning
    simple-scan
  ];

  # NFS server configuration
  services.nfs.server = {
    enable = true;
    # Export individual directories to Netbird network
    exports = ''
      /mnt/user/Series 100.107.0.0/16(rw,sync,no_subtree_check,fsid=1)
      /mnt/user/Movies 100.107.0.0/16(rw,sync,no_subtree_check,fsid=6)
      /mnt/user/Videos 100.107.0.0/16(ro,sync,no_subtree_check,fsid=2)
      /mnt/user/Music 100.107.0.0/16(ro,sync,no_subtree_check,fsid=3) 100.107.6.184(rw,sync,no_subtree_check,fsid=3) 100.107.75.195(rw,sync,no_subtree_check,fsid=3) 100.107.206.129(rw,sync,no_subtree_check,fsid=3)
      /mnt/user/ROMs 100.107.0.0/16(ro,sync,no_subtree_check,fsid=4)
      /mnt/user/Backups 100.107.0.0/16(rw,sync,no_subtree_check,fsid=5)
      /mnt/user/downloadtemp 100.107.0.0/16(rw,sync,no_subtree_check,fsid=7)
    '';
  };

  # Vaultwarden (Bitwarden-compatible server)
  services.vaultwarden = {
    enable = true;
    config = {
      DOMAIN = "https://vaultwarden.fer.xyz";
      ROCKET_ADDRESS = "0.0.0.0";
      ROCKET_PORT = 4743;
      SIGNUPS_ALLOWED = true;
      INVITATIONS_ALLOWED = true;
      WEBSOCKET_ENABLED = false;
    };
    environmentFile = "/var/lib/vaultwarden/vaultwarden.env";
  };

  # Open NFS ports in firewall
  networking.firewall = {
    allowedTCPPorts = [ 2049 111 20048 8102 8002 44302 8003 44303 3002 4743 8096 8080 8989 7878 8686 9696 5299 8081 8112 8000 8010 11434 3003 8084 6080 8188 29999 30000 30001 30002 30003 30004 30005 30006 30007 30008 30009 ];
    allowedUDPPorts = [ 2049 111 20048 ];
  };

  # User for utility services (restic, ollama, paperless, etc)
  users.users.utils-podman = {
    isSystemUser = true;
    group = "utils-podman";
    uid = 13107;
    home = "/var/lib/utils-podman";
    createHome = true;
    subUidRanges = [
      { startUid = 400000; count = 65536; }
    ];
    subGidRanges = [
      { startGid = 400000; count = 65536; }
    ];
  };
  users.groups.utils-podman = {
    gid = 13107;
  };

  # System state version (override base default)
  system.stateVersion = lib.mkForce "25.11";
}

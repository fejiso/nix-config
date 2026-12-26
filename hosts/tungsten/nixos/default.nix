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
  ];

  # ADS-B configuration (Hardware support only)
  services.adsb-readsb = {
    enable = false;
    enableRtlSdrHardware = true;
  };

  # Enable development tools
  development.enable = true;

  # Enable emulation
  emulation.enable = true;

  # ThinkPad P16 Gen 2: use power-profiles-daemon instead of TLP
  services.power-profiles-daemon.enable = lib.mkForce true;
  services.tlp.enable = lib.mkForce false;
  systemd.services.power-saver-default = {
    description = "Set default power profile to power-saver";
    after = [ "power-profiles-daemon.service" ];
    requires = [ "power-profiles-daemon.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.power-profiles-daemon}/bin/powerprofilesctl set power-saver";
    };
  };

  # Intel wifi (iwlwifi/iwlmvm) fails to connect with power saving enabled.
  # NVIDIA open kernel modules on ThinkPad P16 Gen 2 (s2idle / Ada) need
  # S0ix power management enabled and VRAM dump stored in /var/tmp.
  networking.networkmanager.wifi.powersave = false;
  boot.extraModprobeConfig = ''
    options iwlwifi power_save=0
    options iwlmvm power_scheme=1
    options nvidia NVreg_EnableS0ixPowerManagement=1 NVreg_TemporaryFilePath=/var/tmp
  '';

  # Hybrid graphics: Intel iGPU + NVIDIA RTX 3500 Ada (PRIME render offload)
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.graphics.enable = true;
  hardware.nvidia = {
    modesetting.enable = true;
    open = true; # Ada Lovelace requires the open kernel modules
    powerManagement.enable = true;
    powerManagement.finegrained = true;
    nvidiaSettings = true;
    prime = {
      offload.enable = true;
      offload.enableOffloadCmd = true; # provides `nvidia-offload <cmd>`
      # Verify with: lspci | grep -E 'VGA|3D'
      intelBusId = "PCI:0:2:0";
      nvidiaBusId = "PCI:1:0:0";
    };
  };

  # Boot configuration
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.initrd.compressor = "xz";
  boot.initrd.luks.devices."cryptroot" = {
    device = "/dev/disk/by-uuid/7f1bd4db-58b3-40aa-be5c-d38ba434cfcb";
  };

  # Encrypted data partition (nvme1n1p2, GPT label "luks-data", created 2026-10-12).
  # Unlocked in stage 2 via keyfile on the encrypted root — no second passphrase,
  # no initrd involvement, swapfile hibernation unaffected.
  environment.etc."crypttab".text = ''
    cryptdata UUID=9421f644-668a-4b2b-ba25-e0fce5d3ce30 /root/keys/cryptdata.key luks
  '';
  fileSystems."/data" = {
    device = "/dev/mapper/cryptdata";
    fsType = "btrfs";
    options = [ "compress=zstd" "nofail" ];
  };
  boot.resumeDevice = "/dev/disk/by-uuid/54cc1038-6f3b-49c0-925b-81ad8127d045";
  boot.kernelParams = [ "resume_offset=533760" ];

  # Swap configuration (40 GiB for reliable hibernation on 32 GiB RAM + VRAM dump).
  # Note: mkswap-swapfile.service automatically recreates /swapfile if its on-disk
  # size != `size`, which also changes the btrfs resume_offset above.
  swapDevices = [
    {
      device = "/swapfile";
      size = 40960; # 40GB in MiB
    }
  ];

  # Host-specific networking
  networking.hostName = "tungsten";

  # Intel Core i7-13850HX (Raptor Lake — AVX2 + AVX-VNNI)
  hardware.cpu.tune = {
    cpu = "raptorlake";
    group = "x86-64-v3";
  };

  # Mount hispanas bcachefs pool at /mnt/hispanas over NetBird
  services.nfs-mounts.hispanas.enable = true;

  # Firmware updates via LVFS (fwupdmgr)
  services.fwupd.enable = true;

  # Tdarr worker node (native NixOS service)
  services.tdarr-worker = {
    enable = true;
  };

  # System state version
  system.stateVersion = "25.05";

  # Local llama.cpp inference server — Qwen3.5-9B Ultra-Uncensored Heretic (Q6_K + mmproj)
  # 6.85 GiB weights + 0.86 GiB mmproj + ~0.8 GiB 64k DeltaNet KV ≈ 8.5 GiB total.
  # Pin all layers to GPU (`fit = false; nGpuLayers = 99`) when active so restarting
  # never spills layers to CPU, and unload from VRAM after 5 min idle
  # (`sleepIdleSeconds = 300`) so Niri/Ghostty/external displays aren't starved for VRAM.
  services.llama-cpp = {
    enable = true;
    gpuBackend = "cuda";
    cudaArch = "89";
    fit = false;
    nGpuLayers = 99;
    sleepIdleSeconds = 300;
    threads = 8;
    threadsBatch = 16;
    cpuAffinity = "0-15";
  };
}

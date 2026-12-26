{ ... }: {
  flake.modules.nixos.cli = { inputs, outputs, lib, config, pkgs, hostname, ... }: {
    # Enable backups on all nodes
    services.backup.enable = lib.mkDefault true;
    # Public TLS fingerprint of butthead's kopia server (SHA256, hex, no colons).
    # Pinned by every remote client; refresh from `cat <repoPath>/server-fingerprint`
    # on butthead if the server cert is ever regenerated.
    services.backup.serverFingerprint = lib.mkDefault "D50A92ACEBF880EC64252ACCC43E6B26AB57A9ACC84C6E452C7C0265ACB87BD9";

    # Global snapshot exclusions — applied to every host's global kopia policy.
    # Patterns are globs relative to each snapshot source; `**/` matches at any
    # depth. Defined without mkDefault so per-host `services.backup.ignore = [ ... ]`
    # merges/appends via `types.listOf` instead of silently replacing this list.
    services.backup.ignore = [
      "**/.stversions"
      "**/logs"
      "**/target"
      "**/debug"
      "**/*.h5"
      "**/Syncthing"
      "**/.local/state/syncthing/index-*"
      "**/.config/syncthing/index-*"
      "**/.local/share/containers"
      "**/.local/share/Steam/steamapps/common"
      "**/.local/share/Steam/steamapps/shadercache"
      "**/ROMs/ROMS"
      "**/.venv"
      "**/.cache"
      "**/.wine*"
      "**/.mozilla"
      "**/.vscode"
      "**/.platformio"
      "**/poly_frame"
      # Electron / Chromium / CEF / Zoom caches outside ~/.cache
      "**/.zoom/data"
      "**/cefcache"
      "**/.config/**/Cache"
      "**/.config/**/CachedData"
      "**/.config/**/CachedExtensionVSIXs"
      "**/.local/share/**/Cache"
      "**/Code Cache"
      "**/GPUCache"
      "**/*ShaderCache*"
      "**/Dawn*Cache*"
      "**/Service Worker/CacheStorage"
      "**/Service Worker/ScriptCache"
      # Rust / toolchain / nested Nix store caches (chroots, nixos-containers, rootfses)
      "**/.cargo/registry"
      "**/.cargo/git"
      "**/.rustup"
      "**/nix/store"
      # Root-anchored /var/lib high-churn or bulk trees (leading '/' anchors to
      # source root, so /home/<user>/dev/docker etc. are unaffected)
      "/containers/storage"
      "/docker"
      "/libvirt/images"
      "/nixos-containers"
      "/systemd/coredump"
      "/ollama/models"
      "/polystack*"
      "/ktest"
      "/kopia"
      "/llama-models"
    ];

    nixpkgs = {
      # Apply our overlays with mkAfter so they run *after* vendor overlays
      # (e.g. mobile-nixos' gadget-tool). This lets our CMake/bug workarounds
      # win over vendor-provided package definitions.
      overlays = lib.mkAfter [
        outputs.overlays.additions
        outputs.overlays.modifications
        outputs.overlays.unstable-packages
      ];
      config = {
        allowUnfree = true;
        permittedInsecurePackages = lib.mkDefault [
          "mbedtls-2.28.10"
          "freeimage-3.18.0-unstable-2024-04-18"
          "qtwebengine-5.15.19"
          "electron-39.8.10"
        ];
      };
    };

    # Symlink root's nix config to z-247's so sudo inherits access-tokens etc.
    systemd.tmpfiles.rules = [
      "d /root/.config/nix 0755 root root -"
      "L+ /root/.config/nix/nix.conf - - - - /home/z-247/.config/nix/nix.conf"
    ];

    # Enable NFS mounts
    services.nfs-mounts.enable = lib.mkDefault true;

    # Enable Hetzner Storage Box mount
    services.storagebox-mount.enable = lib.mkDefault true;

    # Set hostname
    networking.hostName = hostname;

    # Network time synchronization: MiniPooper01 (local Stratum-1 GNSS server)
    # with upstream public pool fallback
    networking.timeServers = lib.mkDefault [
      "10.2.3.224"            # MiniPooper01 (LAN mgmt IP)
      "10.200.0.3"            # MiniPooper01 (WireGuard mesh spoke)
      "0.nixos.pool.ntp.org"
      "1.nixos.pool.ntp.org"
    ];

    # Bootloader configuration
    boot.loader.systemd-boot.enable = lib.mkDefault true;
    boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;
    system.autoUpgrade.enable = lib.mkDefault true;

    # Locale and timezone
    i18n.defaultLocale = "en_IE.UTF-8";
    i18n.extraLocaleSettings = {
      LC_ADDRESS = "en_IE.UTF-8";
      LC_IDENTIFICATION = "en_IE.UTF-8";
      LC_MEASUREMENT = "en_IE.UTF-8";
      LC_MONETARY = "en_IE.UTF-8";
      LC_NAME = "en_IE.UTF-8";
      LC_NUMERIC = "en_IE.UTF-8";
      LC_PAPER = "en_IE.UTF-8";
      LC_TELEPHONE = "en_IE.UTF-8";
      LC_TIME = "en_IE.UTF-8";
    };

    # Console configuration
    console = {
      font = "Lat2-Terminus16";
      keyMap = "us";
    };

    # kmscon - modern TTY with TrueType/emoji support (NixOS 26.11 config schema)
    services.kmscon = {
      enable = lib.mkDefault true;
      config = {
        # Software rendering: kmscon's GL renderer segfaults against the nvidia
        # driver, crashing every secondary VT. CPU-rendered consoles are fine.
        hwaccel = false;
        # Monochrome (outline) emoji — kmscon's freetype renderer SEGVs on
        # color/bitmap CBDT glyphs (Noto Color Emoji), so use Noto Emoji.
        font-name = "FiraCode Nerd Font Mono, Noto Emoji";
        font-size = 14;
        # Use the pango engine, not kmscon's freetype backend: the latter
        # SEGVs in render_glyph against freetype 2.14 (removed upstream).
        font-engine = "pango";
      };
    };
    services.xserver.xkb = {
      layout = "us";
      variant = "alt-intl";
    };

    # nix-ld for running unpatched binaries (uv/pip venvs, etc.)
    programs.nix-ld.enable = true;
    programs.nix-ld.libraries = with pkgs; [
      stdenv.cc.cc.lib
      zlib
    ];

    # System packages available to all users
    environment.systemPackages = with pkgs; [
      vim
      wget
      aria2
      curl
      git
      git-crypt
      htop
      btop
      hwatch
      nmon
      lshw
      sysstat
      pciutils # lspci
      usbutils # lsusb
      tree
      unzip
      zip
      ripgrep
      fd
      fzf
      gnupg
      nix-index
      fish
      gcc
      zellij
      zoxide
      python3
      file
      pinentry-curses
      lsof
      nmap
      bind.dnsutils
      ddrescue
      smartmontools
      sqlite
      pipx
      # parallel-full bundles extra perl modules (Text-CSV, Math-Base-Convert for
      # --csv/--sql) whose build runs pod2text/pod2man with the TARGET perl — which
      # can't exec on the x86 build host when cross-compiling (Exec format error).
      # The core `parallel` binary is identical and cross-clean; use it on cross.
      (if pkgs.stdenv.buildPlatform == pkgs.stdenv.hostPlatform then parallel-full else parallel)
      age
      sops
      ssh-to-age
      rclone
      # Architecture-independent xterm-ghostty terminfo (~4 KB, zero GUI deps;
      # buildPackages avoids cross-compiling Ghostty/GTK on armv7l/aarch64 boards).
      buildPackages.ghostty.terminfo
      # The flake's home-manager is a per-system output with no cross variant, so
      # on a cross-built board (armv7l z-turn) it forces a NATIVE armv7l build for
      # which no builder exists. Use the cross-compilable nixpkgs `home-manager`
      # when build != host; native hosts keep the version-matched flake package.
      (if pkgs.stdenv.buildPlatform == pkgs.stdenv.hostPlatform
       then inputs.home-manager.packages.${pkgs.stdenv.hostPlatform.system}.default
       else pkgs.home-manager)
    ];

    documentation.nixos.enable = true;

    hardware.enableRedistributableFirmware = true;
    hardware.graphics.enable = true;
    hardware.enableAllFirmware = true;
    hardware.graphics.enable32Bit = true;
    hardware.graphics.extraPackages = with pkgs; [
      intel-media-driver
      libva
    ];
    hardware.bluetooth.enable = lib.mkDefault true;
    services.blueman.enable = lib.mkDefault true;

    # Enable Magic SysRq (REISUB) and unprivileged dmesg access
    boot.kernel.sysctl."kernel.sysrq" = 1;
    boot.kernel.sysctl."kernel.dmesg_restrict" = 0;

    # Use BBR + fq fleet-wide so occasional WAN/NetBird packet loss doesn't
    # collapse outbound TCP throughput. Skip mobile-nixos (old Android vendor
    # kernels < 4.9) and Xilinx vendor kernels (custom defconfig without BBR).
    boot.kernelModules = lib.mkIf (!(config ? mobile) && !(lib.elem hostname [ "kr260" "z-turn" ])) [
      "tcp_bbr"
    ];
    boot.kernel.sysctl."net.core.default_qdisc" =
      lib.mkIf (!(config ? mobile) && !(lib.elem hostname [ "kr260" "z-turn" ])) (lib.mkDefault "fq");
    boot.kernel.sysctl."net.ipv4.tcp_congestion_control" =
      lib.mkIf (!(config ? mobile) && !(lib.elem hostname [ "kr260" "z-turn" ])) (lib.mkDefault "bbr");

    # Memory management: zswap for hosts with swap, zram for those without
    boot.kernelParams = lib.mkIf (config.swapDevices != []) [
      "zswap.enabled=1"
      "zswap.compressor=lz4"
      "zswap.zpool=z3fold"
    ];
    zramSwap = {
      enable = config.swapDevices == [];
      algorithm = "lz4";
      memoryPercent = 10;
    };

    # OOM management
    systemd.oomd.enable = true;
    systemd.slices."user".sliceConfig = {
      ManagedOOMMemoryPressure = "kill";
      MemoryMax = "80%";
    };

    # Journald optimization for SSD longevity (volatile systems override)
    services.journald.settings.Journal = lib.mkDefault {
      Compress = "yes";
      SystemMaxUse = "500M";
      SystemMaxFileSize = "50M";
      MaxRetentionSec = "1month";
    };

    services.dbus.enable = true;
    services.openssh.enable = true;

    # Daily TRIM on all mounted filesystems that support it. Complements the
    # LUKS allowDiscards default (flake.modules.nixos.luks-discards).
    services.fstrim = {
      enable = lib.mkDefault true;
      interval = lib.mkDefault "daily";
    };

    fonts.packages = with pkgs; [
      noto-fonts
      noto-fonts-cjk-sans
      noto-fonts-color-emoji
      noto-fonts-monochrome-emoji
      nerd-fonts.fira-code
      fira-code
    ];

    programs.fish.enable = true;
    programs.dconf.enable = true;

    # Fallback only — every host should pin its own install-time stateVersion.
    system.stateVersion = lib.mkDefault "25.05";
  };

  # Allow discards (TRIM) on every LUKS device without per-host hardcoding:
  # extend the option's submodule type so allowDiscards defaults to true.
  # A host can still opt out with `allowDiscards = false;` (plain assignment
  # beats this mkDefault).
  flake.modules.nixos.luks-discards = { lib, ... }: {
    options.boot.initrd.luks.devices = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        config.allowDiscards = lib.mkDefault true;
      });
    };
  };
}

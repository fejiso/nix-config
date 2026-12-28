{ inputs, ... }: {
  flake.modules.nixos.cli =
{ config, lib, pkgs, hostname, site ? "dub", ... }:

with lib;

let
  buildKeys = import "${inputs.self}/lib/build-keys.nix" { inherit lib; };
  keys = buildKeys.keys;
  siteConfig = import "${inputs.self}/lib/sites.nix";
  harmoniaPort = siteConfig.harmoniaPort;
  mobileProxyPort = siteConfig.mobileProxyPort;
  isEmbedded = config.embedded.enable or false;
  enableHarmonia = !isEmbedded;

  isNativeX86_64 =
    pkgs.stdenv.buildPlatform == pkgs.stdenv.hostPlatform
    && pkgs.stdenv.hostPlatform.isx86_64;

  # Logical thread counts across the fleet; Nix `cores` and `builders.slice`
  # CPUQuota both use logicalCores / 2 so half the machine stays free.
  logicalCoresByHost = {
    butthead = 32; # Ryzen 9 5950X (16C/32T) -> 16
    tungsten = 28; # Core i7-13850HX (8P+12E, 28T) -> 14
    hierro   = 24; # Ryzen 9 3900 (12C/24T) -> 12
    blacktop = 8;  # Ryzen 7 4700U (8C/8T) -> 4
    elitedex = 8;  # Ryzen 5 2400G (4C/8T) -> 4
    lenovix  = 4;  # Core i5-6500T (4C/4T) -> 2
    hispanas = 4;  # Core i3-3220 (2C/4T) -> 2
    a8       = 4;  # AMD A8-7410 (4C/4T) -> 2
    snuffles = 2;  # Celeron N3060 (2C/2T) -> 1
    quicksilver = 2; # Core 2 Duo SU7300 (2C/2T) -> 1
  };

  halfLogicalCores =
    if logicalCoresByHost ? ${hostname}
    then builtins.div logicalCoresByHost.${hostname} 2
    else 2;

  # Define Nix remote build machines (fast tier only: 24–32T hosts).
  # `builders.slice` caps combined CPU (50%) and RAM (65% high / 80% max), so
  # running 2–3 derivations concurrently on the big hosts saturates them when
  # one derivation hits a single-threaded straggler or test suite.
  #
  # `rank` enforces a strict DAG (`leaves (0) -> tungsten (1) -> butthead (2) -> hierro (3)`):
  # a host only offloads to strictly higher-ranked builders. Without a DAG,
  # two hosts building the same derivation concurrently (e.g. butthead + hierro
  # with buildOnTarget=true on polystack) lock the store path locally and send
  # the build to each other, deadlocking both inbound nix-daemon workers forever.
  buildHosts = {
    tungsten = {
      rank = 1;
      system = "x86_64-linux";
      maxJobs = 2;
      speedFactor = 3;  # Core i7-13850HX (28T, 32 GB)
      supportedFeatures = [ "kvm" "big-parallel" ];
    };
    butthead = {
      rank = 2;
      system = "x86_64-linux";
      maxJobs = 3;
      speedFactor = 4;  # Ryzen 9 5950X (32T, 64 GB)
      supportedFeatures = [ "kvm" "big-parallel" ];
    };
    hierro = {
      rank = 3;
      system = "x86_64-linux";
      maxJobs = 3;
      speedFactor = 3;  # Ryzen 9 3900 (24T, 128 GB)
      supportedFeatures = [ "kvm" "big-parallel" ];
    };
  };

  myBuildRank = if buildHosts ? ${hostname} then buildHosts.${hostname}.rank else 0;

  # Strictly higher-ranked builders only (acyclic; hierro builds locally).
  otherHosts = lib.filterAttrs (_: host: host.rank > myBuildRank) buildHosts;

  # Site-aware Harmonia binary cache substituters (lib/sites.nix):
  #   - Priority 10: local site hub (or dynamic nearest-hub proxy on `mobile`)
  #   - Priority 40: https://cache.nixos.org (default NixOS substituter, always enabled)
  #   - Priority 50: remote site hubs (used only for custom/tuned paths absent upstream)
  # Only always-on site hubs are listed as static substituters: leaf peers
  # (e.g. a8/elitedex offline, or snuffles/quicksilver saturated during parallel
  # pushes) cause Nix to loop 5x per .narinfo once /nix-cache-info has succeeded.
  mkHarmoniaUrl = h: prio: "http://${h}.netbird.cloud:${toString harmoniaPort}?priority=${toString prio}";
  allSiteHubs = lib.mapAttrsToList (_: s: s.hub) siteConfig.sites;
  defaultMobileHub = siteConfig.sites.${siteConfig.mobileDefaultSite}.hub;

  substituters =
    if site == "mobile" then
      [ "http://127.0.0.1:${toString mobileProxyPort}?priority=10" ]
      ++ map (h: mkHarmoniaUrl h 50) (lib.filter (h: h != hostname) allSiteHubs)
    else
      let
        mySite = siteConfig.sites.${site};
        localHub = lib.optional (mySite.hub != hostname) (mkHarmoniaUrl mySite.hub 10);
        remoteHubs = map (h: mkHarmoniaUrl h 50) (
          lib.filter (h: h != hostname && h != mySite.hub) allSiteHubs
        );
      in
      localHub ++ remoteHubs;

  # Pure-Nix RFC 4648 base64 encoder for ASCII strings (avoids IFD).
  # Nix's `/etc/nix/machines` field 8 (`publicHostKey`) expects the base64
  # encoding of the full OpenSSH public key line (`base64 -w0 ssh_host_*_key.pub`),
  # NOT the raw ed25519 key blob — Nix base64-decodes field 8 verbatim into a
  # temporary `UserKnownHostsFile` passed to ssh.
  toBase64 = str:
    let
      alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
      b64Char = idx: builtins.substring idx 1 alphabet;
      len = builtins.stringLength str;
      bytes = builtins.genList (i: lib.strings.charToInt (builtins.substring i 1 str)) len;
      numChunks = (len + 2) / 3;
      encodeChunk = chunkIdx:
        let
          i = chunkIdx * 3;
          b0 = builtins.elemAt bytes i;
          has1 = i + 1 < len;
          has2 = i + 2 < len;
          b1 = if has1 then builtins.elemAt bytes (i + 1) else 0;
          b2 = if has2 then builtins.elemAt bytes (i + 2) else 0;
          n = b0 * 65536 + b1 * 256 + b2;
          c0 = b64Char (n / 262144);
          c1 = b64Char (lib.mod (n / 4096) 64);
          c2 = if has1 then b64Char (lib.mod (n / 64) 64) else "=";
          c3 = if has2 then b64Char (lib.mod n 64) else "=";
        in
        c0 + c1 + c2 + c3;
    in
    builtins.concatStringsSep "" (builtins.genList encodeChunk numChunks);

  # Convert to nix.buildMachines format
  buildMachines = lib.mapAttrsToList (name: host: {
    hostName = "${name}.netbird.cloud";
    system = host.system;
    sshUser = host.sshUser or "nix-ssh";
    sshKey = config.sops.secrets.nix-builder-key.path;
    maxJobs = host.maxJobs;
    speedFactor = host.speedFactor;
    supportedFeatures = host.supportedFeatures;
    protocol = host.protocol or "ssh-ng";
  } // (lib.optionalAttrs ((keys.${name}.hostPublicKey or "") != "") (
    let
      rawKey = keys.${name}.hostPublicKey;
      fullPubKey = if lib.hasPrefix "ssh-ed25519 " rawKey then rawKey else "ssh-ed25519 ${rawKey}";
    in
    {
      publicHostKey = toBase64 fullPubKey;
    }
  ))) otherHosts;

  # Trust every recorded fleet binary-cache public key (all sites & hubs).
  trustedPublicKeys = lib.flatten (lib.mapAttrsToList (_: k:
    if (k.nixPublicKey or "") != "" then [ k.nixPublicKey ] else [ ]
  ) keys);

  # System-wide SSH known_hosts entry for each fleet member that has a
  # recorded hostPublicKey. Removes the chicken-and-egg where `nix-daemon`
  # can't TOFU host keys non-interactively.
  knownHostsConfig = lib.mapAttrs' (name: host:
    lib.nameValuePair "fleet-${name}" {
      hostNames = [ "${name}.netbird.cloud" ];
      publicKey = "ssh-ed25519 ${host.hostPublicKey}";
    }
  ) (lib.filterAttrs (_: k: (k.hostPublicKey or "") != "") keys);

in
{
  programs.ssh.knownHosts = knownHostsConfig;
  # Keep root/nix-daemon SSH builder connections from hanging forever when a
  # laptop builder (e.g. tungsten) suspends or changes Wi-Fi mid-build:
  # user ~/.ssh/config doesn't apply to root's nix-daemon.
  programs.ssh.extraConfig = ''
    Host *.netbird.cloud
      ConnectTimeout 5
      ServerAliveInterval 15
      ServerAliveCountMax 3
  '';

  # Nix configuration
  nix.settings = {
    builders-use-substitutes = true;
    # 3s gives NetBird DNS + systemd-resolved enough headroom (1s tripped
    # "Resolving timed out after 1000 milliseconds" on live peers under load).
    connect-timeout = 3;
    # Cut Nix's default 5 retries down to 2 so a hiccuping cache doesn't stall
    # every .narinfo in a closure.
    download-attempts = 2;
    # connect-timeout already fails fast past *offline* peers; this only
    # applies to peers that connected (alive). Keep it generous so a jittery
    # netbird link to butthead doesn't abort a large CUDA NAR mid-transfer
    # (butthead is the sole source for unfree CUDA — no fallback).
    stalled-download-timeout = 30;
    # Keep concurrent fetches modest: over a thin netbird link, 25 parallel
    # streams each get a starved slice and stall out. Fewer = more bandwidth
    # per NAR, fewer stall-timeouts.
    http-connections = 10;
    fallback = true;
    narinfo-cache-negative-ttl = 60;
    warn-dirty = false;
    # Match local max-jobs to the host's buildHosts concurrency (3 on butthead/
    # hierro, 2 on tungsten, 1 on smaller hosts); builders.slice caps CPU/RAM.
    max-jobs = lib.mkDefault (
      if buildHosts ? ${hostname} then buildHosts.${hostname}.maxJobs else 1
    );
    # Cores per build job (logicalCores / 2 on each host).
    cores = halfLogicalCores;
    # Expose local ccache dir into strict Nix sandboxes (`?` = skip if absent).
    extra-sandbox-paths = [ "/var/cache/ccache?" ];
    # Allow z-247 user to be a trusted user for remote builds. `nix-ssh` (the
    # locked role account remote builders connect as) must also be trusted so
    # it can receive *unsigned* build-input pushes over `nix-store --serve`.
    # Without this, copying a locally-built, unsigned input to a remote builder
    # fails with "cannot add path … lacks a signature by a trusted key" (peer
    # substitution still works because nix-serve signs at serve-time, but the
    # ssh build-input path does not).
    trusted-users = [ "z-247" "nix-ssh" ];
    # Sign locally-built paths with this host's nix-serve key (already in every
    # peer's trusted-public-keys) so they're trusted wherever they're copied.
    secret-key-files = "/var/lib/nix-serve/cache-priv-key.pem";
    extra-substituters = substituters;
    trusted-substituters = substituters;
    trusted-public-keys = trustedPublicKeys;
  };

  # Shared CPU- and memory-bounded cgroup slice for Nix builds:
  #   - CPUQuota = (logicalCores / 2) * 100%: caps combined build CPU so the
  #     other half of the machine's threads stays completely free.
  #   - MemoryHigh = 65%: kernel throttles compiler allocations & reclaims into
  #     zswap/swap gracefully instead of OOM-killing cc1plus/rustc.
  #   - MemoryMax  = 80%: hard ceiling so runaway builds never starve user.slice,
  #     desktop sessions, SSH, or host services.
  systemd.slices.builders = {
    description = "CPU- and memory-bounded slice for Nix builds";
    sliceConfig = {
      CPUQuota = "${toString (halfLogicalCores * 100)}%";
      CPUWeight = 20;
      MemoryHigh = "65%";
      MemoryMax = "80%";
    };
  };

  # Local-only compiler caches (ccache for Nix tuned C/C++ builds, sccache for
  # interactive Rust `cargo build` shells; no network L2 / distributed daemons).
  environment.systemPackages = lib.optionals isNativeX86_64 [
    pkgs.ccache
    pkgs.sccache
  ];
  environment.variables = lib.mkIf isNativeX86_64 {
    RUSTC_WRAPPER = "${pkgs.sccache}/bin/sccache";
    CARGO_INCREMENTAL = "0";
    SCCACHE_IDLE_TIMEOUT = "3600";
  };

  systemd.services.nix-daemon.serviceConfig = {
    Slice = "builders.slice";
    OOMScoreAdjust = 500;
    Nice = 19;
  };

  # Configure remote builders: NixOS renders the static roster to /etc/nix/machines,
  # while nix-builders-probe filters it every 60s into /run/nix-builders/machines
  # containing only peers currently reachable on TCP :22 over NetBird.
  # Sink nodes (empty `buildMachines`, i.e. hierro) build locally only.
  nix.buildMachines = buildMachines;
  nix.distributedBuilds = buildMachines != [ ];
  nix.settings.builders = lib.mkForce (
    if buildMachines != [ ] then "@/run/nix-builders/machines" else ""
  );

  systemd.tmpfiles.rules =
    lib.optionals (buildMachines != [ ]) [
      "d /run/nix-builders 0755 root root -"
      "f /run/nix-builders/machines 0644 root root -"
    ] ++ lib.optionals isNativeX86_64 [
      "d /var/cache/ccache 2775 root nixbld -"
    ] ++ lib.optionals (site == "mobile") [
      "d /run/nix-site-cache 0755 root root -"
      "f /run/nix-site-cache/hub 0644 root root - ${defaultMobileHub}.netbird.cloud"
    ];

  systemd.services.nix-builders-probe = lib.mkIf (buildMachines != [ ]) {
    description = "Filter /etc/nix/machines to currently online SSH builders";
    after = [ "network-online.target" "netbird.service" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "nix-builders-probe" ''
        set -euo pipefail
        mkdir -p /run/nix-builders
        tmp=/run/nix-builders/.machines.tmp
        : > "$tmp"
        if [ -r /etc/nix/machines ]; then
          while IFS= read -r line || [ -n "$line" ]; do
            case "$line" in
              ""|\#*) continue ;;
            esac
            uri=''${line%%[[:space:]]*}
            host=''${uri#*://}
            host=''${host#*@}
            host=''${host%%:*}
            if [ -n "$host" ] && ${pkgs.netcat-openbsd}/bin/nc -z -w1 "$host" 22 >/dev/null 2>&1; then
              printf '%s\n' "$line" >> "$tmp"
            fi
          done < /etc/nix/machines
        fi
        chmod 0644 "$tmp"
        mv -f "$tmp" /run/nix-builders/machines
      '';
    };
  };

  systemd.timers.nix-builders-probe = lib.mkIf (buildMachines != [ ]) {
    description = "Refresh online Nix remote builders every minute";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "15s";
      OnUnitActiveSec = "60s";
      AccuracySec = "10s";
    };
  };

  # Accept inbound remote-build connections on the shared nix-ssh role account.
  # Rolled by hand instead of `nix.sshServe` so the forced command can pin
  # `builders=""`: a build that ARRIVES here over ssh-ng is built locally and
  # never re-delegated to another remote. This is the half that breaks the
  # mutual-builder deadlock while still letting every host distribute its own
  # builds (distributedBuilds = true above). The per-connection `nix-daemon
  # --stdio` is a distinct process from this host's system daemon, so pinning
  # its builders empty does not affect the host's own outbound distribution.
  users.users.nix-ssh = {
    description = "Nix SSH store user";
    isSystemUser = true;
    group = "nix-ssh";
    shell = pkgs.bashInteractive;
    openssh.authorizedKeys.keys = [ buildKeys.nixBuilderPublicKey ];
  };
  users.groups.nix-ssh = { };

  services.openssh.enable = true;
  services.openssh.extraConfig = ''
    Match User nix-ssh
      AllowAgentForwarding no
      AllowTcpForwarding no
      PermitTTY no
      PermitTunnel no
      X11Forwarding no
      ForceCommand ${pkgs.coreutils}/bin/nice -n 19 ${config.nix.package.out}/bin/nix-daemon --stdio --option builders ""
    Match All
  '';

  # Binary cache serving via Harmonia (Rust async HTTP/2, replaces stalling Perl nix-serve).
  # Enabled on all regular (non-embedded) hosts so any nearby cache helps site peers.
  services.harmonia.cache = lib.mkIf enableHarmonia {
    enable = true;
    signKeyPaths = [ "/var/lib/nix-serve/cache-priv-key.pem" ];
    settings = {
      bind = "[::]:${toString harmoniaPort}";
      priority = 30;
    };
  };

  systemd.services.harmonia = lib.mkIf enableHarmonia {
    after = [ "nix-cache-keygen.service" ];
    wants = [ "nix-cache-keygen.service" ];
  };

  # Generate binary-cache signing key if it doesn't exist (reuses existing
  # /var/lib/nix-serve/cache-priv-key.pem path so fleet pubkeys stay valid).
  systemd.services.nix-cache-keygen = {
    description = "Generate Nix binary cache signing key";
    wantedBy = [ "multi-user.target" ];
    before = [ "nix-daemon.service" ] ++ lib.optional enableHarmonia "harmonia.service";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      if [ ! -f /var/lib/nix-serve/cache-priv-key.pem ]; then
        mkdir -p /var/lib/nix-serve
        ${pkgs.nix}/bin/nix-store --generate-binary-cache-key ${hostname}.netbird.cloud /var/lib/nix-serve/cache-priv-key.pem /var/lib/nix-serve/cache-pub-key.pem
        chmod 600 /var/lib/nix-serve/cache-priv-key.pem
        chmod 644 /var/lib/nix-serve/cache-pub-key.pem
        echo "Generated signing keys for ${hostname}"
        echo "Public key: $(cat /var/lib/nix-serve/cache-pub-key.pem)"
      fi
    '';
  };

  # Dynamic nearest-site Harmonia router for `mobile` hosts (defaults to `dub`,
  # measures TCP connect RTT to all site hubs every 60s, and fails fast when
  # offline so Nix immediately falls back to https://cache.nixos.org).
  systemd.services.nix-site-cache-probe = lib.mkIf (site == "mobile") {
    description = "Pick nearest reachable site Harmonia hub by TCP RTT";
    after = [ "network-online.target" "netbird.service" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "nix-site-cache-probe" ''
        set -euo pipefail
        exec ${pkgs.python3}/bin/python3 - <<'PY'
        import concurrent.futures, os, socket, time

        # Ordered with default site (`dub`) first so ties prefer dub.
        hubs = [
          "${defaultMobileHub}.netbird.cloud",
          ${lib.concatMapStringsSep ",\n          " (h: ''"${h}.netbird.cloud"'') (lib.filter (h: h != defaultMobileHub) allSiteHubs)}
        ]
        port = ${toString harmoniaPort}

        def probe(host):
            t0 = time.monotonic()
            try:
                with socket.create_connection((host, port), timeout=1.0):
                    return (time.monotonic() - t0, host)
            except OSError:
                return None

        with concurrent.futures.ThreadPoolExecutor(max_workers=len(hubs)) as ex:
            results = [r for r in ex.map(probe, hubs) if r is not None]

        # Empty string signals offline -> proxy rejects immediately so Nix falls
        # straight through to https://cache.nixos.org without waiting.
        chosen = min(results, key=lambda r: r[0])[1] if results else ""
        os.makedirs("/run/nix-site-cache", exist_ok=True)
        tmp = "/run/nix-site-cache/.hub.tmp"
        with open(tmp, "w") as f:
            f.write(chosen + "\n")
        os.chmod(tmp, 0o644)
        os.replace(tmp, "/run/nix-site-cache/hub")
        PY
      '';
    };
  };

  systemd.timers.nix-site-cache-probe = lib.mkIf (site == "mobile") {
    description = "Periodically re-probe nearest Harmonia site hub";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "10s";
      OnUnitActiveSec = "60s";
      AccuracySec = "10s";
    };
  };

  systemd.services.nix-site-cache-proxy = lib.mkIf (site == "mobile") {
    description = "Loopback TCP proxy routing 127.0.0.1:${toString mobileProxyPort} to nearest site Harmonia hub";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "simple";
      Restart = "always";
      RestartSec = "2s";
      DynamicUser = true;
      ExecStart = pkgs.writeShellScript "nix-site-cache-proxy" ''
        exec ${pkgs.python3}/bin/python3 - <<'PY'
        import asyncio, pathlib

        HUB_FILE = pathlib.Path("/run/nix-site-cache/hub")
        DEFAULT_HUB = "${defaultMobileHub}.netbird.cloud"
        UPSTREAM_PORT = ${toString harmoniaPort}
        LISTEN_PORT = ${toString mobileProxyPort}

        def current_hub():
            try:
                return HUB_FILE.read_text().strip()
            except OSError:
                return DEFAULT_HUB

        async def pipe(reader, writer):
            try:
                while True:
                    data = await reader.read(65536)
                    if not data:
                        break
                    writer.write(data)
                    await writer.drain()
            except Exception:
                pass
            finally:
                try:
                    writer.close()
                except Exception:
                    pass

        async def handle(client_r, client_w):
            hub = current_hub()
            if not hub:
                client_w.close()
                return
            try:
                up_r, up_w = await asyncio.wait_for(
                    asyncio.open_connection(hub, UPSTREAM_PORT), timeout=1.5
                )
            except Exception:
                client_w.close()
                return
            await asyncio.gather(pipe(client_r, up_w), pipe(up_r, client_w))

        async def main():
            srv = await asyncio.start_server(handle, "127.0.0.1", LISTEN_PORT)
            async with srv:
                await srv.serve_forever()

        asyncio.run(main())
        PY
      '';
    };
  };

  # Open Harmonia binary cache port on wt0 only when Harmonia is enabled
  networking.firewall.interfaces.wt0.allowedTCPPorts = lib.mkIf enableHarmonia [ harmoniaPort ];
}
;
}

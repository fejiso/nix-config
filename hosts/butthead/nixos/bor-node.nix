{ pkgs, lib, ... }:
# Polygon PoS read node (Bor v2 execution + Heimdall v2 consensus) for the
# polystack polychain firehose: local eth_getLogs/newHeads/txpool with no
# public-RPC throttling. Bor's WS (127.0.0.1:8546) is polychain's future
# rpc_ws once synced; HTTP RPC on 127.0.0.1:8545. Data on /mnt/bcachefs
# (53T volume, SSD read cache) — pbss path-scheme state + ~1.5-week tx/log
# index (history.transactions/logs = 500k @ 2s blocks ≈ 11.6 days).
#
# Bootstrap: `sudo systemctl start bor-snapshot-fetch` downloads the
# PublicNode PBSS+pebble snapshot (~6.5TB compressed) into the datadir, then
# bor catches up the gap itself (bor is MANUAL-START until then — a genesis
# sync on shared storage thrashes the archive array for weeks; measured
# 858 MB/s seq writes 2026-10-20, so the snapshot path itself is viable).
let
  borGenesis = pkgs.fetchurl {
    url = "https://github.com/0xPolygon/bor/releases/download/v2.10.1/genesis-mainnet-v1.json";
    hash = "sha256-KyxnVX1wPsHq6BeFyVIeIUpGTRQWRpyq6VLeZ8yi+Po=";
  };
  heimdallGenesis = pkgs.fetchurl {
    url = "https://storage.googleapis.com/mainnet-heimdallv2-genesis/migrated_dump-genesis.json";
    hash = "sha256-hD54XjQKQI2VK3qg2SQ1yUZDU29CarfD7hiL/caLhpk=";
  };
  # Upstream mainnet sentry configs (seeds/bootnodes baked in).
  heimdallConf = pkgs.runCommand "heimdall-mainnet-conf" { nativeBuildInputs = [ pkgs.dpkg pkgs.zstd ]; } ''
    dpkg-deb -x ${pkgs.fetchurl {
      # latest published MAINNET sentry config (v0.12.2 shipped amoy-only)
      url = "https://github.com/0xPolygon/heimdall-v2/releases/download/v0.12.1/heimdall-mainnet-sentry-config_v0.12.1-all.deb";
      hash = "sha256-/njS84CEsGFgSOOb8z7eK2CTItwBC5RvM4hHCn2MN2s=";
    }} .
    mkdir -p $out
    cp -r var/lib/heimdall/config $out/
  '';
  borData = "/mnt/bcachefs/bor";
  heimdallHome = "/mnt/bcachefs/heimdall";
  # Bootstrap mode was going to pin peering to the one full-history node —
  # SUPERSEDED 2026-10-21 by the pruned-snapshot path below (heimdall
  # snapshot-fetch restores h≈54.63M; remaining ~1.4M blocks sync fine from
  # pruned peers). Keep the full verified peer set always.
  # Archive-only bootstrap (2026-10-26): with 50+ pex-learned peers the
  # BlockPool's requests mostly land on pruned peers (they can't serve
  # <53.76M) → ~2 blk/s. Pin to the two full-history archives so EVERY
  # request is servable. EXCLUDES 103.60.111.230 (earliest 47.87M): its
  # max_packet_msg_payload_size >1024 makes its block responses arrive as
  # >1034B packets, which we reject → it can never actually serve us.
  # FLIP to false once past 53.76M (pruned peers join in then).
  heimdallBootstrapArchiveOnly = true;
  archiveNodePeers = "58c1a9189f569c526ec512e8ab8773a5e2861c28@157.90.130.204:26656,7f295ad86d3a9a47b297810b37fa9f99d38357e5@168.119.90.117:26656";
  # Live mainnet peers harvested 2026-10-20 from the Sept addrbook (probed
  # alive + verified on heimdallv2-137 at tip via their RPC /status). The 8
  # official sentry seeds handshake-and-drop (custom seed servers, capacity
  # shedding) — they never served us a single pex address; these full nodes do.
  extraHeimdallPeers = "4fd3d83669b6910270bcdd31f22f3404e3041c6d@103.60.111.230:26656,58c1a9189f569c526ec512e8ab8773a5e2861c28@157.90.130.204:26656,3b17b17e871e2d48b020e869757f4e08863ee08c@65.109.26.235:26656,1664b81d646516883008a855ff94bd40e9f166f1@51.210.155.95:26656,1c1c7a7f290bd60e541c4b787b86a1f2fa592850@148.251.8.7:26656,e0d3d261845418ef9540897498343ca1d07362a3@144.126.147.62:26656,7f295ad86d3a9a47b297810b37fa9f99d38357e5@168.119.90.117:26656";
  borConf = pkgs.writeText "bor-config.toml" ''
    chain = "mainnet"
    datadir = "${borData}/data"
    "db.engine" = "pebble"
    "state.scheme" = "path"
    syncmode = "full"
    # pbss does not support archive

    [p2p]
        maxpeers = 200
        port = 30303
        [p2p.discovery]
            static-nodes = [ "enode://48e6326841ce106f6b4e229a1be7e98a1d12be57e328b08cb461f6744ae4e78f5ec2340996ce9b40928a1a90137aadea13e25ca34774b52a3600d13a52c5c7bb@34.185.209.56:30303","enode://8ab6905fe76aa9001adb77135250e918db888cac216870c0e95cf26650d83d31d8c2c93d54c3333e0a2196517c41651d174b743ec3e11f44e595f62b77fec7ba@34.185.162.14:30303","enode://02e0b33cf60fb1f88f853c7c04830156151f4acd1c36173cd3fe1f375801fb4f5be5b3a89c98527915d37ed217752933c3faf4c820df740c9dd681294caebcf6@34.179.171.228:30303","enode://079c387b65b09674825462ea63c528ca996af7b03d19b1b2ab6557347434838067db6dd7ae5e0c2e08d5ba164117f3d7faffbf3e890cb91cffbdf45a433ddfce@35.246.166.189:30303","enode://191d06720948ae0119343e5798098f5b1f95a308174c4119d226da91833bc0176009bcc8bf5012e490500562d4d5b5427c307b01f3485b2e8351ac5afd946864@34.142.28.190:30303","enode://30a4651b245e9a0cec674b9ecb5a06ca01553aa727e14a77d0f1ccdb9e48a975f3be631505f417aae438be545ac3b290cd3ed00bef96efd7fb0fb7f916397b3f@34.39.56.114:30303","enode://b950b98b92e118551d79c7280b97ddfcdf3dacb620367ebd45e8382f8e69390df192055386221025ffd3c03912da2aadf668ae6ea7b35f391d82ef87452b3f02@34.147.169.102:30303","enode://5f6232dc546bf615c7b5bc1c896323340892a1c41097a89a1d38385a5d48bb02f9023377e526911a9da6e4112415aa9f3803cbeeef8243a2bfc4a3d0219ae69e@35.230.142.203:30303" ]
            dns = [ "enrtree://AKUEZKN7PSKVNR65FZDHECMKOJQSGPARGTPPBI7WS2VUL4EGR6XPC@pos.polygon-peers.io" ]

    [heimdall]
        url = "http://localhost:1317"

    [txpool]
        nolocals = true
        pricelimit = 25000000000
        accountslots = 16
        globalslots = 131072
        accountqueue = 64
        globalqueue = 131072
        lifetime = "1h30m0s"

    [miner]
        gaslimit = 45000000
        gasprice = "25000000000"

    [jsonrpc]
        ipcpath = "${borData}/bor.ipc"
        [jsonrpc.http]
            enabled = true
            port = 8545
            host = "127.0.0.1"
            api = ["eth", "net", "web3", "txpool", "bor"]
            vhosts = ["*"]
            corsdomain = ["*"]
        [jsonrpc.ws]
            enabled = true
            port = 8546
            host = "127.0.0.1"
            api = ["eth", "net", "web3", "txpool"]
            origins = ["*"]

    [gpo]
        ignoreprice = "25000000000"

    [telemetry]
        metrics = true

    [cache]
        cache = 4096

    # keep ~1.5 weeks of tx/log index (2s blocks ≈ 43.2k/day); state history
    # stays at the pbss default (90k blocks ≈ 2 days)
    [history]
      transactions = 500000
      logs = 500000
  '';
in {
  users.groups.bor = { };
  users.users.bor = {
    isSystemUser = true;
    group = "bor";
    home = borData;
  };

  systemd.tmpfiles.rules = [
    "d ${heimdallHome} 0755 bor bor -"
    "d ${heimdallHome}/config 0755 bor bor -"
    "d ${heimdallHome}/data 0755 bor bor -"
    "d ${borData} 0755 bor bor -"
    "d ${borData}/data 0755 bor bor -"
    # `d` only sets ownership at creation — the config dir ended up owned by
    # media-podman (2026-09-30) and `d` never repaired it, breaking sed -i in
    # heimdalld's preStart. `z` fixes mode/ownership of EXISTING dirs.
    "z ${heimdallHome} 0755 bor bor -"
    "z ${heimdallHome}/config 0755 bor bor -"
    "z ${heimdallHome}/data 0755 bor bor -"
    "z ${borData} 0755 bor bor -"
    "z ${borData}/data 0755 bor bor -"
  ];

  # One-shot bootstrap: PublicNode PBSS+pebble snapshot (base 0-75.8M +
  # part 75.8M-94.5M ≈ 6.5TB compressed). Download → extract → delete, one
  # file at a time (peak disk ≈ 12TB; the volume has 20T free). Manual:
  #   sudo systemctl start bor-snapshot-fetch
  #   journalctl -fu bor-snapshot-fetch
  systemd.services.bor-snapshot-fetch = {
    description = "Bor mainnet snapshot fetch+extract (PublicNode PBSS/pebble)";
    conflicts = [ "bor.service" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    unitConfig.RequiresMountsFor = borData;
    serviceConfig = {
      Type = "oneshot";
      User = "bor";
      Group = "bor";
      TimeoutStartSec = "infinity";
      RemainAfterExit = true;
    };
    path = with pkgs; [ curl lz4 gnutar coreutils ];
    script = ''
      set -euo pipefail
      cd ${borData}/data
      mkdir -p bor
      fetch() {
        name="$1"
        echo "== downloading $name"
        curl -fL -C - --retry 8 --retry-delay 30 -o "$name" \
          "https://snapshots.publicnode.com/$name"
        echo "== extracting $name"
        lz4 -dc "$name" | tar -xf - -C ${borData}/data/bor
        rm "$name"
        echo "== done $name"
      }
      fetch polygon-bor-base-0-75817088.tar.lz4
      fetch polygon-bor-part-75817089-94508047.tar.lz4
      echo "snapshot ready — start bor: sudo systemctl start bor"
    '';
  };

  # One-shot bootstrap: stakepool mainnet snapshot. PRUNED attempt
  # (heimdall-pruned-mainnet_34, 2026-10-01) was DEFECTIVE upstream — tar
  # missing the tail of application.db (live-tar race; MANIFEST refs tables
  # beyond EOF). FULL snapshot heimdall-mainnet_61 (2026-08-06, h≈50.9M,
  # 1.87TB tar.zst) is the fallback: its catch-up range 50.9M→53.5M is
  # servable by 103.60.111.230 (earliest 47.87M) + matic-full-node-de-2
  # (archive), the rest by every pruned peer. Written pre-Lugano (v0.11.0
  # era) — fine: Lugano changes are height-gated at 54.627M, and the earlier
  # AppHash panic was proven to be the corrupt bcachefs genesis, not v0.11.0
  # state. Manual:
  #   sudo systemctl stop heimdalld
  #   sudo systemctl start heimdall-snapshot-fetch   # stops heimdalld itself
  #   journalctl -fu heimdall-snapshot-fetch
  #   sudo systemctl start heimdalld
  systemd.services.heimdall-snapshot-fetch = {
    description = "Heimdall mainnet full snapshot fetch+extract (stakepool)";
    conflicts = [ "heimdalld.service" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    unitConfig.RequiresMountsFor = heimdallHome;
    serviceConfig = {
      Type = "oneshot";
      User = "bor";
      Group = "bor";
      TimeoutStartSec = "infinity";
      RemainAfterExit = true;
    };
    path = with pkgs; [ aria2 curl zstd gnutar coreutils ];
    script = ''
      set -euo pipefail
      cd ${heimdallHome}
      url="https://snap.stakepool.work/snapshots-stakepool/heimdall-mainnet_61.tar.zst"
      echo "== downloading $url (aria2c, 16 conns; curl fallback)"
      aria2c -x16 -s16 -c --max-tries=0 --retry-wait=10 -d . -o heimdall-snapshot.tar.zst "$url" \
        || curl -fL -C - --retry 8 --retry-delay 30 -o heimdall-snapshot.tar.zst "$url"
      echo "== wiping old data dir"
      rm -rf data
      echo "== extracting"
      zstd -dc heimdall-snapshot.tar.zst | tar -xf - -C ${heimdallHome}
      rm heimdall-snapshot.tar.zst
      echo "snapshot ready — start heimdall: sudo systemctl start heimdalld"
    '';
  };

  # Watchdog (2026-10-25): a total peer wipeout collapses the BlockPool's
  # maxPeerHeight to 0 → IsCaughtUp()==true → PERMANENT switch to consensus
  # mode (~1.5 blk/s vs ~6.5 in blocksync), never re-engaged. Seen twice in
  # 24h after home-internet EOF bursts. Detect (not catching_up AND >10k
  # blocks behind the public tip) → clear cs.wal → restart into blocksync.
  # NOTE: max_packet_msg_payload_size stays at the official 1024 — some peers
  # bump it (their >1KB packets get them dropped from us, cosmetic).
  systemd.services.heimdall-sync-watchdog = {
    description = "Force heimdalld back into blocksync if stuck in consensus behind tip";
    path = with pkgs; [ curl jq coreutils systemd ];
    serviceConfig.Type = "oneshot";
    script = ''
      set -uo pipefail
      st=$(curl -s -m 5 http://127.0.0.1:26657/status) || exit 0
      local_h=$(echo "$st" | jq -r '.result.sync_info.latest_block_height // "0"')
      catching=$(echo "$st" | jq -r '.result.sync_info.catching_up // "true"')
      tip=$(curl -s -m 8 https://tendermint-api.polygon.technology/status | jq -r '.result.sync_info.latest_block_height // "0"') || exit 0
      [ "''${local_h:-0}" = "0" ] && exit 0
      [ "''${tip:-0}" = "0" ] && exit 0
      if [ "$catching" = "false" ] && [ "$tip" -gt $((local_h + 10000)) ]; then
        echo "heimdalld in consensus at $local_h with tip $tip — clearing cs.wal + restart into blocksync"
        systemctl stop heimdalld
        rm -rf ${heimdallHome}/data/cs.wal
        systemctl start heimdalld
      fi
    '';
  };
  systemd.timers.heimdall-sync-watchdog = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnBootSec = "10min"; OnUnitActiveSec = "5min"; };
  };

  systemd.services.heimdalld = {
    description = "Polygon Heimdall v2 (consensus layer)";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    # NixOS unit default PATH has coreutils+gnused but NOT diffutils — `cmp`
    # was silently missing → the genesis guard never fired → full 2.36GB
    # recopy on every restart (flap loop #5774, 2026-10-20).
    path = [ pkgs.diffutils ];
    preStart = ''
      if [ ! -f ${heimdallHome}/config/node_key.json ]; then
        ${pkgs.heimdall-v2}/bin/heimdalld init butthead --home ${heimdallHome} || true
      fi
      # genesis copy: skip when identical (2.2 GB to the array was timing out
      # at the old 600s TimeoutStartSec on every restart → flap loop)
      if ! cmp -s ${heimdallGenesis} ${heimdallHome}/config/genesis.json; then
        cp -f ${heimdallGenesis} ${heimdallHome}/config/genesis.json
      fi
      # force the sentry reference configs (seeds/persistent_peers) — init
      # writes a default config.toml with EMPTY seeds if it runs first
      for f in config.toml app.toml client.toml; do
        cp -f ${heimdallConf}/config/$f ${heimdallHome}/config/$f
      done
      # The upstream template ships another host's identity (moniker
      # "ip-10-1-2-107", external_address "15.165.197.16:26656") — advertising
      # that address poisons our pex propagation. Reset both, and append the
      # verified live peers (extraHeimdallPeers) to persistent_peers — the
      # official sentries alone never let us past the handshake.
      sed -i \
        -e 's|^moniker = .*|moniker = "butthead"|' \
        -e 's|^external_address = .*|external_address = ""|' \
        ${heimdallHome}/config/config.toml
      ${if heimdallBootstrapArchiveOnly then ''
        sed -i \
          -e 's|^persistent_peers = .*|persistent_peers = "${archiveNodePeers}"|' \
          -e 's|^seeds = .*|seeds = ""|' \
          -e 's|^max_num_outbound_peers = .*|max_num_outbound_peers = 2|' \
          ${heimdallHome}/config/config.toml
      '' else ''
        sed -i \
          -e 's|^persistent_peers = "\(.*\)"|persistent_peers = "\1,${extraHeimdallPeers}"|' \
          ${heimdallHome}/config/config.toml
      ''}
      # heimdall-v2#616: pre-Zurich (h<47.88M) milestone validation rejects
      # blocks when the configured bor lacks the checkpoint target — pointing
      # at the local unsynced bor deadlocks heimdall at genesis AND bor waits
      # on heimdall. Use synced public bor RPCs until local bor catches up.
      sed -i 's|^bor_rpc_url = .*|bor_rpc_url = "https://polygon-bor-rpc.publicnode.com,https://polygon.drpc.org"|' \
        ${heimdallHome}/config/app.toml
      # iavl node cache: default 781k nodes (~0.3GB). 20M was tried and ate
      # 23GB+ RSS (2026-10-27, full-swap thrash) — 4M (~2-4GB) is the safe
      # middle ground for replay.
      sed -i 's|^iavl-cache-size = .*|iavl-cache-size = 4000000|' \
        ${heimdallHome}/config/app.toml
      # statesync DISABLED 2026-10-21: nobody on mainnet serves snapshots
      # (template ships snapshot-interval=0 → discovery finds nothing, verified
      # with 19 healthy peers). Blocksync from the 24.4M migration height with
      # the verified peer set instead. Keep the trust anchor around in case a
      # snapshot-serving peer shows up (flip enable to true + wipe data).
      sed -i \
        -e '/^\[statesync\]/,/^\[/ s|^enable = true|enable = false|' \
        -e '/^\[statesync\]/,/^\[/ s|^rpc_servers = .*|rpc_servers = "https://tendermint-api.polygon.technology,https://polygon-heimdall-rpc.publicnode.com"|' \
        -e '/^\[statesync\]/,/^\[/ s|^trust_height = .*|trust_height = 56006054|' \
        -e '/^\[statesync\]/,/^\[/ s|^trust_hash = .*|trust_hash = "69813B4864DF3B5A46C9FED8A92C778A60DD76766AC6A49F05958B9201C42A67"|' \
        -e '/^\[statesync\]/,/^\[/ s|^trust_period = .*|trust_period = "720h0m0s"|' \
        ${heimdallHome}/config/config.toml
    '';
    serviceConfig = {
      User = "bor";
      Group = "bor";
      ExecStart = "${pkgs.heimdall-v2}/bin/heimdalld start --home ${heimdallHome}";
      Restart = "on-failure";
      RestartSec = "5s";
      # Backstop against another cache-driven memory blowout: OOM-kill rather
      # than letting the box swap-thrash (blocksync resumes on restart).
      MemoryMax = "16G";
      LimitNOFILE = 65536;
      TimeoutStartSec = "2400s";
      TimeoutStopSec = "120s";
    };
  };

  # MANUAL START ONLY (no wantedBy): a from-genesis sync is impractical even
  # on healthy storage — fetch the snapshot first (bor-snapshot-fetch), then
  # `sudo systemctl start bor`. requires=heimdalld stays: bor needs the
  # consensus layer up.
  systemd.services.bor = {
    description = "Polygon Bor v2 (execution layer)";
    after = [ "heimdalld.service" "network-online.target" "bor-snapshot-fetch.service" ];
    wants = [ "network-online.target" ];
    requires = [ "heimdalld.service" ];
    preStart = ''
      cp -f ${borConf} ${borData}/config.toml
      if [ ! -d ${borData}/data/bor/chaindata ]; then
        ${pkgs.bor}/bin/bor init --datadir ${borData}/data ${borGenesis} || true
      fi
    '';
    serviceConfig = {
      User = "bor";
      Group = "bor";
      ExecStart = "${pkgs.bor}/bin/bor server --config ${borData}/config.toml";
      Restart = "on-failure";
      RestartSec = "5s";
      LimitNOFILE = 65536;
      TimeoutStartSec = "900s";
      TimeoutStopSec = "300s";
    };
  };

  # Bor config's ipcpath points at the datadir.
  environment.etc."bor/ipc-note".text = "bor ipc lives at ${borData}/bor.ipc";

  # P2P: bor 30303, heimdall 26656 (inbound improves peering; outbound-only
  # works with reduced peer counts — router port-forwards are the user's call).
  networking.firewall.allowedTCPPorts = [ 30303 26656 ];
  networking.firewall.allowedUDPPorts = [ 30303 ];
}

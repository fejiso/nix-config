{
  inputs,
  config,
  pkgs,
  ...
}:
# polystack on hierro: the fleet's ROOT site — trade host (~4ms from
# clob.polymarket.com) + the zenoh router every leaf peers with.
let
  quakeSeedScript = pkgs.writeShellScript "polystack-quake-seed" ''
    set -euo pipefail
    QDIR="/var/lib/polystack-quake/quake"
    mkdir -p "$QDIR"
    PF_DATA="/home/z-247/dev/poly_frame/data"

    # Seed a fast, read-only-consistent 45-day SQLite snapshot from poly_frame's
    # historical earthquakes-hierro.db on first boot so SeismicEvaluator and
    # `--quake-postmortem` start warm without copying 8.7 GB of M1-M4 history.
    if [ ! -s "$QDIR/earthquakes.db" ] && [ -s "$PF_DATA/earthquakes-hierro.db" ]; then
      TMP_DB="$QDIR/earthquakes.db.seed.tmp"
      rm -f "$TMP_DB"
      ${pkgs.sqlite}/bin/sqlite3 "$TMP_DB" <<'SQL'
PRAGMA journal_mode=WAL;
PRAGMA synchronous=NORMAL;
CREATE TABLE IF NOT EXISTS events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    event_id TEXT NOT NULL,
    source_id TEXT NOT NULL,
    kind TEXT NOT NULL,
    magnitude REAL,
    lat REAL,
    lon REAL,
    depth REAL,
    region TEXT,
    origin_time TEXT NOT NULL,
    received_at TEXT NOT NULL,
    station_count INTEGER,
    azimuthal_gap REAL,
    status TEXT,
    group_id TEXT,
    metadata_json TEXT,
    payload_json TEXT,
    mag_type TEXT,
    felt INTEGER,
    cdi REAL,
    mmi REAL,
    alert TEXT,
    tsunami INTEGER,
    sig INTEGER,
    nst INTEGER,
    dmin REAL,
    rms REAL,
    net TEXT,
    event_type TEXT,
    revision_id INTEGER,
    max_pga REAL,
    stations_total INTEGER,
    err_ns_km REAL,
    err_ew_km REAL,
    agency TEXT,
    feed TEXT,
    is_final INTEGER,
    updated_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_events_event_id ON events(event_id);
CREATE INDEX IF NOT EXISTS idx_events_source_id ON events(source_id);
CREATE INDEX IF NOT EXISTS idx_events_group_id ON events(group_id);
CREATE INDEX IF NOT EXISTS idx_events_origin_time ON events(origin_time);
CREATE INDEX IF NOT EXISTS idx_events_match_key ON events(event_id, source_id, origin_time);
PRAGMA user_version = 1;
ATTACH DATABASE 'file:/home/z-247/dev/poly_frame/data/earthquakes-hierro.db?mode=ro' AS src;
INSERT INTO main.events SELECT * FROM src.events WHERE origin_time >= datetime('now', '-45 days');
DETACH DATABASE src;
SQL
      mv -f "$TMP_DB" "$QDIR/earthquakes.db"
    fi

    if [ ! -s "$QDIR/earthquakes.db.usgs-rates.json" ] && [ -s "$PF_DATA/earthquakes-hierro.db.usgs-rates.json" ]; then
      cp -f "$PF_DATA/earthquakes-hierro.db.usgs-rates.json" "$QDIR/earthquakes.db.usgs-rates.json"
    fi
    for f in stations_cache.csv station_cooldowns.json; do
      if [ ! -s "$QDIR/$f" ] && [ -s "$PF_DATA/state/$f" ]; then
        cp -f "$PF_DATA/state/$f" "$QDIR/$f"
      fi
    done

    chown -R --reference=/var/lib/polystack-quake /var/lib/polystack-quake/quake
  '';
in
{
  services.polystack-zenohd.enable = true; # wt0:7447, mesh-only

  # Secrets live in the POLYSTACK repo (sops-encrypted); this host declares
  # which keys to decrypt into /run/secrets for systemd LoadCredential.
  sops.secrets.polymarket_private_key = {
    sopsFile = "${inputs.polystack}/config/secrets/polystack.yaml";
    key = "polymarket_private_key";
  };
  sops.secrets.polymarket_address = {
    sopsFile = "${inputs.polystack}/config/secrets/polystack.yaml";
    key = "polymarket_address";
  };
  sops.secrets.polystack_opendata_auth_key = {
    sopsFile = "${inputs.polystack}/config/secrets/polystack.yaml";
    key = "opendata_auth_key";
  };
  sops.secrets.polystack_telegram_bot_token = {
    sopsFile = "${inputs.polystack}/config/secrets/polystack.yaml";
    key = "telegram_bot_token";
  };

  # Week-1 interim env file for live `poly_frame` (`config/interim_polystack.toml`),
  # rendered by sops-nix so `poly_frame` needs neither age stdin nor broken secrets.json.age.
  sops.templates."poly_frame_interim.env" = {
    owner = "z-247";
    mode = "0400";
    content = ''
      POLYMARKET_PRIVATE_KEY=${config.sops.placeholder.polymarket_private_key}
      POLYMARKET_ADDRESS=${config.sops.placeholder.polymarket_address}
      TELEGRAM_BOT_TOKEN=${config.sops.placeholder.polystack_telegram_bot_token}
      OPENDATA_AUTH_KEY=${config.sops.placeholder.polystack_opendata_auth_key}
    '';
  };

  services.polystack.instances.main = {
    enable = true;
    mode = "trade";
    configFile = "${inputs.polystack}/config/fleet.toml";
    host = "hierro";
    loadCredentials = [ "POLYMARKET_PRIVATE_KEY:${config.sops.secrets.polymarket_private_key.path}" ];
  };

  # Dedicated Polymarket daily weather trading instance (`polystack-weather.service`),
  # running dual paper arms (`weather_snipe` + `weather_vector`) across all 17 cities.
  services.polystack.instances.weather = {
    enable = true;
    mode = "trade";
    configFile = "${inputs.polystack}/config/fleet.toml";
    host = "hierro-weather";
    loadCredentials = [
      "TELEGRAM_BOT_TOKEN:${config.sops.secrets.polystack_telegram_bot_token.path}"
    ];
  };

  # Dedicated seismic trading + in-house waveform ML/W-phase instance
  # (`polystack-quake.service`), isolated from `polystack-main.service`.
  services.polystack.instances.quake = {
    enable = true;
    package = inputs.polystack.packages.${pkgs.stdenv.hostPlatform.system}.quake-inhouse;
    mode = "trade";
    configFile = "${inputs.polystack}/config/fleet.toml";
    host = "hierro-quake";
    loadCredentials = [
      "OPENDATA_AUTH_KEY:${config.sops.secrets.polystack_opendata_auth_key.path}"
      "TELEGRAM_BOT_TOKEN:${config.sops.secrets.polystack_telegram_bot_token.path}"
    ];
    extraServiceConfig = {
      Nice = 5;
      CPUWeight = 50;
      MemoryHigh = "36G";
      BindReadOnlyPaths = [ "/var/lib/polystack-quake-assets" ];
      Environment = [
        "OMP_WAIT_POLICY=PASSIVE"
        "OMP_NUM_THREADS=1"
      ];
      ExecStartPre = [ "+${quakeSeedScript}" ];
    };
  };

  # Stage read-only static ML / W-phase / H3 Omori / SeedLink routing assets
  # outside /home so `ProtectHome = true` + `DynamicUser = true` can bind-mount
  # `/var/lib/polystack-quake-assets` cleanly without dangling symlinks.
  system.activationScripts.polystackQuakeAssets = ''
    ASET="/var/lib/polystack-quake-assets"
    PF_DATA="/home/z-247/dev/poly_frame/data"
    mkdir -p "$ASET"
    if [ -d "$PF_DATA/models" ]; then
      ${pkgs.rsync}/bin/rsync -a --delete "$PF_DATA/models/" "$ASET/models/"
    fi
    if [ -d "$PF_DATA/wphase_gf" ]; then
      ${pkgs.rsync}/bin/rsync -a --delete "$PF_DATA/wphase_gf/" "$ASET/wphase_gf/"
    fi
    if [ -d "$PF_DATA/state/fuggs_responses" ]; then
      ${pkgs.rsync}/bin/rsync -a --delete "$PF_DATA/state/fuggs_responses/" "$ASET/fuggs_responses/"
    fi
    if [ -f "$PF_DATA/omori_params.json" ]; then
      cp -f "$PF_DATA/omori_params.json" "$ASET/omori_params.json"
    fi
    if [ -f "$PF_DATA/state/station_routing.json" ]; then
      cp -f "$PF_DATA/state/station_routing.json" "$ASET/station_routing.json"
    fi
    chmod -R a+rX "$ASET"
  '';

  # hierro's hourly nix-builder pre-builds fleet closures: fetching the
  # git+ssh forgejo inputs as root needs the read-only deploy key.
  # SETUP (manual, once): register /root/.ssh/forgejo_deploy.pub as a
  # read-only deploy key on fer/polystack AND fer/polyboh in forgejo.
  system.activationScripts.rootForgejoSsh = ''
    mkdir -p /root/.ssh
    cat > /root/.ssh/config <<'CFG'
Host hierro.netbird.cloud localhost
  Port 2222
  User forgejo
  IdentityFile /root/.ssh/forgejo_deploy
  StrictHostKeyChecking accept-new
CFG
    chmod 700 /root/.ssh
    chmod 600 /root/.ssh/config
  '';
}

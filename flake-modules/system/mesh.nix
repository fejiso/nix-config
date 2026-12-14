{ ... }: {
  # Overlay/mesh networking aspect: yggdrasil + i2pd + Reticulum (rnsd/lxmd) +
  # microsocks. Opt-in (hosts add `config.flake.modules.nixos.mesh`); NOT part
  # of the universal `cli` base, so resource-constrained `embedded` boards don't
  # run it. Extracted from the old monolithic `default`.
  flake.modules.nixos.mesh =
{
  config,
  lib,
  pkgs,
  hostname,
  ...
}: let
  # Only the hubs (hierro, hispanas) act as Reticulum transport nodes, carry
  # the public-network footprint (ygg/I2P/public TCP hubs, TCP server) and run
  # the LXMF propagation daemon; every other host is a plain client that just
  # peers with the hubs over netbird. On non-hub hosts transport mode made
  # rnsd forward the whole public-hub path-request/announce flood to local
  # clients; when lxmd stalled, rnsd's unbounded per-client `bytes` transmit
  # buffer (LocalInterface.process_outgoing, O(n) append + slice per packet)
  # grew to GBs and pinned a core.
  hubs = [ "hierro" "hispanas" ];
  isHub = lib.elem hostname hubs;
in {
  # Mesh CLI tooling (moved out of base.nix systemPackages).
  environment.systemPackages = with pkgs; [
    python3Packages.rns
    python3Packages.nomadnet
    python3Packages.meshtastic
    yggdrasil
    i2pd
  ];

  # SOCKS5 proxy (was socks-proxy.nix).
  services.microsocks = {
    enable = true;
    ip = "0.0.0.0";
    port = 1080;
  };

  # Yggdrasil mesh networking
  services.yggdrasil = {
    enable = true;
    persistentKeys = true;
    settings = {
      Peers = [
        # Public peers - add more from https://publicpeers.neilalexander.dev/
        "tls://ygg.mkg20001.io:443"
        "tls://ygg-uplink.thingylabs.io:443"
      ];
    };
  };

  # I2P daemon (NixOS 26.11 freeform settings schema)
  services.i2pd = {
    enable = true;
    # ifname4 = "eth0" does not exist in the Nix build sandbox.
    checkConfig = false;
    settings = {
      ifname4 = "eth0";
      http = {
        enabled = true;
        address = "0.0.0.0";
      };
      httpproxy = {
        enabled = true;
        address = "0.0.0.0";
      };
      socksproxy = {
        enabled = true;
        address = "0.0.0.0";
      };
    };
  };

  # Reticulum Network Stack daemon (shared for all users).
  # Runs unprivileged (dynamic user); all ports are >1024 and clients reach the
  # shared instance via the 0777 /var/run/reticulum socket dir, so root was
  # never needed. Writable state lives in /var/lib/reticulum (StateDirectory);
  # the declarative config from /etc is linked in before start because RNS
  # expects the config file inside its config dir.
  systemd.services.rnsd = {
    description = "Reticulum Network Stack Daemon";
    after = [ "network.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "simple";
      DynamicUser = true;
      StateDirectory = "reticulum";
      ExecStartPre = "+${pkgs.coreutils}/bin/ln -sf /etc/reticulum/config /var/lib/reticulum/config";
      ExecStart = "${pkgs.python3Packages.rns}/bin/rnsd --service --config /var/lib/reticulum";
      Restart = "always";
    };
  };

  # Shared config directories
  systemd.tmpfiles.rules = [
    "d /etc/reticulum 0755 root root -"
    "d /var/run/reticulum 0777 root root -"
  ] ++ lib.optional isHub "d /etc/lxmf 0755 root root -";

  # Reticulum config for shared access
  environment.etc."reticulum/config".text = ''
    [reticulum]
    enable_transport = ${if isHub then "True" else "False"}
    share_instance = Yes
    shared_instance_port = 37428
    instance_control_port = 37429
    node_name = ${hostname}

    [logging]
    loglevel = 4

    [interfaces]
      [[Default Interface]]
        type = AutoInterface
        enabled = Yes
        group_id = reticulum

      # Netbird mesh: every host peers with every hub (except itself)
${lib.concatMapStrings (hub: "      [[Peer ${hub}]]\n        type = TCPClientInterface\n        enabled = yes\n        target_host = ${hub}.netbird.cloud\n        target_port = 4242\n") (lib.remove hostname hubs)}
      ${lib.optionalString isHub ''
      # ---- Hub-only: server + public network footprint ----
      [[TCP Server]]
        type = TCPServerInterface
        enabled = yes
        listen_ip = 0.0.0.0
        listen_port = 4242

      [[Yggdrasil Remote]]
        type = TCPClientInterface
        enabled = yes
        target_host = 201:5d78:af73:5caf:a4de:a79f:3278:71e5
        target_port = 4343
      [[rothbard_RNS_transport_ZA_ygg]]
        type = TCPClientInterface
        enabled = true
        target_host = 200:73eb:2e4:14be:aac7:90b3:784b:71a3
        target_port = 4242
      [[0rbit-yggdrasil]]
        type = TCPClientInterface
        enabled = true
        target_host = 200:978c:6347:8b49:f73e:ac69:daa:f71a
        target_port = 4242
      [[Int32 Pi(Ygg)]]
        type = TCPClientInterface
        enabled = true
        target_host = 200:b55c:7e7a:80fe:9e32:cded:55d2:91
        target_port = 4242

      [[RNS Testnet I2P Hub A]]
        type = I2PInterface
        enabled = yes
        peers = mrwqlsioq4hoo2lmeeud7dkfscnm7yxak7dmiyvsrnpfag3z5tsq.b32.i2p

      # Public Reticulum TCP hubs (geographically distributed)
      [[RNS Dublin]]
        type = TCPClientInterface
        enabled = yes
        target_host = dublin.connect.reticulum.network
        target_port = 4965

      [[RNS Frankfurt]]
        type = TCPClientInterface
        enabled = yes
        target_host = frankfurt.connect.reticulum.network
        target_port = 5377

      [[RNS BetweenTheBorders]]
        type = TCPClientInterface
        enabled = yes
        target_host = betweentheborders.com
        target_port = 4242

      [[acehoss]]
        type = TCPClientInterface
        enabled = yes
        target_host = rns.acehoss.net
        target_port = 4242

      [[Beleth RNS Hub]]
        type = TCPClientInterface
        enabled = yes
        target_host = rns.beleth.net
        target_port = 4242

      [[FireZen]]
        type = TCPClientInterface
        enabled = yes
        target_host = firezen.com
        target_port = 4242

      [[g00n.cloud Hub]]
        type = TCPClientInterface
        enabled = yes
        target_host = dfw.us.g00n.cloud
        target_port = 6969

      [[interloper node]]
        type = TCPClientInterface
        enabled = yes
        target_host = intr.cx
        target_port = 4242

      [[Jon's Node]]
        type = TCPClientInterface
        enabled = yes
        target_host = rns.jlamothe.net
        target_port = 4242

      [[mobilefabrik TCP]]
        type = TCPClientInterface
        enabled = yes
        target_host = phantom.mobilefabrik.com
        target_port = 4242

      [[noDNS1]]
        type = TCPClientInterface
        enabled = yes
        target_host = 202.61.243.41
        target_port = 4965

      [[noDNS2]]
        type = TCPClientInterface
        enabled = yes
        target_host = 193.26.158.230
        target_port = 4965

      [[NomadNode SEAsia TCP]]
        type = TCPClientInterface
        enabled = yes
        target_host = rns.jaykayenn.net
        target_port = 4242

      [[ON6ZQ]]
        type = TCPClientInterface
        enabled = yes
        target_host = reticulum.on6zq.be
        target_port = 4965

      [[0rbit-Net]]
        type = TCPClientInterface
        enabled = yes
        target_host = 93.95.227.8
        target_port = 49952

      [[Quad4 TCP Node 1]]
        type = TCPClientInterface
        enabled = yes
        target_host = rns.quad4.io
        target_port = 4242

      [[Quad4 TCP Node 2]]
        type = TCPClientInterface
        enabled = yes
        target_host = rns2.quad4.io
        target_port = 4242

      [[Quortal TCP Node]]
        type = TCPClientInterface
        enabled = yes
        target_host = reticulum.qortal.link
        target_port = 4242

      [[RNS.net.china]]
        type = TCPClientInterface
        enabled = yes
        target_host = rns.net.cn
        target_port = 4242

      [[RNS.net.in & RNS.in.net]]
        type = TCPClientInterface
        enabled = yes
        target_host = rns.net.in   # Domains rns.net.in and rns.in.net resolve to the same IP address; either can be used.
        target_port = 4242

      [[R-Net TCP]]
        type = TCPClientInterface
        enabled = yes
        target_host = istanbul.reserve.network
        target_port = 9034

      [[RNS bnZ-NODE01]]
        type = TCPClientInterface
        enabled = yes
        target_host = node01.rns.bnz.se
        target_port = 4242

      [[RNS COMSEC-RD]]
        type = TCPClientInterface
        enabled = yes
        target_host = 80.78.23.249
        target_port = 4242

      [[RNS HAM RADIO]]
        type = TCPClientInterface
        enabled = yes
        target_host = 135.125.238.229
        target_port = 4242

      [[RNS Testnet StoppedCold]]
        type = TCPClientInterface
        enabled = yes
        target_host = rns.stoppedcold.com
        target_port = 4242

      [[RNS_Transport_US-East]]
        type = TCPClientInterface
        enabled = yes
        target_host = 45.77.109.86
        target_port = 4965

      [[rtclm.de]]
        type = TCPClientInterface
        enabled = yes
        target_host = rtclm.de
        target_port = 4242

      [[SparkN0de]]
        type = TCPClientInterface
        enabled = yes
        target_host = aspark.uber.space
        target_port = 44860

      [[Sydney RNS]]
        type = TCPClientInterface
        enabled = yes
        target_host = sydney.reticulum.au
        target_port = 4242

      [[Tidudanka.com]]
        type = TCPClientInterface
        enabled = yes
        target_host = reticulum.tidudanka.com
        target_port = 37500
      ''}
  '';

  # Reticulum ports
  networking.firewall.allowedTCPPorts = lib.optional isHub 4242;  # TCP server (hubs only)
  networking.firewall.allowedUDPPorts = [ 29716 42671 ]; # AutoInterface multicast discovery

  # Environment variable so all apps use the shared Reticulum instance
  environment.variables.RNS_SHARED_INSTANCE = "Yes";

  # LXMF daemon for message and node announcement (hubs only). Also
  # unprivileged; state in /var/lib/lxmf with the /etc config linked in, same
  # as rnsd above.
  systemd.services.lxmd = lib.mkIf isHub {
    description = "LXMF Propagation Daemon";
    after = [ "network.target" "rnsd.service" ];
    bindsTo = [ "rnsd.service" ];
    wantedBy = [ "multi-user.target" ];
    environment = {
      RNS_SHARED_INSTANCE = "Yes";
    };
    serviceConfig = {
      Type = "simple";
      DynamicUser = true;
      StateDirectory = "lxmf";
      ExecStartPre = "+${pkgs.coreutils}/bin/ln -sf /etc/lxmf/config /var/lib/lxmf/config";
      # Top-level `pkgs.lxmf` sets `propagateRns = true` (whereas
      # `python3Packages.lxmf` omits `rns` to break a circular dependency).
      ExecStart = "${pkgs.lxmf}/bin/lxmd -p -s --config /var/lib/lxmf";
      Restart = "always";
      RestartSec = "5";
    };
  };

  # LXMF config
  environment.etc."lxmf/config" = lib.mkIf isHub { text = ''
    [propagation]
    enable_node = yes
    node_name = ${hostname}-fer-propagation
    announce_at_start = yes
    announce_interval = 30
    autopeer = yes
    message_storage_limit = 1024

    [lxmf]
    display_name = ${hostname}-propagation
    announce_at_start = no

    [logging]
    loglevel = 5
  ''; };
}
;
}

{ lib, ... }: {
  options.flake.modules = {
    nixos = lib.mkOption {
      type = lib.types.lazyAttrsOf lib.types.deferredModule;
      default = { };
      description = ''
        NixOS module classes contributed by flake-parts modules. Each name is
        a deferred module that accumulates contributions from every file that
        writes to `flake.modules.nixos.<name>`. Hosts compose by importing
        `config.flake.modules.nixos.default` plus any opt-in features.
      '';
    };

    homeManager = lib.mkOption {
      type = lib.types.lazyAttrsOf lib.types.deferredModule;
      default = { };
      description = "Home-manager module classes, same convention as `nixos`.";
    };

    darwin = lib.mkOption {
      type = lib.types.lazyAttrsOf lib.types.deferredModule;
      default = { };
      description = "nix-darwin module classes, same convention as `nixos`.";
    };
  };

  options.fleet.hosts = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = ''
      NixOS fleet hostnames (NetBird-resolvable) probed by gatus over SSH/SOCKS
      and rendered as matrix columns by the blinkenlights display.
    '';
  };

  options.fleet.routers = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = ''
      Router fleet hostnames (from the private repo's routers/registry.nix),
      probed by gatus over SSH and rendered as matrix columns.
    '';
  };

  options.fleet.services = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule {
      options = {
        host = lib.mkOption {
          type = lib.types.str;
          description = "Host running the service.";
        };
        port = lib.mkOption {
          type = lib.types.port;
          description = "Port the service listens on (on all interfaces / mesh).";
        };
        scheme = lib.mkOption {
          type = lib.types.enum [ "http" "https" ];
          default = "http";
          description = "Upstream scheme the service speaks.";
        };
        public = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Expose through the public ingress as <sub>.<domain> (subdomain map
            lives in the private repo's ingress-domains.nix). Non-public
            services are mesh-only.
          '';
        };
        sso = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Protect the ingress vhost with Authelia forward-auth (nginx
            auth_request, see flake-modules/system-modules/ingress.nix and
            authelia.nix). Only affects `public` services (the only ones with
            vhosts). Opt out for services whose clients can't do a browser
            SSO flow (mobile/desktop apps, APIs, git, webhooks).
          '';
        };
        buffering = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Whether nginx buffers proxied responses/requests for this vhost.
            Disable for media streaming servers (e.g. Emby) where buffering
            stalls HTTP Range seeks and live HLS/transcode streams.
          '';
        };
        healthPath = lib.mkOption {
          type = lib.types.str;
          default = "/";
          description = "Path used for health checks.";
        };
        group = lib.mkOption {
          type = lib.types.str;
          default = "Other";
          description = "Grouping label for dashboards/monitors.";
        };
        description = lib.mkOption {
          type = lib.types.str;
          default = "";
        };
        upstream = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "10.2.3.1:80";
          description = ''
            Full "host:port" override for the proxy/health-check target, for
            services that don't run on a nix-config host (LAN appliances,
            foreign machines). When null, the target is derived from
            host/port (loopback for same-host, <host>.netbird.cloud otherwise).
          '';
        };
      };
    });
    default = { };
    description = ''
      Fleet-wide service registry (single source of truth). Consumed by the
      ingress (nginx vhosts) and monitoring (Gatus endpoints) modules, so
      onboarding a service here wires up proxying and monitoring automatically.
    '';
  };
}

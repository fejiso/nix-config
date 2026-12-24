{ config, lib, inputs, ... }:
# Declarative nginx ingress, generated from the fleet.services registry
# (flake-modules/fleet-services.nix). Two flavors sharing one builder:
#
#   ingress-public  (butthead): TLS termination for <sub>.<domain> (per-vhost
#     ACME HTTP-01) on ports 8002/44302 (forwarded from router 80/443).
#   ingress-mesh    (hierro): public BACKUP ingress for <sub>.<meshDomain> —
#     TLS-terminated on hierro's public IPs (per-vhost ACME HTTP-01, hierro
#     owns the IP so no router flip needed), proxying to backends over the
#     mesh. Same subdomain->upstream mappings as the public flavor.
#
# Domains come from the `private` flake input (nix-config-private repo,
# <input>/ingress-domains.nix — hand-edited, never committed here).
let
  registry = config.fleet.services;
  fleetHosts = config.fleet.hosts;
  fleetRouters = config.fleet.routers;

  loadDomains = import (inputs.private + "/ingress-domains.nix");

  # Shared nginx config for one ingress instance. A NixOS module.
  # includeService: extra predicate on top of `public` (the mesh flavor uses
  # it to drop lan-upstream services it can't reach).
  # matrixPort: when set, also serve the blinkenlights ESP32 endpoints on that
  # port (plain HTTP): a PromQL proxy to VictoriaMetrics on hierro over the
  # mesh, plus the eval-time-generated matrix_config.json layout.
  mkIngress = { selfHost, domainAttr, tls, httpPort, httpsPort ? 443, includeService ? (_: true), matrixPort ? null }:
    { config, lib, pkgs, hostname, ... }:
    let
      domains = loadDomains;
      domain = domains.${domainAttr};

      publicServices = lib.filterAttrs (_: s: s.public && includeService s) registry;
      sub = name: domains.subdomains.${name} or name;
      # Local services are proxied via loopback so the ingress survives
      # netbird hiccups; cross-host goes over the mesh; `upstream` overrides
      # both for non-nix-config targets (LAN appliances).
      upstream = svc:
        if svc.upstream != null then svc.upstream
        else if svc.host == selfHost then "127.0.0.1:${toString svc.port}"
        else "${svc.host}.netbird.cloud:${toString svc.port}";
      # Authelia forward-auth endpoint (auth_request). butthead's public
      # ingress hits it on loopback; hierro's mesh ingress crosses the mesh.
      autheliaAuthz =
        if selfHost == "butthead" then "127.0.0.1:9091"
        else "butthead.netbird.cloud:9091";

      # Blinkenlights layout, generated at eval time from the fleet registries:
      # rows = ssh/socks pseudo-services + every fleet.services entry, columns
      # = NixOS hosts + routers (both capped at 32 for the LED matrix).
      matrixConfigFile = pkgs.writeText "matrix_config.json" (builtins.toJSON {
        version = 1;
        panels = 2;
        services = lib.take 32 ([ "ssh" "socks" ] ++ builtins.attrNames registry);
        hosts = lib.take 32 (fleetHosts ++ fleetRouters);
      });
    in
    {
      services.nginx = {
        enable = true;
        recommendedProxySettings = true;
        recommendedOptimisation = true;
        recommendedTlsSettings = tls;
        recommendedBrotliSettings = true;
        recommendedGzipSettings = true;
        clientMaxBodySize = "100m";
        additionalModules = [ pkgs.nginxModules.vts ];
        defaultHTTPListenPort = httpPort;

        appendHttpConfig = ''
          vhost_traffic_status_zone;

          # JSON access log to journald; vector picks it up and ships it to
          # VictoriaLogs on hierro (see services.vector below).
          log_format json_ingress escape=json '{"time":"$time_iso8601","remote_addr":"$remote_addr","vhost":"$host","request":"$request","status":$status,"bytes":$body_bytes_sent,"request_time":$request_time,"upstream":"$upstream_addr","upstream_time":"$upstream_response_time","referer":"$http_referer","user_agent":"$http_user_agent"}';
          access_log syslog:server=unix:/dev/log,severity=info json_ingress;
        '';

        # Per-service vhosts from the registry. Services with `sso = true`
        # (the default) sit behind Authelia forward-auth: nginx asks the
        # authz endpoint per request and bounces unauthenticated browsers to
        # the auth portal (Location header it returns carries the right
        # per-domain portal + rd redirect). Identity is passed upstream as
        # Remote-* headers for apps that support them.
        virtualHosts = lib.mapAttrs' (name: svc:
          lib.nameValuePair "${sub name}.${domain}" ({
            locations = {
              "/" = {
                proxyPass = "${svc.scheme}://${upstream svc}";
                proxyWebsockets = true;
                extraConfig = lib.optionalString (!svc.buffering) ''
                  proxy_buffering off;
                  proxy_request_buffering off;
                  proxy_read_timeout 300s;
                  proxy_send_timeout 300s;
                '' + lib.optionalString svc.sso ''
                  auth_request /authelia;
                  auth_request_set $redirection_url $upstream_http_location;
                  auth_request_set $authelia_cookie $upstream_http_set_cookie;
                  auth_request_set $user $upstream_http_remote_user;
                  auth_request_set $groups $upstream_http_remote_groups;
                  auth_request_set $name $upstream_http_remote_name;
                  auth_request_set $email $upstream_http_remote_email;
                  add_header Set-Cookie $authelia_cookie;
                  proxy_set_header Remote-User $user;
                  proxy_set_header Remote-Groups $groups;
                  proxy_set_header Remote-Name $name;
                  proxy_set_header Remote-Email $email;
                  # Use a named location for variable redirects: nginx treats
                  # `error_page 401 =302 $var` as an internal URI (causing a
                  # redirect cycle -> 500) unless the literal string starts with
                  # http:// or https://.
                  error_page 401 = @authelia_redirect;
                '';
              };
            } // lib.optionalAttrs svc.sso {
              # Authelia authz endpoint (4.38+ auth-request variant).
              # Host and X-Forwarded-* are already injected by
              # recommendedProxySettings; avoid duplicating them here.
              "= /authelia" = {
                proxyPass = "http://${autheliaAuthz}/api/authz/auth-request";
                extraConfig = ''
                  internal;
                  proxy_set_header X-Original-Method $request_method;
                  proxy_set_header X-Original-URL $scheme://$http_host$request_uri;
                  proxy_set_header Content-Length "";
                  proxy_pass_request_body off;
                  proxy_buffer_size 128k;
                  proxy_buffers 4 256k;
                  proxy_busy_buffers_size 256k;
                '';
              };
              "@authelia_redirect" = {
                extraConfig = ''
                  if ($redirection_url) {
                    return 302 $redirection_url;
                  }
                  return 401;
                '';
              };
            };
          } // lib.optionalAttrs tls {
            # Per-vhost HTTP-01 cert (no DNS API available — DNS is managed by
            # the home router). Issues once the router forwards port 80 here;
            # until then the acme module's self-signed fallback keeps nginx
            # running (validate with curl -k --resolve).
            forceSSL = true;
            enableACME = true;
          })
        ) publicServices // {
          # Catch-all: don't serve a random vhost for unknown Host/SNI.
          "_" = ({
            default = true;
            rejectSSL = tls;
            locations."/".return = "444";
          });
          # VTS per-vhost traffic stats in prometheus format, mesh-only.
          "vts-status" = {
            listen = [{ addr = "0.0.0.0"; port = 9977; }];
            locations."/status".extraConfig = ''
              vhost_traffic_status_display;
              vhost_traffic_status_display_format prometheus;
            '';
            locations."/".return = "404";
          };
        } // lib.optionalAttrs (matrixPort != null) {
          # Blinkenlights ESP32 endpoint: unauthenticated plain HTTP (LAN
          # gadget), wildcard bind — butthead's LAN address is a router DHCP
          # reservation, and nginx must not fail to bind if it changes.
          "matrix-lan" = {
            listen = [{ addr = "0.0.0.0"; port = matrixPort; }];
            locations."/api/v1/query" = {
              proxyPass = "http://hierro.netbird.cloud:8428/api/v1/query";
              extraConfig = ''
                proxy_buffering off;
                proxy_read_timeout 10s;
              '';
            };
            locations."= /matrix_config.json" = {
              alias = "${matrixConfigFile}";
              extraConfig = ''
                default_type application/json;
                add_header Cache-Control "public, max-age=3600";
              '';
            };
            locations."/".return = "404";
          };
        };
      } // lib.optionalAttrs tls {
        defaultSSLListenPort = httpsPort;
      };

      networking.firewall.interfaces.wt0.allowedTCPPorts = [ 9977 ];

      # Ensure nginx resolves *.netbird.cloud upstreams only after NetBird & resolved are up.
      systemd.services.nginx.after = [ "netbird-setup.service" "systemd-resolved.service" ];
      systemd.services.nginx-config-reload.after = [ "netbird-setup.service" "systemd-resolved.service" ];

      # Ship the JSON access log to VictoriaLogs on hierro.
      services.vector = {
        enable = true;
        journaldAccess = true;
        settings = {
          sources.nginx = {
            type = "journald";
            include_units = [ "nginx.service" ];
          };
          transforms.nginx_access = {
            type = "remap";
            inputs = [ "nginx" ];
            # Non-JSON lines (error log etc.) fail the parse and are dropped.
            source = ''
              . = parse_json!(.message)
              .log_source = "nginx-access"
              .host = "${hostname}"
            '';
          };
          sinks.victorialogs = {
            type = "http";
            inputs = [ "nginx_access" ];
            uri = "http://hierro.netbird.cloud:9428/insert/jsonline?_stream_fields=host,log_source&_time_field=time";
            encoding.codec = "json";
            framing.method = "newline_delimited";
          };
        };
      };
    };

in
{
  # Public ingress (butthead). Listens on 8002/44302 (replacing
  # nginx-proxy-manager on the ports the home router already forwards 80/443 to).
  flake.modules.nixos.ingress-public = { config, ... }: {
    imports = [
      (mkIngress {
        selfHost = "butthead";
        domainAttr = "domain";
        tls = true;
        httpPort = 8002;
        httpsPort = 44302;
        matrixPort = 8428;
      })
    ];

    # Production Let's Encrypt per-vhost certs via HTTP-01 (router forwards
    # external 80/443 -> butthead 8002/44302).
    security.acme = {
      acceptTerms = true;
      defaults.email = loadDomains.acmeEmail;
      # All certs feed nginx; renewals reload it without dropping connections.
      defaults.reloadServices = [ "nginx" ];
      defaults.group = "nginx";
    };

    # Ingress ports (8002/44302 forwarded from router 80/443; 8428 = blinkenlights
    # matrix endpoint on LAN).
    networking.firewall.allowedTCPPorts = [ 8002 44302 8428 ];
  };


  # Backup ingress (hierro): same mappings, TLS-terminated on hierro's
  # public IPs. *.<meshDomain> has a wildcard record -> hierro, so this
  # is the working path when the home line (butthead ingress) is down.
  # LAN-upstream services (router/router3) are excluded — hierro can't reach
  # the home LAN. Vhosts listen on the wildcard address: n8n.nix also listens
  # on the wildcard, so server_name routing decides (explicit-address binds
  # would create separate sockets and shadow each other).
  flake.modules.nixos.ingress-mesh = { ... }: {
    imports = [
      (mkIngress {
        selfHost = "hierro";
        domainAttr = "meshDomain";
        tls = true;
        httpPort = 80;
        includeService = svc: svc.upstream == null;
      })
    ];

    # Production Let's Encrypt, per-vhost HTTP-01 (hierro owns the public IP;
    # the staging endpoint is only in butthead's ingress-public bring-up).
    # Owns ACME on hierro — n8n's vhost certs use these defaults too.
    security.acme = {
      acceptTerms = true;
      defaults.email = loadDomains.acmeEmail;
      defaults.reloadServices = [ "nginx" ];
      defaults.group = "nginx";
    };

    networking.firewall.interfaces.wt0.allowedTCPPorts = [ 80 443 ];
  };
}

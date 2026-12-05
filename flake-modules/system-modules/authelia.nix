{ config, lib, inputs, ... }:
# Authelia SSO portal on butthead, protecting the ingress vhosts via nginx
# forward-auth (auth_request — see flake-modules/system-modules/ingress.nix,
# which reads the per-service `sso` flag from this registry).
#
# Runs co-located with the public ingress; the mesh ingress on hierro reaches
# the authz endpoint over netbird (port 9091 is opened on wt0 only).
#
# Secrets (secrets/authelia.yaml in the nix-config-private repo — generate
# with scripts/setup-authelia-secrets.sh there):
#   jwt_secret, session_secret, storage_encryption_key: random 64-hex strings
#   users_database: file-based user DB (argon2id hashes), the whole file as
#     one YAML string key; adding a friend = edit + redeploy.
#
# The portal vhost is the registry entry `auth` below (auth.<domain> and
# auth.<meshDomain>); the entry sets sso = false to avoid the chicken-and-egg.
#
# Mesh SSO runs over TLS: auth.<meshDomain> is served by hierro's backup
# ingress (ingress-mesh, per-vhost LE certs), so the https authelia_url
# satisfies Authelia's validation and Secure cookies work.
let
  loadDomains = import (inputs.private + "/ingress-domains.nix");
in
{
  # Registry entry: generates the auth.<domain> / auth.<meshDomain> vhosts.
  fleet.services.auth = {
    host = "butthead";
    port = 9091;
    public = true;
    sso = false; # the portal can't require its own auth
    group = "Infra";
    description = "SSO portal (Authelia)";
    healthPath = "/api/health";
  };

  flake.modules.nixos.authelia = { config, pkgs, ... }:
    let
      domains = loadDomains;
      smtpBridgePort = 2525;

      # Minimal loopback-only RFC 5321 SMTP -> Pushover bridge for Authelia's
      # native SMTP notifier (Authelia has no built-in Pushover/webhook notifier).
      # Uses stdlib Python only, never writes codes to disk, ignores Authelia's
      # startup check (which sends no DATA), and returns SMTP 451 if Pushover fails.
      pushoverSmtpBridge = pkgs.writers.writePython3 "authelia-pushover-smtp" { } ''
        import email
        import email.policy
        import os
        import re
        import socket
        import socketserver
        import sys
        import urllib.error
        import urllib.parse
        import urllib.request

        LISTEN_HOST = "127.0.0.1"
        LISTEN_PORT = ${toString smtpBridgePort}
        PUSHOVER_API = "https://api.pushover.net/1/messages.json"
        URL_RE = re.compile(r"https?://[^\s<>\"')]+")


        def sd_notify(msg: str) -> None:
            addr = os.environ.get("NOTIFY_SOCKET")
            if not addr:
                return
            if addr.startswith("@"):
                addr = "\0" + addr[1:]
            with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as s:
                s.sendto(msg.encode("utf-8"), addr)


        def read_credential(name: str) -> str:
            cred_dir = os.environ["CREDENTIALS_DIRECTORY"]
            with open(os.path.join(cred_dir, name), "r", encoding="utf-8") as f:
                return f.read().strip()


        def extract_plain_body(msg: email.message.EmailMessage) -> str:
            if msg.is_multipart():
                part = msg.get_body(preferencelist=("plain",))
                if part is not None:
                    return part.get_content()
                for sub in msg.walk():
                    if sub.get_content_type() == "text/plain":
                        return sub.get_content()
            content = msg.get_content()
            return content if isinstance(content, str) else str(content)


        def clean_body(text: str) -> str:
            lines = [line.rstrip() for line in text.replace("\r\n", "\n").splitlines()]
            collapsed = re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip()
            return collapsed[:1024]


        def pick_action_url(body: str) -> str | None:
            for match in URL_RE.findall(body):
                url = match.rstrip(".,;:")
                # Never bind a revocation link to the notification tap action.
                if "revoke" in url.lower():
                    continue
                return url[:512]
            return None


        def send_pushover(raw_email: bytes) -> None:
            msg = email.message_from_bytes(raw_email, policy=email.policy.default)
            title = str(msg.get("Subject", "Authelia Notification")).strip()[:250]
            body = clean_body(extract_plain_body(msg))
            if not body:
                body = "(empty notification)"

            payload = {
                "token": read_credential("pushover-app-token"),
                "user": read_credential("pushover-user-key"),
                "title": title,
                "message": body,
                "priority": "1",
            }
            action_url = pick_action_url(body)
            if action_url:
                payload["url"] = action_url
                payload["url_title"] = "Open Authelia"

            api_url = os.environ.get("PUSHOVER_API_URL", PUSHOVER_API)
            req = urllib.request.Request(
                api_url,
                data=urllib.parse.urlencode(payload).encode("utf-8"),
                method="POST",
            )
            with urllib.request.urlopen(req, timeout=15) as resp:
                if resp.status != 200:
                    raise RuntimeError(f"Pushover HTTP {resp.status}")


        class SmtpHandler(socketserver.StreamRequestHandler):
            timeout = 30

            def send_line(self, line: str) -> None:
                self.wfile.write((line + "\r\n").encode("utf-8"))
                self.wfile.flush()

            def handle(self) -> None:
                self.send_line("220 localhost ESMTP authelia-pushover-smtp")
                while True:
                    raw = self.rfile.readline(65536)
                    if not raw:
                        break
                    line = raw.decode("utf-8", errors="replace").rstrip("\r\n")
                    verb = line.split(" ", 1)[0].upper() if line else ""

                    if verb == "EHLO":
                        self.send_line("250-localhost")
                        self.send_line("250-SIZE 1048576")
                        self.send_line("250 8BITMIME")
                    elif verb == "HELO":
                        self.send_line("250 localhost")
                    elif verb in ("MAIL", "RCPT", "RSET", "NOOP"):
                        self.send_line("250 OK")
                    elif verb == "QUIT":
                        self.send_line("221 Bye")
                        break
                    elif verb == "DATA":
                        self.send_line("354 End data with <CR><LF>.<CR><LF>")
                        chunks: list[bytes] = []
                        total = 0
                        while True:
                            dline = self.rfile.readline(65536)
                            if not dline:
                                return
                            if dline in (b".\r\n", b".\n"):
                                break
                            # RFC 5321 dot-unstuffing
                            if dline.startswith(b".."):
                                dline = dline[1:]
                            total += len(dline)
                            if total <= 1048576:
                                chunks.append(dline)
                        try:
                            send_pushover(b"".join(chunks))
                        except Exception as exc:
                            print(
                                f"Pushover delivery failed: {exc}",
                                file=sys.stderr,
                                flush=True,
                            )
                            self.send_line(
                                "451 Temporary failure delivering to Pushover"
                            )
                        else:
                            print(
                                "Delivered Authelia notification via Pushover",
                                flush=True,
                            )
                            self.send_line("250 OK")
                    else:
                        self.send_line("502 Command not implemented")


        class ReusableThreadingTCPServer(socketserver.ThreadingTCPServer):
            allow_reuse_address = True
            daemon_threads = True


        def main() -> None:
            host = os.environ.get("SMTP_LISTEN_HOST", LISTEN_HOST)
            port = int(os.environ.get("SMTP_LISTEN_PORT", str(LISTEN_PORT)))
            with ReusableThreadingTCPServer((host, port), SmtpHandler) as srv:
                sd_notify("READY=1")
                print(f"Listening on {host}:{port}", flush=True)
                srv.serve_forever()


        if __name__ == "__main__":
            main()
      '';
    in
    {
      sops.secrets = {
        authelia-jwt-secret = {
          sopsFile = "${inputs.private}/secrets/authelia.yaml";
          key = "jwt_secret";
        };
        authelia-session-secret = {
          sopsFile = "${inputs.private}/secrets/authelia.yaml";
          key = "session_secret";
        };
        authelia-storage-key = {
          sopsFile = "${inputs.private}/secrets/authelia.yaml";
          key = "storage_encryption_key";
        };
        authelia-users-db = {
          sopsFile = "${inputs.private}/secrets/authelia.yaml";
          key = "users_database";
        };
      };

      # The authelia unit runs with PrivateUsers=true, so its uid can't read
      # root-owned files in /run/secrets. Copy the secrets through templates:
      # /run/secrets/rendered is world-traversable (same pattern as gatus).
      sops.templates = {
        "authelia-jwt-secret" = {
          mode = "0444";
          content = config.sops.placeholder.authelia-jwt-secret;
        };
        "authelia-session-secret" = {
          mode = "0444";
          content = config.sops.placeholder.authelia-session-secret;
        };
        "authelia-storage-key" = {
          mode = "0444";
          content = config.sops.placeholder.authelia-storage-key;
        };
        "authelia-users-db" = {
          mode = "0444";
          content = config.sops.placeholder.authelia-users-db;
        };
      };

      # Session storage (Authelia requires Redis).
      services.redis.servers.authelia = {
        enable = true;
        bind = "127.0.0.1";
        port = 6380;
      };

      services.authelia.instances.main = {
        enable = true;
        secrets = {
          jwtSecretFile = config.sops.templates."authelia-jwt-secret".path;
          sessionSecretFile = config.sops.templates."authelia-session-secret".path;
          storageEncryptionKeyFile = config.sops.templates."authelia-storage-key".path;
        };
        settings = {
          theme = "dark";
          log.level = "info";

          # Loopback for the local public ingress + wt0 for hierro's mesh
          # ingress; the firewall below restricts 9091 to wt0.
          server.address = "tcp://0.0.0.0:9091";

          authentication_backend = {
            # Users are managed declaratively in sops; no SMTP notifier, so
            # self-service password flows can't work anyway.
            password_change.disable = true;
            password_reset.disable = true;
            file.path = config.sops.templates."authelia-users-db".path;
          };

          access_control = {
            default_policy = "deny";
            rules = [
              {
                domain = [ "*.${domains.domain}" "*.${domains.meshDomain}" ];
                policy = "two_factor";
              }
            ];
          };

          session = {
            cookies = [
              {
                domain = domains.domain;
                authelia_url = "https://auth.${domains.domain}";
              }
              {
                domain = domains.meshDomain;
                authelia_url = "https://auth.${domains.meshDomain}";
              }
            ];
            redis = {
              host = "127.0.0.1";
              port = 6380;
            };
          };

          regulation = {
            max_retries = 5;
            find_time = "2m";
            ban_time = "10m";
          };

          # StateDirectory=authelia-main (set by the nixpkgs module).
          storage.local.path = "/var/lib/authelia-main/db.sqlite3";

          # Deliver one-time codes & identity-verification notifications via Pushover
          # through the local loopback-only SMTP bridge (`authelia-pushover-smtp.service`).
          notifier = {
            disable_startup_check = false;
            smtp = {
              address = "smtp://127.0.0.1:${toString smtpBridgePort}";
              timeout = "15s";
              sender = "Authelia <authelia@${domains.domain}>";
              identifier = "localhost";
              subject = "[Authelia] {title}";
              startup_check_address = "test@authelia.com";
              disable_require_tls = true;
              disable_html_emails = true;
            };
          };
        };
      };

      systemd.services.authelia-pushover-smtp = {
        description = "Loopback SMTP-to-Pushover bridge for Authelia notifications";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "notify";
          ExecStart = "${pushoverSmtpBridge}";
          Restart = "always";
          RestartSec = "2s";
          DynamicUser = true;
          LoadCredential = [
            "pushover-app-token:${config.sops.secrets.pushover-app-token.path}"
            "pushover-user-key:${config.sops.secrets.pushover-user-key.path}"
          ];
          NoNewPrivileges = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
        };
      };

      systemd.services.authelia-main = {
        after = [ "redis-authelia.service" "authelia-pushover-smtp.service" ];
        requires = [ "redis-authelia.service" "authelia-pushover-smtp.service" ];
      };

      # Mesh-only: hierro's nginx auth_request + browsers hitting
      # auth.<meshDomain>. Not opened on the public/LAN interfaces.
      networking.firewall.interfaces.wt0.allowedTCPPorts = [ 9091 ];
    };
}

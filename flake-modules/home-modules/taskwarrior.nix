{ ... }: {
  flake.modules.homeManager.taskwarrior =
    { config, lib, pkgs, inputs, ... }:
    let
      cfg = config.programs.taskwarrior;
      suiteCfg = config.programs.taskwarrior-suite;

      syncSecretFile = "${inputs.private}/secrets/taskwarrior.yaml";
      hasSyncSecret = builtins.pathExists syncSecretFile;
      syncConfigPath = "${config.xdg.configHome}/task/sync.taskrc";
      meshDomain = (import "${inputs.private}/ingress-domains.nix").meshDomain;

      # Wrap timewarrior's upstream hook so it is always executable, uses the
      # Nix-store python3 directly (ignoring /usr/bin/env shebang differences),
      # and finds `timew` on PATH even in non-interactive hook environments.
      timewHook = pkgs.writeShellScript "on-modify.timewarrior" ''
        export PATH="${lib.makeBinPath [ suiteCfg.timewarrior.package ]}:$PATH"
        exec ${pkgs.python3}/bin/python3 ${suiteCfg.timewarrior.package}/share/doc/timew/ext/on-modify.timewarrior "$@"
      '';
    in
    {
      options.programs.taskwarrior-suite = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Enable the fleet Taskwarrior 3 + VIT + Timewarrior suite";
        };

        syncServerOrigin = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = "https://taskchampion.${meshDomain}";
          description = "TaskChampion sync server origin URL (set null to keep local-only)";
        };

        vit = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Install VIT (Visual Interactive Taskwarrior TUI)";
          };

          package = lib.mkOption {
            type = lib.types.package;
            default =
              if cfg.package != null
              then pkgs.vit.override { taskwarrior2 = cfg.package; }
              else pkgs.vit;
            defaultText = lib.literalExpression "pkgs.vit.override { taskwarrior2 = config.programs.taskwarrior.package; }";
            description = "VIT package wired against Taskwarrior 3";
          };
        };

        timewarrior = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Install Timewarrior (timew) and wire the Taskwarrior on-modify hook";
          };

          package = lib.mkOption {
            type = lib.types.package;
            default = pkgs.timewarrior;
            defaultText = lib.literalExpression "pkgs.timewarrior";
            description = "Timewarrior package";
          };

          enableHook = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Install the on-modify.timewarrior hook into Taskwarrior's hooks dir";
          };
        };
      };

      config = lib.mkIf suiteCfg.enable {
        programs.taskwarrior = {
          enable = lib.mkDefault true;
          package = lib.mkDefault pkgs.taskwarrior3;
          dataLocation = lib.mkDefault "${config.xdg.dataHome}/task";
          config = lib.optionalAttrs (suiteCfg.syncServerOrigin != null) {
            sync.server.origin = lib.mkDefault suiteCfg.syncServerOrigin;
          };
          extraConfig = ''
            # --- AXIS 1: IMPORTANCE (MoSCoW mapped to native Priority) ---
            uda.priority.label=Tier
            urgency.uda.priority.H.coefficient=9.0
            urgency.uda.priority.M.coefficient=4.5
            urgency.uda.priority.L.coefficient=1.5

            # --- AXIS 2: URGENCY (Dynamic Time + Manual Override) ---
            # 1. Hard deadline curve (scales from ~2.4 at 14d out -> 12.0 when overdue)
            urgency.due.coefficient=12.0

            # 2. Manual 'urgent' flag for sudden fires with no calendar date ("+urg")
            urgency.user.tag.urg.coefficient=6.0
            urgency.tags.coefficient=0.0

            # 3. Anti-staleness drift (0 -> 5.0 over 90 days)
            urgency.age.coefficient=5.0
            urgency.age.max=90

            # --- STATE & EFFORT MODIFIERS ---
            urgency.active.coefficient=20.0       # Started tasks stay locked at #1-3
            urgency.blocking.coefficient=4.0      # Unblocking another task boosts urgency
            urgency.blocked.coefficient=-8.0      # Blocked tasks sink out of sight
            urgency.waiting.coefficient=-15.0     # Deferred/recurring-future tasks stay hidden

            # Sync credentials (sync.server.client_id + sync.encryption_secret),
            # rendered from sops-nix when private/secrets/taskwarrior.yaml exists.
            include ${syncConfigPath}
          '';
        };

        home.packages =
          lib.optional suiteCfg.vit.enable suiteCfg.vit.package
          ++ lib.optional suiteCfg.timewarrior.enable suiteCfg.timewarrior.package;

        # Ensure both `task` and `vit` always resolve the exact XDG config/data
        # locations instead of falling back to legacy ~/.taskrc / ~/.task.
        home.sessionVariables = {
          TASKRC = "${config.xdg.configHome}/task/taskrc";
          TASKDATA = cfg.dataLocation;
        };

        home.file = lib.mkIf (suiteCfg.timewarrior.enable && suiteCfg.timewarrior.enableHook) {
          "${cfg.dataLocation}/hooks/on-modify.timewarrior".source = timewHook;
        };

        # Render sync.server.client_id + sync.encryption_secret from sops when
        # private/secrets/taskwarrior.yaml exists (same pattern as users.yaml).
        sops = lib.mkIf hasSyncSecret {
          secrets = {
            taskwarrior-client-id = {
              sopsFile = syncSecretFile;
              key = "client_id";
            };
            taskwarrior-encryption-secret = {
              sopsFile = syncSecretFile;
              key = "encryption_secret";
            };
          };
          templates."taskwarrior-sync.taskrc" = {
            path = syncConfigPath;
            mode = "0600";
            content = ''
              sync.server.client_id=${config.sops.placeholder.taskwarrior-client-id}
              sync.encryption_secret=${config.sops.placeholder.taskwarrior-encryption-secret}
            '';
          };
        };

        # Keep `include ${syncConfigPath}` error-free before secrets exist or on
        # hosts without ~/.config/sops/age/keys.txt, while removing an empty
        # placeholder before sops-nix symlinks the rendered template in place.
        home.activation.ensureTaskwarriorSyncRc = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          mkdir -p ${lib.escapeShellArg (dirOf syncConfigPath)}
          ${if hasSyncSecret then ''
            if [ -e ${lib.escapeShellArg config.sops.age.keyFile} ]; then
              if [ -f ${lib.escapeShellArg syncConfigPath} ] && [ ! -L ${lib.escapeShellArg syncConfigPath} ] && [ ! -s ${lib.escapeShellArg syncConfigPath} ]; then
                rm -f ${lib.escapeShellArg syncConfigPath}
              fi
            elif [ ! -e ${lib.escapeShellArg syncConfigPath} ]; then
              install -m 0600 /dev/null ${lib.escapeShellArg syncConfigPath}
            fi
          '' else ''
            if [ ! -e ${lib.escapeShellArg syncConfigPath} ]; then
              install -m 0600 /dev/null ${lib.escapeShellArg syncConfigPath}
            fi
          ''}
        '';
      };
    };
}

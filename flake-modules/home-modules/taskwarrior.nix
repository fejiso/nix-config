{ ... }: {
  flake.modules.homeManager.taskwarrior =
    { config, lib, pkgs, inputs, ... }:
    let
      cfg = config.programs.taskwarrior;
      suiteCfg = config.programs.taskwarrior-suite;

      syncSecretFile = "${inputs.private}/secrets/taskwarrior.yaml";
      hasSyncSecret = builtins.pathExists syncSecretFile;
      syncConfigPath = "${config.xdg.configHome}/task/sync.taskrc";
      primaryDomain = (import "${inputs.private}/ingress-domains.nix").domain;
      taskBin = "${cfg.package}/bin/task";

      # Wrap timewarrior's upstream hook so it is always executable, uses the
      # Nix-store python3 directly (ignoring /usr/bin/env shebang differences),
      # and finds `timew` on PATH even in non-interactive hook environments.
      timewHook = pkgs.writeShellScript "on-modify.timewarrior" ''
        export PATH="${lib.makeBinPath [ suiteCfg.timewarrior.package ]}:$PATH"
        exec ${pkgs.python3}/bin/python3 ${suiteCfg.timewarrior.package}/share/doc/timew/ext/on-modify.timewarrior "$@"
      '';

      # Shared Python helper for completion-relative recurrence (`after:<duration>`):
      # - Parses ISO-8601 durations (Taskwarrior `duration` UDA format, e.g. P7D, PT12H)
      #   with `task calc` fallback.
      # - Derives a deterministic child UUID (`uuid5`) from the completed parent's UUID
      #   so concurrent desktop + server reconciliation can NEVER create duplicates.
      # - Sets both `wait` and `entry` to `base_utc + after` so the clone stays hidden
      #   (-WAITING) for the full duration and enters `task next` at age zero.
      afterHelperPy = ''
        import datetime, json, os, re, subprocess, uuid

        DROP_FIELDS = {
            "id", "uuid", "status", "entry", "modified", "end", "start", "urgency",
            "wait", "scheduled", "due", "until", "depends", "annotations",
            "recur", "parent", "mask", "imask", "after_spawned",
        }
        ISO_DUR_RE = re.compile(
            r"^P(?:(\d+)Y)?(?:(\d+)M)?(?:(\d+)W)?(?:(\d+)D)?"
            r"(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$"
        )
        # Tag shorthand for hookless/UDA-less mobile clients like Fatto
        # (e.g. +after_1d, +after_3d, +after_7d, +after_2w, +after_1m, +after_3m).
        # Tags are preserved on tasks so Fatto continues to auto-suggest them.
        AFTER_TAG_RE = re.compile(r"^after_(\d+)(h|d|w|mo?|y)$", re.IGNORECASE)

        def after_iso_from_tags(tags) -> str | None:
            if not tags:
                return None
            for tag in sorted(tags):
                m = AFTER_TAG_RE.match(tag)
                if not m:
                    continue
                n = int(m.group(1))
                if n <= 0:
                    continue
                unit = m.group(2).lower()
                if unit == "h":
                    return f"PT{n}H"
                if unit == "d":
                    return f"P{n}D"
                if unit == "w":
                    return f"P{n * 7}D"
                if unit in ("m", "mo"):
                    return f"P{n * 30}D"
                if unit == "y":
                    return f"P{n * 365}D"
            return None

        def child_uuid_for(parent_uuid: str) -> str:
            return str(uuid.uuid5(uuid.NAMESPACE_URL, f"taskwarrior-after:{parent_uuid}"))

        def parse_tw_utc(ts: str) -> datetime.datetime:
            return datetime.datetime.strptime(ts, "%Y%m%dT%H%M%SZ").replace(tzinfo=datetime.timezone.utc)

        def compute_wait_utc(task_bin: str, base_dt: datetime.datetime, after_str: str, env: dict) -> datetime.datetime:
            m = ISO_DUR_RE.match(after_str.strip())
            if m and any(m.groups()):
                y, mo, w, d, h, mi, s = (int(x or 0) for x in m.groups())
                delta = datetime.timedelta(
                    days=y * 365 + mo * 30 + w * 7 + d,
                    hours=h,
                    minutes=mi,
                    seconds=s,
                )
                return base_dt + delta
            utc_env = env.copy()
            utc_env["TZ"] = "UTC"
            calc = subprocess.run(
                [task_bin, "rc.hooks=off", "rc.verbose=nothing", "calc", f"now+{after_str}"],
                env=utc_env,
                capture_output=True,
                text=True,
                check=True,
            )
            return datetime.datetime.fromisoformat(calc.stdout.strip()).replace(tzinfo=datetime.timezone.utc)

        def task_exists(task_bin: str, target_uuid: str, env: dict) -> bool:
            r = subprocess.run(
                [task_bin, "rc.hooks=off", "rc.verbose=nothing", f"uuid:{target_uuid}", "count"],
                env=env,
                capture_output=True,
                text=True,
            )
            return r.returncode == 0 and r.stdout.strip().isdigit() and int(r.stdout.strip()) > 0

        def spawn_after_clone(task_bin: str, parent: dict, env: dict) -> tuple[str, datetime.datetime]:
            parent_uuid = parent["uuid"]
            after_str = parent["after"]
            new_uuid = child_uuid_for(parent_uuid)
            base_dt = (
                parse_tw_utc(parent["end"])
                if parent.get("end")
                else datetime.datetime.now(datetime.timezone.utc)
            )
            wait_dt = compute_wait_utc(task_bin, base_dt, after_str, env)
            wait_utc = wait_dt.strftime("%Y%m%dT%H%M%SZ")
            if not task_exists(task_bin, new_uuid, env):
                clone = {k: v for k, v in parent.items() if k not in DROP_FIELDS}
                clone["uuid"] = new_uuid
                clone["status"] = "pending"
                clone["entry"] = wait_utc
                clone["wait"] = wait_utc
                res = subprocess.run(
                    [task_bin, "rc.hooks=off", "rc.verbose=nothing", "import", "-"],
                    input=json.dumps(clone),
                    env=env,
                    text=True,
                    capture_output=True,
                )
                if res.returncode != 0:
                    raise RuntimeError(res.stderr.strip() or f"task import exited {res.returncode}")
            return new_uuid, wait_dt
      '';

      # Completion-relative recurrence hook ("repeat X after completion"):
      # when a task with `after:<duration>` (e.g. `after:7d`) transitions to
      # `completed`, clones a fresh pending copy with `wait = entry = now+<after>`
      # and stamps `after_spawned=<child_uuid>` on the completed parent so
      # server-side reconciliation (for Fatto/Android) skips it cleanly.
      afterHook = pkgs.writeScript "on-modify.after" ''
        #!${pkgs.python3}/bin/python3
        import sys
        ${afterHelperPy}

        orig = json.loads(sys.stdin.readline())
        mod = json.loads(sys.stdin.readline())

        # Keep the `after` UDA in sync with any `+after_<dur>` tag (preserving
        # the tag for Fatto auto-suggestions) so completing a tag-only task on
        # desktop also spawns the next occurrence immediately.
        tag_iso = after_iso_from_tags(mod.get("tags"))
        if tag_iso and mod.get("after") != tag_iso:
            mod["after"] = tag_iso

        after = mod.get("after")
        if (
            not after
            or mod.get("after_spawned")
            or orig.get("status") == "completed"
            or mod.get("status") != "completed"
        ):
            print(json.dumps(mod))
            sys.exit(0)

        try:
            new_uuid, wait_dt = spawn_after_clone(${builtins.toJSON taskBin}, mod, os.environ.copy())
        except Exception as exc:
            print(json.dumps(mod))
            print(f"on-modify.after: failed to clone task: {exc}", file=sys.stderr)
            sys.exit(1)

        mod["after_spawned"] = new_uuid
        print(json.dumps(mod))
        desc = mod.get("description", "")
        local_str = wait_dt.astimezone().strftime("%Y-%m-%d %H:%M")
        print(f"Scheduled next '{desc}' after {after} (hidden until {local_str}).")
      '';

      # Cross-platform (Linux + macOS) detached sync worker using fcntl.flock so
      # concurrent `task`/`vit` invocations never race on TaskChampion's SQLite
      # lock, and `rc.hooks=off` prevents hook recursion. When `afterReconcile`
      # is enabled (e.g. on always-on hierro), also reconciles `after:` tasks
      # completed on hookless mobile clients like Fatto (Android).
      syncWorker = pkgs.writeScript "taskwarrior-autosync-worker" ''
        #!${pkgs.python3}/bin/python3
        import fcntl, pathlib, sys, time
        ${afterHelperPy}

        RECONCILE_AFTER = ${if suiteCfg.afterReconcile then "True" else "False"}
        STAMP_NEXT_TOP_N = ${toString suiteCfg.stampNextTopN}
        TASK_BIN = ${builtins.toJSON taskBin}

        def is_due_or_overdue(task: dict, cutoff_utc: datetime.datetime) -> bool:
            due = task.get("due")
            if not due:
                return False
            try:
                return parse_tw_utc(due) < cutoff_utc
            except ValueError:
                return False

        def reconcile_next_top_n(env: dict, top_n: int) -> bool:
            if top_n <= 0:
                return False
            exp = subprocess.run(
                [TASK_BIN, "rc.hooks=off", "rc.verbose=nothing",
                 "rc.urgency.user.tag.next.coefficient=0.0",
                 "status:pending", "-WAITING", "export"],
                env=env,
                capture_output=True,
                text=True,
                timeout=30,
            )
            if exp.returncode != 0:
                return False
            active = json.loads(exp.stdout) if exp.stdout.strip() else []
            active.sort(key=lambda t: (-float(t.get("urgency", 0.0)), t.get("entry", ""), t.get("uuid", "")))
            tomorrow_date = datetime.datetime.now().astimezone().date() + datetime.timedelta(days=1)
            due_cutoff_utc = datetime.datetime.combine(tomorrow_date, datetime.time.min).astimezone().astimezone(datetime.timezone.utc)
            desired = {t["uuid"] for t in active[:top_n] if t.get("uuid")}
            desired |= {t["uuid"] for t in active if t.get("uuid") and is_due_or_overdue(t, due_cutoff_utc)}

            # Also find any pending/waiting task currently carrying +next so
            # deferred/demoted tasks have -next stripped cleanly.
            cur_exp = subprocess.run(
                [TASK_BIN, "rc.hooks=off", "rc.verbose=nothing",
                 "status:pending", "+next", "export"],
                env=env,
                capture_output=True,
                text=True,
                timeout=30,
            )
            if cur_exp.returncode != 0:
                return False
            cur_tasks = json.loads(cur_exp.stdout) if cur_exp.stdout.strip() else []
            current = {t["uuid"] for t in cur_tasks if t.get("uuid")}

            to_remove = sorted(current - desired)
            to_add = sorted(desired - current)
            if not to_remove and not to_add:
                return False

            for u in to_remove:
                subprocess.run(
                    [TASK_BIN, "rc.hooks=off", "rc.verbose=nothing", "rc.confirmation=off",
                     f"uuid:{u}", "modify", "-next"],
                    env=env,
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=30,
                )
            for u in to_add:
                subprocess.run(
                    [TASK_BIN, "rc.hooks=off", "rc.verbose=nothing", "rc.confirmation=off",
                     f"uuid:{u}", "modify", "+next"],
                    env=env,
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=30,
                )
            return True

        def promote_after_tags(env: dict) -> bool:
            # Promote `+after_<dur>` tags (e.g. after_1d, after_3d, after_7d,
            # after_2w, after_1m, after_3m) to the `after` UDA while keeping the
            # tag intact so Fatto keeps auto-suggesting it. Covers both pending
            # tasks and completed-but-unspawned tasks created & done on Fatto.
            exp = subprocess.run(
                [TASK_BIN, "rc.hooks=off", "rc.verbose=nothing",
                 "tags.any:", "(", "status:pending", "or",
                 "(", "status:completed", "after_spawned.none:", ")", ")", "export"],
                env=env,
                capture_output=True,
                text=True,
                timeout=30,
            )
            if exp.returncode != 0 or not exp.stdout.strip():
                return False
            tasks = json.loads(exp.stdout)
            changed = False
            for t in tasks:
                u = t.get("uuid")
                if not u:
                    continue
                tag_iso = after_iso_from_tags(t.get("tags"))
                if tag_iso and t.get("after") != tag_iso:
                    res = subprocess.run(
                        [TASK_BIN, "rc.hooks=off", "rc.verbose=nothing", "rc.confirmation=off",
                         f"uuid:{u}", "modify", f"after:{tag_iso}"],
                        env=env,
                        stdin=subprocess.DEVNULL,
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                        timeout=30,
                    )
                    if res.returncode == 0:
                        changed = True
            return changed

        def reconcile_after_tasks(env: dict) -> bool:
            changed = promote_after_tags(env)
            exp = subprocess.run(
                [TASK_BIN, "rc.hooks=off", "rc.verbose=nothing",
                 "status:completed", "after.any:", "after_spawned.none:", "export"],
                env=env,
                capture_output=True,
                text=True,
                timeout=30,
            )
            if exp.returncode != 0 or not exp.stdout.strip():
                return changed
            tasks = json.loads(exp.stdout)
            for t in tasks:
                if not t.get("after") or not t.get("uuid") or t.get("after_spawned"):
                    continue
                new_uuid, _ = spawn_after_clone(TASK_BIN, t, env)
                subprocess.run(
                    [TASK_BIN, "rc.hooks=off", "rc.verbose=nothing", "rc.confirmation=off",
                     f"uuid:{t['uuid']}", "modify", f"after_spawned:{new_uuid}"],
                    env=env,
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=30,
                )
                changed = True
            return changed

        has_changes = len(sys.argv) > 1 and sys.argv[1] == "1"
        delay = float(sys.argv[2]) if len(sys.argv) > 2 else 1.0

        sync_rc = pathlib.Path(${builtins.toJSON syncConfigPath})
        if not sync_rc.is_file() or sync_rc.stat().st_size == 0:
            sys.exit(0)

        runtime_dir = pathlib.Path(os.environ.get("XDG_RUNTIME_DIR") or "/tmp")
        uid = os.getuid()
        lock_path = runtime_dir / f"taskwarrior-sync-{uid}.lock"
        dirty_path = runtime_dir / f"taskwarrior-sync-{uid}.dirty"
        stamp_path = runtime_dir / f"taskwarrior-sync-{uid}.stamp"

        if has_changes:
            dirty_path.touch(exist_ok=True)

        with open(lock_path, "w") as lf:
            try:
                fcntl.flock(lf.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                # Another sync is already in flight; dirty_path ensures it
                # runs one follow-up pass if we had local writes.
                sys.exit(0)

            if delay > 0:
                time.sleep(delay)

            env = os.environ.copy()
            env.setdefault("TASKRC", ${builtins.toJSON "${config.xdg.configHome}/task/taskrc"})
            env.setdefault("TASKDATA", ${builtins.toJSON cfg.dataLocation})

            for _ in range(3):
                had_dirty = dirty_path.exists()
                if had_dirty:
                    dirty_path.unlink(missing_ok=True)
                res = subprocess.run(
                    [TASK_BIN, "rc.hooks=off", "rc.verbose=nothing", "sync"],
                    env=env,
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=60,
                )
                if res.returncode == 0:
                    stamp_path.touch(exist_ok=True)
                    reconciled = False
                    if RECONCILE_AFTER and reconcile_after_tasks(env):
                        reconciled = True
                    if STAMP_NEXT_TOP_N > 0 and reconcile_next_top_n(env, STAMP_NEXT_TOP_N):
                        reconciled = True
                    if reconciled:
                        subprocess.run(
                            [TASK_BIN, "rc.hooks=off", "rc.verbose=nothing", "sync"],
                            env=env,
                            stdin=subprocess.DEVNULL,
                            stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL,
                            timeout=60,
                        )
                if not dirty_path.exists():
                    break
                time.sleep(0.5)
      '';

      # on-exit hook: drains stdin (required by Taskwarrior), returns in <5ms
      # by detaching syncWorker with all FDs redirected so Taskwarrior exits
      # and drops its SQLite lock before `task rc.hooks=off sync` runs.
      # Writes push immediately; read-only commands trigger a background pull
      # at most once every 30s so `vit` stays snappy.
      autoSyncHook = pkgs.writeShellScript "on-exit.autosync" ''
        # Always drain stdin so Taskwarrior doesn't hit SIGPIPE.
        CHANGES="$(cat)"

        # Never recurse on `task sync`.
        for arg in "$@"; do
          [ "$arg" = "command:sync" ] && exit 0
        done

        # Nothing to do if sync credentials haven't been provisioned yet.
        [ -s ${lib.escapeShellArg syncConfigPath} ] || exit 0

        HAS_CHANGES=0
        if [ -n "$CHANGES" ]; then
          HAS_CHANGES=1
        else
          STAMP="''${XDG_RUNTIME_DIR:-/tmp}/taskwarrior-sync-$(id -u).stamp"
          if [ -f "$STAMP" ]; then
            NOW="$(date +%s)"
            MTIME="$(${pkgs.python3}/bin/python3 -c 'import os,sys; print(int(os.path.getmtime(sys.argv[1])))' "$STAMP" 2>/dev/null || echo 0)"
            if [ $((NOW - MTIME)) -lt 30 ]; then
              exit 0
            fi
          fi
        fi

        ${pkgs.coreutils}/bin/nohup ${syncWorker} "$HAS_CHANGES" 1 </dev/null >/dev/null 2>&1 &
        exit 0
      '';
    in
    {
      options.programs.taskwarrior-suite = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Enable the fleet Taskwarrior 3 + VIT + Timewarrior suite";
        };

        syncServerUrl = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = "https://taskchampion.${primaryDomain}";
          description = "TaskChampion sync server URL (set null to keep local-only)";
        };

        autoSync = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Auto-sync in the background via on-exit hook (immediate on writes, throttled on reads) + periodic timer";
        };

        afterReconcile = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Reconcile completed `after:` tasks lacking `after_spawned` during background sync (enable on always-on host e.g. hierro to handle hookless clients like Fatto)";
        };

        stampNextTopN = lib.mkOption {
          type = lib.types.ints.unsigned;
          default = 0;
          description = "Tag the top N non-waiting pending tasks (ranked by your custom urgency polynomial) plus any task due today or past due with +next so stock-weight mobile clients like Fatto float them to the top (enable on one always-on host e.g. hierro)";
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
          config = lib.optionalAttrs (suiteCfg.syncServerUrl != null) {
            sync.server.url = lib.mkDefault suiteCfg.syncServerUrl;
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
            # Neutralize +next on desktop/server so our mobile top-N +next stamper
            # floats those tasks in Fatto (+15.0 default) without feedback-locking
            # our own polynomial.
            urgency.user.tag.next.coefficient=0.0

            # 3. Anti-staleness drift (0 -> 5.0 over 90 days)
            urgency.age.coefficient=5.0
            urgency.age.max=90

            # --- STATE & EFFORT MODIFIERS ---
            urgency.active.coefficient=20.0       # Started tasks stay locked at #1-3
            urgency.blocking.coefficient=4.0      # Unblocking another task boosts urgency
            urgency.blocked.coefficient=-8.0      # Blocked tasks sink out of sight
            urgency.waiting.coefficient=-15.0     # Deferred/recurring-future tasks stay hidden

            # --- COMPLETION-RELATIVE RECURRENCE ("repeat X after completion") ---
            uda.after.type=duration
            uda.after.label=After
            uda.after_spawned.type=string
            uda.after_spawned.label=Spawned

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

        home.file =
          lib.optionalAttrs (suiteCfg.timewarrior.enable && suiteCfg.timewarrior.enableHook) {
            "${cfg.dataLocation}/hooks/on-modify.timewarrior".source = timewHook;
          }
          // lib.optionalAttrs (cfg.package != null) {
            "${cfg.dataLocation}/hooks/on-modify.after".source = afterHook;
          }
          // lib.optionalAttrs (suiteCfg.autoSync && suiteCfg.syncServerUrl != null && cfg.package != null) {
            "${cfg.dataLocation}/hooks/on-exit.autosync".source = autoSyncHook;
          };

        # Periodic background pull (Linux systemd user timer) so tasks added on
        # another device / Fatto are already synced before you open `task`/`vit`.
        systemd.user = lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && suiteCfg.autoSync && suiteCfg.syncServerUrl != null && cfg.package != null) {
          services.taskwarrior-sync = {
            Unit = {
              Description = "Background Taskwarrior 3 TaskChampion sync";
              After = [ "network-online.target" ];
            };
            Service = {
              Type = "oneshot";
              ExecStart = "${syncWorker} 0 0";
            };
          };
          timers.taskwarrior-sync = {
            Unit.Description = "Periodically sync Taskwarrior 3 tasks";
            Timer = {
              OnBootSec = "1m";
              OnUnitActiveSec = "2m";
              RandomizedDelaySec = "15s";
            };
            Install.WantedBy = [ "timers.target" ];
          };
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

{ config, ... }:
let
  renderSkhdBinds = config.wm.renderSkhdBinds;
in
{
  flake.modules.darwin.omniwm =
    { config, lib, pkgs, ... }:
    let
      cfg = config.services.omniwm;
      omniwmPkg = pkgs.unstable.omniwm;
      pointerPkg =
        if cfg.pointerApp == "homerow" then pkgs.unstable.homerow
        else pkgs.unstable.shortcat;
      pointerAppName =
        if cfg.pointerApp == "homerow" then "Homerow"
        else "Shortcat";
    in
    {
      options.services.omniwm = {
        enable = lib.mkEnableOption "OmniWM (Niri-style scrolling tiling WM for macOS) + shared Niri bindings via skhd";

        modMods = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ "alt" ];
          example = [ "ctrl" "alt" ];
          description = ''
            skhd modifier list corresponding to Niri's `Mod` key in `flake-modules/wm-bindings.nix`.
            Defaults to `["alt"]` (Option) to avoid macOS Cmd+H/Q/W/C/V/R/F collisions.
            Set to `["ctrl" "alt"]` or `["hyper"]` if you use Option for accented characters.
          '';
        };

        pointerApp = lib.mkOption {
          type = lib.types.enum [ "shortcat" "homerow" ];
          default = "shortcat";
          description = ''
            macOS Accessibility keyboard-pointer companion (Architecture A).
            `shortcat` is free (closed-source); `homerow` adds Vimium-style labels + scrolling (paid after trial).
          '';
        };
      };

      config = lib.mkIf cfg.enable {
        # nix-darwin links `.app` bundles from environment.systemPackages into `/Applications/Nix Apps/`.
        environment.systemPackages = [
          omniwmPkg
          pointerPkg
        ];

        # Launch OmniWM at login via `/Applications/Nix Apps/OmniWM.app` (stable path for macOS
        # TCC Accessibility permissions across Nix generations).
        launchd.user.agents.omniwm = {
          serviceConfig = {
            ProgramArguments = [
              "/usr/bin/open"
              "-a"
              "/Applications/Nix Apps/OmniWM.app"
            ];
            RunAtLoad = true;
          };
        };

        # Drive OmniWM through `omniwmctl` using the exact same single-source-of-truth
        # keybinding table as Linux Niri (`flake-modules/wm-bindings.nix`).
        # Note: in OmniWM Settings (one-time GUI toggle):
        #   1. Advanced -> Enable IPC = ON
        #   2. General  -> Enable Global Hotkeys = OFF (so skhd owns all bindings cleanly)
        services.skhd = {
          enable = true;
          skhdConfig = ''
            # Generated from flake-modules/wm-bindings.nix (shared with Niri on Linux).
            # Mod -> ${lib.concatStringsSep " + " cfg.modMods} | Ctrl -> ctrl | Shift -> shift | Alt -> cmd
            ${renderSkhdBinds {
              omniwmctlBin = "${omniwmPkg}/bin/omniwmctl";
              modMods = cfg.modMods;
              pointerCmd = ''/usr/bin/open -a "/Applications/Nix Apps/${pointerAppName}.app"'';
              terminalCmd = "/usr/bin/open -na Ghostty";
            }}
          '';
        };
      };
    };
}

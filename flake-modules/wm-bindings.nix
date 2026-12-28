# Single source of truth for scrolling-tiling WM keybindings shared between:
#   - Linux:  Niri   (flake-modules/home-modules/niri.nix)
#   - macOS:  OmniWM (flake-modules/darwin-modules/omniwm.nix via skhd + omniwmctl)
#
# Edit bindings HERE once and both platforms pick up the change automatically.
#
# Abstract modifiers:
#   "mod"   -> Niri: Mod (Super)      | Darwin (skhd): configurable modKey (default: alt / Option)
#   "ctrl"  -> Niri: Ctrl             | Darwin (skhd): ctrl
#   "shift" -> Niri: Shift            | Darwin (skhd): shift
#   "alt"   -> Niri: Alt              | Darwin (skhd): cmd
{ lib, ... }:
let
  # Shared binding table. Each entry has:
  #   mods:   list of abstract modifiers ("mod", "ctrl", "shift", "alt")
  #   key:    canonical Niri/XKB-style key name
  #   action: abstract action name mapped to Niri KDL and OmniWM omniwmctl commands
  #   repeat: optional bool (default true; false emits `repeat=false` in Niri)
  workspaceNumbers = map toString (lib.range 1 9);

  bindings = [
    # Terminal & window lifecycle
    { mods = [ "mod" ]; key = "T"; action = "spawn-terminal"; }
    { mods = [ "mod" ]; key = "Return"; action = "spawn-terminal"; }
    { mods = [ "mod" ]; key = "Q"; action = "close-window"; repeat = false; }

    # Keyboard-driven mouse pointer (Architecture A: wl-kbptr on Niri, Shortcat on macOS)
    { mods = [ "mod" ]; key = "G"; action = "pointer-grid"; repeat = false; }
    { mods = [ "mod" "shift" ]; key = "G"; action = "pointer-detect"; repeat = false; }

    # Focus within workspace (columns horizontally)
    { mods = [ "mod" ]; key = "Left"; action = "focus-column-left"; }
    { mods = [ "mod" ]; key = "Right"; action = "focus-column-right"; }
    { mods = [ "mod" ]; key = "H"; action = "focus-column-left"; }
    { mods = [ "mod" ]; key = "L"; action = "focus-column-right"; }
    { mods = [ "mod" ]; key = "Home"; action = "focus-column-first"; }
    { mods = [ "mod" ]; key = "End"; action = "focus-column-last"; }
    { mods = [ "mod" "shift" ]; key = "Semicolon"; action = "focus-column-left"; }
    { mods = [ "mod" "shift" ]; key = "Slash"; action = "focus-column-right"; }

    # Move within workspace (columns horizontally)
    { mods = [ "mod" "ctrl" ]; key = "Left"; action = "move-column-left"; }
    { mods = [ "mod" "ctrl" ]; key = "Right"; action = "move-column-right"; }
    { mods = [ "mod" "ctrl" ]; key = "H"; action = "move-column-left"; }
    { mods = [ "mod" "ctrl" ]; key = "L"; action = "move-column-right"; }
    { mods = [ "mod" "ctrl" ]; key = "Home"; action = "move-column-to-first"; }
    { mods = [ "mod" "ctrl" ]; key = "End"; action = "move-column-to-last"; }
    { mods = [ "mod" "ctrl" "shift" ]; key = "Semicolon"; action = "move-column-left"; }
    { mods = [ "mod" "ctrl" "shift" ]; key = "Slash"; action = "move-column-right"; }

    # Focus workspace (up/down navigation)
    { mods = [ "mod" ]; key = "Down"; action = "focus-workspace-down"; }
    { mods = [ "mod" ]; key = "Up"; action = "focus-workspace-up"; }
    { mods = [ "mod" ]; key = "J"; action = "focus-workspace-down"; }
    { mods = [ "mod" ]; key = "K"; action = "focus-workspace-up"; }
    { mods = [ "mod" ]; key = "U"; action = "focus-workspace-down"; }
    { mods = [ "mod" ]; key = "I"; action = "focus-workspace-up"; }
    { mods = [ "mod" ]; key = "Next"; action = "focus-workspace-down"; }
    { mods = [ "mod" ]; key = "Prior"; action = "focus-workspace-up"; }

    # Move column to workspace (up/down navigation)
    { mods = [ "mod" "ctrl" ]; key = "Down"; action = "move-column-to-workspace-down"; }
    { mods = [ "mod" "ctrl" ]; key = "Up"; action = "move-column-to-workspace-up"; }
    { mods = [ "mod" "ctrl" ]; key = "J"; action = "move-column-to-workspace-down"; }
    { mods = [ "mod" "ctrl" ]; key = "K"; action = "move-column-to-workspace-up"; }
    { mods = [ "mod" "ctrl" ]; key = "U"; action = "move-column-to-workspace-down"; }
    { mods = [ "mod" "ctrl" ]; key = "I"; action = "move-column-to-workspace-up"; }
    { mods = [ "mod" "ctrl" ]; key = "Next"; action = "move-column-to-workspace-down"; }
    { mods = [ "mod" "ctrl" ]; key = "Prior"; action = "move-column-to-workspace-up"; }

    # Focus monitor (2D directional + layout-agnostic cycle)
    { mods = [ "mod" "shift" ]; key = "Left"; action = "focus-monitor-left"; }
    { mods = [ "mod" "shift" ]; key = "Right"; action = "focus-monitor-right"; }
    { mods = [ "mod" "shift" ]; key = "Up"; action = "focus-monitor-up"; }
    { mods = [ "mod" "shift" ]; key = "Down"; action = "focus-monitor-down"; }
    { mods = [ "mod" "shift" ]; key = "H"; action = "focus-monitor-left"; }
    { mods = [ "mod" "shift" ]; key = "L"; action = "focus-monitor-right"; }
    { mods = [ "mod" "shift" ]; key = "K"; action = "focus-monitor-up"; }
    { mods = [ "mod" "shift" ]; key = "J"; action = "focus-monitor-down"; }
    { mods = [ "mod" ]; key = "Grave"; action = "focus-monitor-next"; }
    { mods = [ "mod" "shift" ]; key = "Grave"; action = "focus-monitor-previous"; }

    # Move column to monitor (2D directional + layout-agnostic cycle)
    { mods = [ "mod" "shift" "ctrl" ]; key = "Left"; action = "move-column-to-monitor-left"; }
    { mods = [ "mod" "shift" "ctrl" ]; key = "Right"; action = "move-column-to-monitor-right"; }
    { mods = [ "mod" "shift" "ctrl" ]; key = "Up"; action = "move-column-to-monitor-up"; }
    { mods = [ "mod" "shift" "ctrl" ]; key = "Down"; action = "move-column-to-monitor-down"; }
    { mods = [ "mod" "shift" "ctrl" ]; key = "H"; action = "move-column-to-monitor-left"; }
    { mods = [ "mod" "shift" "ctrl" ]; key = "L"; action = "move-column-to-monitor-right"; }
    { mods = [ "mod" "shift" "ctrl" ]; key = "K"; action = "move-column-to-monitor-up"; }
    { mods = [ "mod" "shift" "ctrl" ]; key = "J"; action = "move-column-to-monitor-down"; }
    { mods = [ "mod" "ctrl" ]; key = "Grave"; action = "move-column-to-monitor-next"; }
    { mods = [ "mod" "shift" "ctrl" ]; key = "Grave"; action = "move-column-to-monitor-previous"; }

    # Move workspace to monitor (2D directional + layout-agnostic cycle)
    { mods = [ "mod" "alt" ]; key = "Left"; action = "move-workspace-to-monitor-left"; }
    { mods = [ "mod" "alt" ]; key = "Right"; action = "move-workspace-to-monitor-right"; }
    { mods = [ "mod" "alt" ]; key = "Up"; action = "move-workspace-to-monitor-up"; }
    { mods = [ "mod" "alt" ]; key = "Down"; action = "move-workspace-to-monitor-down"; }
    { mods = [ "mod" "alt" ]; key = "H"; action = "move-workspace-to-monitor-left"; }
    { mods = [ "mod" "alt" ]; key = "L"; action = "move-workspace-to-monitor-right"; }
    { mods = [ "mod" "alt" ]; key = "K"; action = "move-workspace-to-monitor-up"; }
    { mods = [ "mod" "alt" ]; key = "J"; action = "move-workspace-to-monitor-down"; }
    { mods = [ "mod" "alt" ]; key = "Grave"; action = "move-workspace-to-monitor-next"; }
    { mods = [ "mod" "alt" "shift" ]; key = "Grave"; action = "move-workspace-to-monitor-previous"; }
  ]
  # Focus workspace by number (1..9)
  ++ map (n: { mods = [ "mod" ]; key = n; action = "focus-workspace-${n}"; }) workspaceNumbers
  # Move column to workspace by number (1..9)
  ++ map (n: { mods = [ "mod" "ctrl" ]; key = n; action = "move-column-to-workspace-${n}"; }) workspaceNumbers
  ++ [
    # Column sizing, stacking, centering, floating, overview
    { mods = [ "mod" ]; key = "R"; action = "switch-preset-column-width"; }
    { mods = [ "mod" ]; key = "F"; action = "maximize-column"; }
    { mods = [ "mod" "shift" ]; key = "F"; action = "fullscreen-window"; }
    { mods = [ "mod" ]; key = "BracketLeft"; action = "consume-or-expel-window-left"; }
    { mods = [ "mod" ]; key = "BracketRight"; action = "consume-or-expel-window-right"; }
    { mods = [ "mod" ]; key = "Period"; action = "expel-window-from-column"; }
    { mods = [ "mod" ]; key = "O"; action = "toggle-overview"; repeat = false; }
    { mods = [ "mod" ]; key = "C"; action = "center-column"; }
    { mods = [ "mod" ]; key = "Minus"; action = "shrink-column-width"; }
    { mods = [ "mod" ]; key = "Equal"; action = "grow-column-width"; }
    { mods = [ "mod" ]; key = "V"; action = "toggle-window-floating"; }
    { mods = [ "mod" "alt" ]; key = "W"; action = "toggle-column-tabbed-display"; }
  ];

  # --- Niri KDL renderer ---
  niriModMap = {
    mod = "Mod";
    ctrl = "Ctrl";
    shift = "Shift";
    alt = "Alt";
  };

  niriActionMap =
    {
      "spawn-terminal" = ''spawn "ghostty";'';
      "close-window" = "close-window;";
      "pointer-grid" = ''spawn "wl-kbptr";'';
      "pointer-detect" = ''spawn "wl-kbptr" "-o" "modes=floating,click" "-o" "mode_floating.source=detect";'';
      "focus-column-left" = "focus-column-left;";
      "focus-column-right" = "focus-column-right;";
      "focus-column-first" = "focus-column-first;";
      "focus-column-last" = "focus-column-last;";
      "move-column-left" = "move-column-left;";
      "move-column-right" = "move-column-right;";
      "move-column-to-first" = "move-column-to-first;";
      "move-column-to-last" = "move-column-to-last;";
      "focus-workspace-down" = "focus-workspace-down;";
      "focus-workspace-up" = "focus-workspace-up;";
      "move-column-to-workspace-down" = "move-column-to-workspace-down;";
      "move-column-to-workspace-up" = "move-column-to-workspace-up;";
      "focus-monitor-left" = "focus-monitor-left;";
      "focus-monitor-right" = "focus-monitor-right;";
      "focus-monitor-up" = "focus-monitor-up;";
      "focus-monitor-down" = "focus-monitor-down;";
      "focus-monitor-next" = "focus-monitor-next;";
      "focus-monitor-previous" = "focus-monitor-previous;";
      "move-column-to-monitor-left" = "move-column-to-monitor-left;";
      "move-column-to-monitor-right" = "move-column-to-monitor-right;";
      "move-column-to-monitor-up" = "move-column-to-monitor-up;";
      "move-column-to-monitor-down" = "move-column-to-monitor-down;";
      "move-column-to-monitor-next" = "move-column-to-monitor-next;";
      "move-column-to-monitor-previous" = "move-column-to-monitor-previous;";
      "move-workspace-to-monitor-left" = "move-workspace-to-monitor-left;";
      "move-workspace-to-monitor-right" = "move-workspace-to-monitor-right;";
      "move-workspace-to-monitor-up" = "move-workspace-to-monitor-up;";
      "move-workspace-to-monitor-down" = "move-workspace-to-monitor-down;";
      "move-workspace-to-monitor-next" = "move-workspace-to-monitor-next;";
      "move-workspace-to-monitor-previous" = "move-workspace-to-monitor-previous;";
      "switch-preset-column-width" = "switch-preset-column-width;";
      "maximize-column" = "maximize-column;";
      "fullscreen-window" = "fullscreen-window;";
      "consume-or-expel-window-left" = "consume-or-expel-window-left;";
      "consume-or-expel-window-right" = "consume-or-expel-window-right;";
      "expel-window-from-column" = "expel-window-from-column;";
      "toggle-overview" = "toggle-overview;";
      "center-column" = "center-column;";
      "shrink-column-width" = ''set-column-width "-10%";'';
      "grow-column-width" = ''set-column-width "+10%";'';
      "toggle-window-floating" = "toggle-window-floating;";
      "toggle-column-tabbed-display" = "toggle-column-tabbed-display;";
    }
    // builtins.listToAttrs (map (n: { name = "focus-workspace-${n}"; value = "focus-workspace ${n};"; }) workspaceNumbers)
    // builtins.listToAttrs (map (n: { name = "move-column-to-workspace-${n}"; value = "move-column-to-workspace ${n};"; }) workspaceNumbers);

  renderNiriBinds = { indent ? "          " }:
    lib.concatMapStringsSep "\n" (b:
      let
        combo = lib.concatStringsSep "+" ((map (m: niriModMap.${m}) b.mods) ++ [ b.key ]);
        repeatAttr = lib.optionalString (!(b.repeat or true)) " repeat=false";
        act = niriActionMap.${b.action};
      in
      "${indent}${combo}${repeatAttr} { ${act} }"
    ) bindings;

  # --- Darwin skhd + omniwmctl renderer ---
  # Punctuation keys use ANSI macOS virtual keycodes (kVK_ANSI_*) so skhd never
  # confuses `-` with its modifier separator or breaks across layouts.
  skhdKeyMap = {
    Left = "left";
    Right = "right";
    Up = "up";
    Down = "down";
    Return = "return";
    Home = "home";
    End = "end";
    Prior = "pageup";
    Next = "pagedown";
    Grave = "0x32";        # `
    BracketLeft = "0x21";  # [
    BracketRight = "0x1E"; # ]
    Semicolon = "0x29";    # ;
    Slash = "0x2C";        # /
    Period = "0x2F";       # .
    Minus = "0x1B";        # -
    Equal = "0x18";        # =
  };

  renderSkhdBinds = {
    omniwmctlBin ? "omniwmctl",
    modMods ? [ "alt" ],
    pointerCmd ? "open -a Shortcat",
    terminalCmd ? "open -na Ghostty",
  }:
    let
      skhdModMap = {
        mod = modMods;
        ctrl = [ "ctrl" ];
        shift = [ "shift" ];
        alt = [ "cmd" ];
      };

      c = sub: "${omniwmctlBin} command ${sub}";

      omniwmActionMap =
        {
          "spawn-terminal" = terminalCmd;
          "close-window" = c "close-focused-window";
          "pointer-grid" = pointerCmd;
          "pointer-detect" = pointerCmd;
          "focus-column-left" = c "focus left";
          "focus-column-right" = c "focus right";
          "focus-column-first" = c "focus-column first";
          "focus-column-last" = c "focus-column last";
          "move-column-left" = c "move-column left";
          "move-column-right" = c "move-column right";
          "move-column-to-first" = c "move-column-to-first";
          "move-column-to-last" = c "move-column-to-last";
          "focus-workspace-down" = c "switch-workspace next";
          "focus-workspace-up" = c "switch-workspace prev";
          "move-column-to-workspace-down" = c "move-column-to-workspace down";
          "move-column-to-workspace-up" = c "move-column-to-workspace up";
          "focus-monitor-left" = c "focus-monitor left";
          "focus-monitor-right" = c "focus-monitor right";
          "focus-monitor-up" = c "focus-monitor up";
          "focus-monitor-down" = c "focus-monitor down";
          "focus-monitor-next" = c "focus-monitor next";
          "focus-monitor-previous" = c "focus-monitor prev";
          "move-column-to-monitor-left" = c "move-to-monitor left";
          "move-column-to-monitor-right" = c "move-to-monitor right";
          "move-column-to-monitor-up" = c "move-to-monitor up";
          "move-column-to-monitor-down" = c "move-to-monitor down";
          "move-column-to-monitor-next" = c "move-to-monitor next";
          "move-column-to-monitor-previous" = c "move-to-monitor prev";
          "switch-preset-column-width" = c "cycle-size forward";
          "maximize-column" = c "toggle-fullscreen";
          "fullscreen-window" = c "toggle-native-fullscreen";
          "consume-or-expel-window-left" = c "consume-window-into-column";
          "consume-or-expel-window-right" = c "expel-window-from-column";
          "expel-window-from-column" = c "expel-window-from-column";
          "toggle-overview" = c "toggle-overview";
          "center-column" = c "align-column center";
          "shrink-column-width" = c "resize horizontal shrink";
          "grow-column-width" = c "resize horizontal grow";
          "toggle-window-floating" = c "toggle-focused-window-floating";
          "toggle-column-tabbed-display" = c "toggle-column-tabbed";
        }
        // builtins.listToAttrs (map (n: { name = "focus-workspace-${n}"; value = c "switch-workspace ${n}"; }) workspaceNumbers)
        // builtins.listToAttrs (map (n: { name = "move-column-to-workspace-${n}"; value = c "move-column-to-workspace ${n}"; }) workspaceNumbers);

      supported = lib.filter (b: omniwmActionMap ? ${b.action}) bindings;
    in
    lib.concatMapStringsSep "\n" (b:
      let
        mods = lib.unique (lib.concatMap (m: skhdModMap.${m}) b.mods);
        modStr = lib.concatStringsSep " + " mods;
        keyStr = skhdKeyMap.${b.key} or (lib.toLower b.key);
        cmd = omniwmActionMap.${b.action};
      in
      "${modStr} - ${keyStr} : ${cmd}"
    ) supported;
in
{
  options.wm = {
    bindings = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      default = bindings;
      description = "Canonical scrolling-WM keybinding table shared between Niri (Linux) and OmniWM (Darwin).";
    };

    renderNiriBinds = lib.mkOption {
      type = lib.types.unspecified;
      default = renderNiriBinds;
      description = "Render `config.wm.bindings` as Niri KDL `binds { ... }` lines.";
    };

    renderSkhdBinds = lib.mkOption {
      type = lib.types.unspecified;
      default = renderSkhdBinds;
      description = "Render `config.wm.bindings` as macOS `skhdrc` lines invoking `omniwmctl`.";
    };
  };
}

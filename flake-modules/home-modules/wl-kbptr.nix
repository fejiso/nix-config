{ ... }: {
  flake.modules.homeManager.wl-kbptr =
    { config, lib, pkgs, ... }:
    with lib;
    {
      options.programs.wl-kbptr = {
        enable = mkOption {
          type = types.bool;
          default = config.programs.niri.enable or false;
          description = "Enable wl-kbptr Wayland keyboard-driven mouse pointer (defaults to enabled when Niri is enabled).";
        };
      };

      config = mkIf config.programs.wl-kbptr.enable {
        # unstable ships wl-kbptr 0.4.1 compiled with -Dopencv=enabled for
        # automatic clickable UI-element detection via Niri's wlr-screencopy.
        home.packages = [
          pkgs.unstable.wl-kbptr
          pkgs.wlrctl
        ];

        # Gruvbox-accented palette matching programs.noctalia.settings.theme.
        xdg.configFile."wl-kbptr/config".text = ''
          [general]
          # Default chain when invoked bare (Mod+G): coarse grid -> bisect.
          # Press Enter/Space or click keys to click, Backspace to step back, Esc to cancel.
          modes=tile,bisect
          cancellation_status_code=0

          [mode_tile]
          label_color=#fbf1c7ff
          label_select_color=#fabd2fff
          unselectable_bg_color=#28282866
          selectable_bg_color=#3c383688
          selectable_border_color=#fabd2fcc
          label_font_family=FiraCode Nerd Font
          label_font_size=10 50% 64
          # Prioritize home-row letters so most targets take 2 home-row taps.
          label_symbols=asdfghjklqwertyuiopzxcvbnm

          [mode_floating]
          # Used by Mod+Shift+G (`wl-kbptr -o modes=floating,click -o mode_floating.source=detect`)
          # to auto-detect clickable UI targets with OpenCV.
          source=detect
          label_color=#fbf1c7ff
          label_select_color=#fabd2fff
          unselectable_bg_color=#28282844
          selectable_bg_color=#45858899
          selectable_border_color=#fabd2fcc
          label_font_family=FiraCode Nerd Font
          label_font_size=10 50% 48
        '';
      };
    };
}

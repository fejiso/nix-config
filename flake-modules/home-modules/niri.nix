{ config, ... }:
let
  renderNiriBinds = config.wm.renderNiriBinds;
in
{
  flake.modules.homeManager.niri =
{ config, pkgs, lib, hostname ? "", ... }:

with lib;

{
  options.programs.niri = {
    enable = mkEnableOption "Niri window manager";
  };

  config = mkIf config.programs.niri.enable {
    home.packages = with pkgs; [ niri wireplumber pavucontrol xwayland-satellite wlopm ];

    xdg.configFile."niri/config.kdl".text = ''
      input {
          keyboard {
              xkb {
                  layout "us,ru"
                  variant "altgr-intl,"
                  options "grp:lalt_lshift_toggle,lv3:ralt_switch"
              }
          }

          focus-follows-mouse max-scroll-amount="0%"
      }

      layout {
          gaps 4
          preset-column-widths {
              proportion 0.33333
              proportion 0.5
              proportion 0.66667
          }

          default-column-width { proportion 0.5; }

          preset-window-heights {
              proportion 0.33333
              proportion 0.5
              proportion 0.66667
          }

          focus-ring {
              // off
              // on
              width 4
              active-color "#7fc8ff"
              inactive-color "#505050"
              urgent-color "#9b0000"
              // active-gradient from="#80c8ff" to="#bbddff" angle=45
              // inactive-gradient from="#505050" to="#808080" angle=45 relative-to="workspace-view"
              // urgent-gradient from="#800" to="#a33" angle=45
          }

          border {
              // off
              // on
              width 2
              active-color "#7fc8ff"
              inactive-color "#505050"
              urgent-color "#9b0000"
              // active-gradient from="#ffbb66" to="#ffc880" angle=45 relative-to="workspace-view"
              // inactive-gradient from="#505050" to="#808080" angle=45 relative-to="workspace-view" in="srgb-linear"
              // urgent-gradient from="#800" to="#a33" angle=45
          }

          shadow {
              // off
              // on
              softness 15
              spread 2
              offset x=2 y=3
              draw-behind-window true
              color "#00000040"
              // inactive-color "#00000054"
          }

          tab-indicator {
              // off
              // on
              hide-when-single-tab
              place-within-column
              gap 5
              width 4
              length total-proportion=1.0
              position "right"
              gaps-between-tabs 2
              corner-radius 8
              active-color "red"
              inactive-color "gray"
              urgent-color "blue"
              // active-gradient from="#80c8ff" to="#bbddff" angle=45
              // inactive-gradient from="#505050" to="#808080" angle=45 relative-to="workspace-view"
              // urgent-gradient from="#800" to="#a33" angle=45
          }

          insert-hint {
              // off
              // on
              color "#ffc87f80"
              // gradient from="#ffbb6680" to="#ffc88080" angle=45 relative-to="workspace-view"
          }

          struts {
              // left 64
              // right 64
              // top 64
              // bottom 64
          }
      }

      window-rule {
          geometry-corner-radius 20
          clip-to-geometry true
      }

      window-rule {
          match app-id="dev.noctalia.Noctalia.Settings"
          open-floating true
          default-column-width { fixed 1080; }
          default-window-height { fixed 920; }
      }

      window-rule {
          match app-id="firefox"
          default-column-width { proportion 1.0; }
          open-on-output "PNP(AOC) 27G2G4 GYGM7HA433965"
          open-maximized true
      }

      window-rule {
          match app-id="strawberry"
          default-column-width { proportion 1.0; }
          open-on-output "PNP(AOC) 24B2W1G5 UOWN41A000261"
          open-on-workspace "2"
          open-maximized true
      }

      layer-rule {
          match namespace="^noctalia-backdrop"
          place-within-backdrop true
      }

      debug {
          honor-xdg-activation-with-invalid-serial
      }

      ${if hostname == "butthead" then ''
      // Butthead: Desktop with two side-by-side AOC monitors
      output "PNP(AOC) 27G2G4 GYGM7HA433965" {
          position x=0 y=0
          mode "1920x1080@144.000"
      }

      output "PNP(AOC) 24B2W1G5 UOWN41A000261" {
          position x=1920 y=0
          mode "1920x1080@74.973"
      }
      '' else ''
      // Laptops (blacktop / tungsten): Niri positions use logical pixels (post-scale).
      // Both built-in panels are 1920 logical px wide (blacktop: 1920x1080 @ 1.0x;
      // tungsten: 3840x2400 @ 2.0x = 1920x1200) and sit on the bottom row (y=1080),
      // so external monitor coordinates are identical for both laptops:
      //   - Ancor VE248 above laptop:  (1920, 0)
      //   - AOC 27" left of laptop:    (0, 1080)
      //   - Built-in laptop center:    (1920, 1080)
      //   - AOC 24" right of laptop:   (3840, 1080)
      output "Ancor Communications Inc VE248 H3LMQS153004" {
          position x=1920 y=0
          mode "1920x1080@60.000"
      }

      output "AU Optronics 0xA48F Unknown" {
          position x=1920 y=1080
          scale 1.0
          mode "1920x1080@60.049"
      }

      output "Samsung Display Corp. 0x4165 Unknown" {
          position x=1920 y=1080
          scale 2.0
          mode "3840x2400@60.000"
      }

      output "PNP(AOC) 27G2G4 GYGM7HA433965" {
          position x=0 y=1080
          mode "1920x1080@144.000"
      }

      output "PNP(AOC) 24B2W1G5 UOWN41A000261" {
          position x=3840 y=1080
          mode "1920x1080@74.973"
      }
      ''}

      binds {
          // Shared scrolling-WM bindings (single source of truth: flake-modules/wm-bindings.nix,
          // also compiled to Darwin skhd + OmniWM in flake-modules/darwin-modules/omniwm.nix).
${renderNiriBinds { indent = "          "; }}

          // --- Niri / Linux-only bindings ---
          Mod+Space { spawn-sh "noctalia msg panel-toggle launcher"; }
          Mod+D { spawn-sh "noctalia msg panel-toggle launcher"; }
          Mod+P { spawn-sh "noctalia msg panel-toggle launcher"; }
          Mod+S { spawn-sh "noctalia msg panel-toggle control-center"; }
          Mod+Comma { spawn-sh "noctalia msg settings-toggle"; }

          XF86AudioRaiseVolume allow-when-locked=true { spawn-sh "noctalia msg volume-up"; }
          XF86AudioLowerVolume allow-when-locked=true { spawn-sh "noctalia msg volume-down"; }
          XF86AudioMute        allow-when-locked=true { spawn-sh "noctalia msg volume-mute"; }
          XF86AudioMicMute     allow-when-locked=true { spawn "sh" "-c" "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"; }

          XF86AudioPlay        allow-when-locked=true { spawn "sh" "-c" "playerctl play-pause"; }
          XF86AudioStop        allow-when-locked=true { spawn "sh" "-c" "playerctl stop"; }
          XF86AudioPrev        allow-when-locked=true { spawn "sh" "-c" "playerctl previous"; }
          XF86AudioNext        allow-when-locked=true { spawn "sh" "-c" "playerctl next"; }

          XF86MonBrightnessUp   allow-when-locked=true { spawn-sh "noctalia msg brightness-up"; }
          XF86MonBrightnessDown allow-when-locked=true { spawn-sh "noctalia msg brightness-down"; }

          Mod+WheelScrollDown cooldown-ms=150 { focus-workspace-down; }
          Mod+WheelScrollUp cooldown-ms=150 { focus-workspace-up; }
          Mod+Ctrl+WheelScrollDown cooldown-ms=150 { move-column-to-workspace-down; }
          Mod+Ctrl+WheelScrollUp cooldown-ms=150 { move-column-to-workspace-up; }

          Mod+WheelScrollRight { focus-column-right; }
          Mod+WheelScrollLeft { focus-column-left; }
          Mod+Ctrl+WheelScrollRight { move-column-right; }
          Mod+Ctrl+WheelScrollLeft { move-column-left; }

          Mod+Shift+WheelScrollDown { focus-column-right; }
          Mod+Shift+WheelScrollUp { focus-column-left; }
          Mod+Ctrl+Shift+WheelScrollDown { move-column-right; }
          Mod+Ctrl+Shift+WheelScrollUp { move-column-left; }

          Mod+TouchpadScrollDown { spawn "wpctl" "set-volume" "@DEFAULT_AUDIO_SINK@" "0.02+"; }
          Mod+TouchpadScrollUp   { spawn "wpctl" "set-volume" "@DEFAULT_AUDIO_SINK@" "0.02-"; }

          // Move workspace itself (reorder workspaces)
          Mod+Shift+Next { move-workspace-down; }
          Mod+Shift+Prior { move-workspace-up; }
          Mod+Shift+U { move-workspace-down; }
          Mod+Shift+I { move-workspace-up; }

          Mod+Tab { focus-window-or-workspace-up; }
          Mod+Shift+Tab { focus-window-or-workspace-down; }

          Mod+Question { show-hotkey-overlay; }

          Mod+Shift+R { switch-preset-window-height; }
          Mod+Ctrl+R { reset-window-height; }
          Mod+Ctrl+F { expand-column-to-available-width; }
          Mod+Ctrl+C { center-visible-columns; }
          Mod+Shift+Minus { set-window-height "-10%"; }
          Mod+Shift+Equal { set-window-height "+10%"; }

          Print { screenshot; }
          Ctrl+Alt+Print { screenshot; }
          Ctrl+Print { screenshot-screen; }
          Alt+Print { screenshot-window; }

          Mod+Escape allow-inhibiting=false { toggle-keyboard-shortcuts-inhibit; }

          Ctrl+Alt+Delete { spawn-sh "noctalia msg session lock"; }
          Mod+Shift+Q { spawn-sh "noctalia msg session lock"; }
          Mod+Ctrl+Q { spawn-sh "noctalia msg session lock"; }

          Mod+Shift+P { power-off-monitors; }

          Mod+Shift+E { quit; }
      }

      spawn-at-startup "noctalia" "--daemon"
      spawn-at-startup "${pkgs.firefox}/bin/firefox"
      spawn-at-startup "${pkgs.strawberry}/bin/strawberry"
      spawn-at-startup "${pkgs.xwayland-satellite}/bin/xwayland-satellite"
      spawn-at-startup "${pkgs.telegram-desktop}/bin/Telegram"
      spawn-at-startup "${pkgs.spotify}/bin/spotify"
      spawn-at-startup "steam"
    '';
  };
}
;
}

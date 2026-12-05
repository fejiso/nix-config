{ ... }: {
  flake.modules.homeManager.ghostty =
{ pkgs, ... }:

{
  programs.ghostty = {
    enable = true;
    settings = {
      font-family = "Fira Code";
      theme = "Cobalt Next Dark";
      font-size = 8;
/*    background-opacity = 0.8; */
      window-decoration = "none";
      shell-integration-features = "cursor,sudo,title,ssh-terminfo";
      keybind = if pkgs.stdenv.hostPlatform.isLinux then [
        "ctrl+shift+c=copy_to_clipboard:mixed"
        "ctrl+shift+v=paste_from_clipboard"
        "shift+enter=csi:13;2u"
        "alt+enter=esc:\\r"
        "ctrl+f11=toggle_fullscreen"
      ] else [ ];
    };
  };
}
;
}

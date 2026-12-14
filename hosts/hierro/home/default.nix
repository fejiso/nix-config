# Hierro home-manager configuration (server). It now uses the CLI `default`
# home (no Wayland/desktop modules), so there's nothing GUI to disable.
{ pkgs, ... }: {
  home.packages = with pkgs; [
    # server-only extras go here
  ];

  # Silverbullet notes (user service; mesh-only via the wt0 firewall rule in
  # hosts/hierro/nixos/default.nix, basic auth via SB_USER from sops).
  # Port 3004: 3000 is taken by Forgejo on this host.
  services.silverbullet = {
    enable = true;
    host = "0.0.0.0";
    port = 3004;
    spaceDir = "/home/z-247/dev/silverbullet";
  };

  # Always-on TaskChampion client on hierro: sync directly over loopback,
  # reconcile `after:<duration>` chores completed on hookless mobile clients
  # like Fatto (Android), and stamp `+next` on the true top 3 tasks plus any
  # task due today or past due every 2 min so Fatto floats them to the top via
  # Taskwarrior's built-in +15.0 +next weight.
  programs.taskwarrior-suite = {
    syncServerUrl = "http://127.0.0.1:10222";
    afterReconcile = true;
    stampNextTopN = 3;
  };
}

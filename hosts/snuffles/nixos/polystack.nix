{ inputs, ... }:
# polystack leaf on snuffles (`mad` site — coordinates `mad`'s cursor token and
# intrasite hot-standby WS streams with `hispanas`, pushing minimal binary SBE
# over NetBird to `hierro`'s zenohd).
{
  services.polystack.instances.main = {
    enable = true;
    mode = "observe";
    configFile = "${inputs.polystack}/config/fleet.toml";
    host = "snuffles";
  };
}

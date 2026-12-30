{ inputs, ... }:
# polystack leaf on hispanas (`mad` site — coordinates `mad`'s cursor token and
# intrasite hot-standby WS streams with `snuffles`, pushing minimal binary SBE
# over NetBird to `hierro`'s zenohd).
{
  services.polystack.instances.main = {
    enable = true;
    mode = "observe";
    configFile = "${inputs.polystack}/config/fleet.toml";
    host = "hispanas";
  };
}

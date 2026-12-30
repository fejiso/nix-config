{ inputs, ... }:
# polystack leaf on lenovix (`dub` site — coordinates `dub`'s cursor token and
# intrasite hot-standby WS streams with `butthead`, pushing minimal binary SBE
# over NetBird to `hierro`'s zenohd).
{
  services.polystack.instances.main = {
    enable = true;
    mode = "observe";
    configFile = "${inputs.polystack}/config/fleet.toml";
    host = "lenovix";
  };
}

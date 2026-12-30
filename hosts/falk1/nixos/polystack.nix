{ inputs, ... }:
# polystack leaf on falk1 (`fra` site — dedicated Hetzner Falkenstein IP,
# pushing minimal binary SBE over NetBird to `hierro`'s zenohd).
{
  services.polystack.instances.main = {
    enable = true;
    mode = "observe";
    configFile = "${inputs.polystack}/config/fleet.toml";
    host = "falk1";
  };
}

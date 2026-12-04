{ inputs, config, ... }:
import ../../lib/mk-host.nix {
  inherit inputs config;
  name = "elitedex";
  site = "dub";
  modules = [
    config.flake.modules.nixos.mesh
    config.flake.modules.nixos.desktop-services
    config.flake.modules.nixos.pentest
    config.flake.modules.nixos.emulation
  ];
  homeModules = [
    config.flake.modules.homeManager.default
  ];
}

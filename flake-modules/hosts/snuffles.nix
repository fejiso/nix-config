{ inputs, config, ... }:
import ../../lib/mk-host.nix {
  inherit inputs config;
  name = "snuffles";
  site = "mad";
  modules = [
    config.flake.modules.nixos.mesh
    config.flake.modules.nixos.desktop-services
    config.flake.modules.nixos.pentest
    config.flake.modules.nixos.laptop
    config.flake.modules.nixos.adsb-readsb
    config.flake.modules.nixos.adsb-feeders
    config.flake.modules.nixos.network-watchdog
    config.flake.modules.nixos.polystack
  ];
  homeModules = [
    config.flake.modules.homeManager.default
  ];
}

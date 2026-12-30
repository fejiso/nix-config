{ inputs, config, ... }:
import ../../lib/mk-host.nix {
  inherit inputs config;
  name = "hispanas";
  site = "mad";
  modules = [
    config.flake.modules.nixos.mesh
    config.flake.modules.nixos.desktop-services
    config.flake.modules.nixos.pentest
    config.flake.modules.nixos.sdr
    config.flake.modules.nixos.bcachefs
    config.flake.modules.nixos.kiss-modem
    config.flake.modules.nixos.polystack
  ];
  homeModules = [
    config.flake.modules.homeManager.linux-default
    config.flake.modules.homeManager.development
    config.flake.modules.homeManager.desktop
  ];
}

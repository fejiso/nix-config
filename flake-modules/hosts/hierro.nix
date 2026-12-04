{ inputs, config, ... }:
import ../../lib/mk-host.nix {
  inherit inputs config;
  name = "hierro";
  site = "hel";
  buildOnTarget = true;
  modules = [
    config.flake.modules.nixos.mesh
    config.flake.modules.nixos.desktop-services
    config.flake.modules.nixos.pentest
    config.flake.modules.nixos.development
    config.flake.modules.nixos.tdarr-worker
    config.flake.modules.nixos.openclaw
    config.flake.modules.nixos.llama-cpp
    config.flake.modules.nixos.polystack
    config.flake.modules.nixos.polystack-zenohd
    config.flake.modules.nixos.owlstack
    config.flake.modules.nixos.ingress-mesh
    config.flake.modules.nixos.gatus
  ];
  homeModules = [
    config.flake.modules.homeManager.default
    config.flake.modules.homeManager.development
    config.flake.modules.homeManager.silverbullet
  ];
}

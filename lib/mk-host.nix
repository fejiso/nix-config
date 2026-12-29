# Standard wiring for a NixOS host: builds flake.nixosConfigurations.<name>,
# flake.colmenaNodes.<name> and (optionally) flake.images.<name> from a single
# declaration. Each flake-modules/hosts/<name>.nix imports this with its
# host-specific arguments; hosts with a different shape (standalone
# home-manager, darwin) don't use it.
{
  inputs,
  config,
  # Host name: attribute name, hostname specialArg and hosts/<name>/nixos path.
  name,
  # Geographic site: "hel", "dub", "mad", or "mobile" (dynamically picks nearest site).
  site ? "dub",
  system ? "x86_64-linux",
  # Opt-in flake.modules.nixos.* beyond `default`.
  modules ? [ ],
  # home-manager modules imported for the primary user.
  homeModules ? [ ],
  homeUser ? "z-247",
  # Colmena deploy target; null for hosts deployed by SD image instead of SSH.
  targetHost ? "${name}.netbird.cloud",
  # Build directly on the target host during `colmena apply` (Option 2 — e.g. fast remote hubs).
  buildOnTarget ? false,
  # Also build flake.images.<name> from hosts/<name>/nixos/sd-image.nix.
  sdImage ? false,
}:
let
  lib = inputs.nixpkgs.lib;
  siteConfig = import ./sites.nix;
  isSiteHub = lib.any (s: s.hub == name) (lib.attrValues siteConfig.sites);
  _checkSite =
    assert lib.assertMsg (lib.elem site siteConfig.validSites)
      "mk-host(${name}): invalid site '${site}', expected one of ${toString siteConfig.validSites}";
    true;
  specialArgs = {
    inherit inputs site;
    outputs = inputs.self;
    hostname = name;
  };
  baseModules =
    [ config.flake.modules.nixos.cli config.flake.modules.nixos.luks-discards ]
    ++ modules
    # SD hosts get the generic btrfs root (fs + grow); see
    # flake-modules/system-modules/sd-image-btrfs.nix.
    ++ lib.optional sdImage config.flake.modules.nixos.sd-image-btrfs
    ++ lib.optional (homeModules != [ ]) {
      home-manager.users.${homeUser}.imports = homeModules;
    }
    ++ [ "${inputs.self}/hosts/${name}/nixos" ];
in
assert _checkSite;
{
  flake = {
    nixosConfigurations.${name} = inputs.nixpkgs.lib.nixosSystem {
      inherit system specialArgs;
      modules = baseModules;
    };

    colmenaNodes.${name} = {
      deployment = {
        inherit targetHost buildOnTarget;
        targetUser = "root";
        tags = [ site (if isSiteHub then "hubs" else "leaves") ];
      };
      imports = baseModules;
      _module.args = {
        hostname = name;
        inherit site;
      };
    };
  } // lib.optionalAttrs sdImage {
    images.${name} =
      (inputs.nixpkgs.lib.nixosSystem {
        inherit system specialArgs;
        modules = baseModules ++ [
          config.flake.modules.nixos.sd-image-btrfs-build
          "${inputs.self}/hosts/${name}/nixos/sd-image.nix"
        ];
      }).config.system.build.sdImage;
  };
}

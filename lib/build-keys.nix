{ lib, ... }:
{
  # Shared SSH pubkey for the role account `nix-ssh` on every builder.
  # Private half lives in secrets/nix-builder.yaml as a sops secret deployed to
  # /run/secrets/nix-builder-key. Safe to share because nix-ssh's forced command
  # is locked to `nix-daemon --stdio --option builders ""` (see
  # flake-modules/system/distributed-build.nix) — inbound builds only, no
  # re-delegation.
  nixBuilderPublicKey =
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIET73bXt5BAGlLTmYQh4JZGq6I3cfAUoihP/nk+KqQZo nix-builder@fleet";

  keys = {
    butthead = {
      hostPublicKey = "AAAAC3NzaC1lZDI1NTE5AAAAIDa46hBmT7aRcNtTSKRmzTG8VBBrf9dU+GsUMgMzS7ld";
      nixPublicKey = "butthead.netbird.cloud:kK2K7QvMCdOaWkH2WeVHZegdwffpq+WnSxrFQ83kQAc=";
    };
    hierro = {
      hostPublicKey = "AAAAC3NzaC1lZDI1NTE5AAAAIBgTN8rJvs9tZlSA0t3lNQX4MY15aJWUjxASTz32NdHt";
      nixPublicKey = "hierro.netbird.cloud:avFnbUhkKpj22+Xso2AWrjEZNu7m8VeeNLBvuDiv1xk=";
    };
    # Machine formerly known as blacktop: same disk, same SSH host key. The
    # nix-serve key on disk was generated before the rename, so its embedded
    # name still says "blacktop.netbird.cloud" (keygen only runs if missing).
    tungsten = {
      hostPublicKey = "AAAAC3NzaC1lZDI1NTE5AAAAINQePaMUwEu3oPfVMg/Yk9BiX6QbDmxRBC3Icnd1GkGQ";
      nixPublicKey = "blacktop.netbird.cloud:B5ESfgNFS512fO1c6AlX3kW7L0gp77vC6FdU/KhrEEI=";
    };
    blacktop = {
      hostPublicKey = "AAAAC3NzaC1lZDI1NTE5AAAAIG6D0pkccfOXCqRSyRhBDH1FJgUtksB27Hofei0+ZNBY";
      nixPublicKey = "";
    };
    elitedex = {
      hostPublicKey = "AAAAC3NzaC1lZDI1NTE5AAAAIIjL5IsHvPwtZhjj3VYpcKMoA68f7MlHvayhakVwdG+E";
      nixPublicKey = "";
    };
    lenovix = {
      hostPublicKey = "AAAAC3NzaC1lZDI1NTE5AAAAIKjSXKkOBTwOny1O6ssb4yFOuntAKh07qiDjhJnVRXV2";
      nixPublicKey = "";
    };
    falk1 = {
      hostPublicKey = "AAAAC3NzaC1lZDI1NTE5AAAAIAGITDC/BWgGerlho5ybkEjtDJu9Ry/PqSm+m9LsxGHv";
      nixPublicKey = "falk1.netbird.cloud:tLCVWQAWcXy9dhtzh3WV1jCJzCT0xTaMepbTEHCMZr8=";
    };
    quicksilver = {
      hostPublicKey = "AAAAC3NzaC1lZDI1NTE5AAAAIEn1DP+kHksaontaHzq3jN9m8+VIWFGOK/jlVo3ENdDI";
      nixPublicKey = "";
    };
    hispanas = {
      hostPublicKey = "AAAAC3NzaC1lZDI1NTE5AAAAICzC0DNxw+lrSBF/lgGMKY2eZJWm1KD1FP47sdakZP9Z";
      # Populate from `cat /var/lib/nix-serve/cache-pub-key.pem` on hispanas so
      # locally built mad paths are trusted across the fleet (upstream/hub-signed
      # paths served by hispanas Harmonia are already trusted immediately).
      nixPublicKey = "";
    };
    snuffles = {
      hostPublicKey = "AAAAC3NzaC1lZDI1NTE5AAAAIOt+r0UbKvmpLwz13qBbxlHyuL0BZ9sg2/L83Q4FA75S";
      nixPublicKey = "";
    };
  };
}

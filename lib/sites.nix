# Site topology & Harmonia binary cache map (single source of truth).
# Consumed by lib/mk-host.nix (Colmena tags & site validation) and
# flake-modules/system/distributed-build.nix (site-aware Harmonia substituters
# and mobile dynamic site-router).
{
  harmoniaPort = 5000;
  mobileProxyPort = 15000;

  # Default site for `mobile` hosts when no hub is reachable or before first probe.
  mobileDefaultSite = "dub";

  # Fixed geographic sites. Each site has:
  #   - hub: primary always-on Harmonia host (tagged `@hubs` in Colmena, priority 10 locally)
  #   - caches: all site hosts running Harmonia that nearby peers can pull from (priority 15)
  sites = {
    hel = {
      hub = "hierro";
      caches = [ "hierro" ];
    };
    dub = {
      hub = "butthead";
      caches = [ "butthead" "lenovix" "elitedex" "a8" ];
    };
    mad = {
      hub = "hispanas";
      caches = [ "hispanas" "snuffles" "quicksilver" ];
    };
  };

  validSites = [ "hel" "dub" "mad" "mobile" ];
}

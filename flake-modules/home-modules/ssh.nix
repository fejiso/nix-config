{ ... }: {
  # Declarative ~/.ssh/config (replaces the hand-maintained file — move it
  # aside first: `mv ~/.ssh/config ~/.ssh/config.pre-nix`).
  flake.modules.homeManager.ssh = { lib, hostname ? "", ... }: {
    programs.ssh = {
      enable = true;
      enableDefaultConfig = false;

      # Emitted before `Include` and all `Host` blocks so older/non-macOS SSH
      # clients ignore options they don't support.
      extraOptionOverrides = {
        IgnoreUnknown = "PubkeyAcceptedAlgorithms,UseKeychain";
      };

      includes = lib.optional (builtins.elem hostname [ "devdesktop" "gravidesktop" "work-laptop" ]) "~/.ssh/config.d/*";

      settings = {
        # Load keys into the agent on first use (one unlock per login session;
        # sops uses the agent too, so nuci diff/deploy stops double-prompting).
        "*" = {
          AddKeysToAgent = "yes";
          Compression = "yes";
          ServerAliveInterval = 10;
          ControlMaster = "auto";
          ControlPath = "/tmp/ssh_mux_%h_%p_%r";
          ControlPersist = "30m";
          ForwardX11Trusted = "yes";
          TCPKeepAlive = "yes";
          ConnectTimeout = 200;
        };

        "github.com" = {
          HostName = "github.com";
          User = "git";
        };

        # Legacy embedded devices with old dropbear/openssh servers.
        "192.168.*.* 10.234.234.* 10.123.123.*" = {
          PubkeyAcceptedAlgorithms = "+ssh-rsa";
          HostkeyAlgorithms = "+ssh-rsa";
        };
      };
    };
  };
}

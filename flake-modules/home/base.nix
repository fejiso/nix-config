{ ... }: {
  flake.modules.homeManager.default = { inputs, outputs, lib, config, pkgs, hostname, ... }: {
    home.packages = with pkgs; [
      htop btop hwatch tree pstree wget curl unzip zip jq ripgrep fd bat eza zoxide broot fzf nmap
      zellij fish weechat
      git (if pkgs.stdenv.hostPlatform.isx86_64 then git-annex else pkgs.unstable.git-annex) gh direnv colmena
      vim nano
      f3
      mtr pfetch hyfetch fastfetch iperf3 rclone
      git-filter-repo git-crypt
      nil nix nix-index nixd rmlint age sops
    ];

    programs.home-manager.enable = true;

    services.syncthing = {
      enable = true;
    };

    xdg.enable = true;

    home.stateVersion = "25.05";

    home.sessionVariables = {
      GNUPGHOME = "${config.home.homeDirectory}/.gnupg";
      OPENCODE_ENABLE_EXA = "1";
      SOPS_AGE_KEY_FILE = config.sops.age.keyFile;
    };

    # Skip user sops-nix activation cleanly on freshly bootstrapped / edge hosts
    # where ~/.config/sops/age/keys.txt has not been provisioned.
    systemd.user.services.sops-nix = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      Unit.ConditionPathExists = config.sops.age.keyFile;
    };

    sops = {
      age.keyFile = "${config.home.homeDirectory}/.config/sops/age/keys.txt";
      validateSopsFiles = false;

      secrets = {
        git-credentials = {
          sopsFile = "${inputs.private}/secrets/git-credentials-age.yaml";
          key = "git_credentials";
          path = "${config.home.homeDirectory}/.git-credentials";
          mode = "0600";
        };
        acoustid-apikey = {
          sopsFile = "${inputs.private}/secrets/beets.yaml";
          key = "acoustid_apikey";
        };
        lastfm-password = {
          sopsFile = "${inputs.private}/secrets/music.yaml";
          key = "lastfm_password_hash";
        };
        listenbrainz-token = {
          sopsFile = "${inputs.private}/secrets/music.yaml";
          key = "listenbrainz_token";
        };
        atuin-key = {
          sopsFile = "${inputs.private}/secrets/atuin.yaml";
          key = "atuin_key";
          path = "${config.home.homeDirectory}/.local/share/atuin/key";
          mode = "0600";
        };
      } // lib.optionalAttrs (builtins.elem hostname [ "devdesktop" "gravidesktop" "work-laptop" ]) {
        work-fish = {
          sopsFile = "${inputs.private}/secrets/work.yaml";
          key = "fish_config";
          path = "${config.home.homeDirectory}/.config/fish/conf.d/work-secrets.fish";
          mode = "0600";
        };
        work-ssh = {
          sopsFile = "${inputs.private}/secrets/work.yaml";
          key = "ssh_config";
          path = "${config.home.homeDirectory}/.ssh/config.d/work";
          mode = "0600";
        };
      };
    };
  };
}

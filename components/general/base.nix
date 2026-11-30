{
  config,
  lib,
  pkgs,
  ...
}:
with lib; {
  imports = [];
  config = lib.mkMerge [
    (lib.mkIf (pkgs.stdenv.hostPlatform.isDarwin) {
      system.stateVersion = config.personalConfig.system.darwinStateVersion;
    })
    {
      time.timeZone = config.personalConfig.system.timeZone;
      nixpkgs.config.allowUnfree = true;
      environment.systemPackages = with pkgs;
        [
          dust
          yazi
          broot
          btop
          nix-output-monitor
          sops
          age
          screen
          vim
          curl
          wget
          git
          htop
          rsync
          p7zip
          jq
          deploy-rs
          gnupg
          tree
          pwgen
          ssh-to-age
        ]
        ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
          ghostty.terminfo
          wezterm.terminfo
        ]
        ++ lib.optionals config.personalConfig.system.developerPackages [
          gnumake
          cmake
        ];
      nix = {
        optimise.automatic = true;
        # The private infra cache is LAN-only and token-authenticated;
        # opt-in per host so external consumers never substitute from it.
        settings = lib.mkIf config.personalConfig.system.privateCache {
          extra-substituters = ["https://cache.infra.lan.animus.design"];
          extra-trusted-public-keys = ["infra-nix-cache-1:06JS5MlUI/C/zpsS8+SYuE2iiSBSeYIuEKUc1opqVJM="];
        };
        gc = {
          automatic = true;
          options = "--delete-older-than 7d";
        };
        extraOptions = ''
          experimental-features = nix-command flakes
          keep-outputs = true
          keep-derivations = true
          !include /etc/nix/access-tokens
        '';
      };
    }
  ];
}

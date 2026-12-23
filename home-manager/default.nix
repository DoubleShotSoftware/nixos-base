{ config, lib, pkgs, constants ? import ../models/constants.nix, ... }:
with lib;
let
  unstable-packages = with pkgs.unstable; [
    rsync
    bat
    bottom
    coreutils
    curl
    dust
    fd
    findutils
    fx
    git
    git-crypt
    htop
    killall
    mosh
    procs
    ripgrep
    sd
    tmux
    tree
    unzip
    wget
    yazi
    zip
  ] ++ lib.optional (!isNixOs) jq;

  fetchGroup = keyColor: map (module: module // { inherit keyColor; });
  
  # Basic packages everyone needs
  essential-packages = with pkgs; [
    gh # for bootstrapping
  ];
  
  # Development packages (language servers, formatters, linters)
  # Note: Editor (nixcats) is handled by nvim.nix based on user's languages
  dev-packages = with pkgs; [
    tree-sitter

    # language servers
    vscode-langservers-extracted # html, css, json, eslint
    yaml-language-server
    nil # nix

    # formatters and linters
    alejandra # nix
    deadnix # nix
    prettier
    shellcheck
    shfmt
    statix # nix
  ];
  
  # Running as the NixOS home-manager module (not standalone on another
  # distro). Decided from the module context, not the evaluating machine:
  # `builtins.pathExists /etc/NIXOS` is false under pure flake eval and true
  # under --impure, so the same commit produced two different closures
  # depending on how it was built.
  isNixOs = pkgs.stdenv.hostPlatform.isLinux && config.submoduleSupport.enable;
  
  # When used within NixOS, username is provided by home.username
  # When used standalone, we need to extract from personalConfig
  hasPersonalConfig = config ? personalConfig && config.personalConfig ? users;
  userList = if hasPersonalConfig
    then attrNames config.personalConfig.users
    else [];
  
  # In standalone mode, assert single user
  standaloneUsername = if length userList == 1 
    then head userList
    else if length userList == 0
    then null  # Will use home.username if set
    else throw "Home-manager standalone configuration requires exactly one user in personalConfig.users, found: ${toString (length userList)}";
  
  # Use standalone username if available, otherwise let home-manager handle it
  username = if standaloneUsername != null
    then standaloneUsername
    else null;
  
  # Get the user's configuration if available
  userConfig = if hasPersonalConfig && username != null && config.personalConfig.users ? ${username}
    then config.personalConfig.users.${username}
    else {};
in
{
  imports = [
    ../models
    ./fish
    ./zsh
    ./bash
    ./shell-injector
    ./homebrew-init.nix
    ./nvim.nix
    ./starship.nix
    ./git.nix
    ./gnome.nix
    ./programs.nix
  ];
  
  config = mkMerge [
    # Only set username if we determined it from personalConfig
    (mkIf (username != null) {
      home = {
        username = username;
        homeDirectory = if pkgs.stdenv.hostPlatform.isDarwin 
          then "/Users/${username}" 
          else "/home/${username}";
        sessionVariables = {
          SHELL = "${pkgs.bash}/bin/bash";
        };
      };
    })
    # Always set these regardless of username
    {
      home = {
        stateVersion = if config.personalConfig ? system
          then config.personalConfig.system.nixStateVersion
          else constants.nixStateVersion;
        packages = essential-packages
          ++ unstable-packages
          ++ lib.optionals (userConfig.nvim or false) dev-packages;

        # Common tool paths
        sessionPath = [
          "$HOME/.dotnet/tools"
          "$HOME/.npm-global/bin"
        ];
      };
      # Expire old home-manager generations (keep last 3 days)
      systemd.user.services.hm-gc = {
        Unit.Description = "Remove old home-manager generations";
        Service = {
          Type = "oneshot";
          ExecStart = "${config.programs.home-manager.package}/bin/home-manager expire-generations '-3 days'";
        };
      };
      systemd.user.timers.hm-gc = {
        Unit.Description = "Weekly home-manager generation cleanup";
        Timer = {
          OnCalendar = "weekly";
          Persistent = true;
        };
        Install.WantedBy = [ "timers.target" ];
      };

      programs = {
        fastfetch = {
          enable = true;
          package = pkgs.unstable.fastfetch;
          settings = {
            logo.padding.top = 1;
            display.separator = " ➜  ";
            modules =
              fetchGroup "#7aa2f7" [
                { type = "os"; key = "OS"; }
                { type = "kernel"; key = " ├ Kernel"; }
                { type = "uptime"; key = " ├ Uptime"; }
                { type = "packages"; key = " ├ Packages"; }
                { type = "shell"; key = " └ Shell"; }
              ]
              ++ [ "break" ]
              ++ fetchGroup "#bb9af7" [
                { type = "wm"; key = "WM"; }
                { type = "wmtheme"; key = " ├ Theme"; }
                { type = "icons"; key = " ├ Icons"; }
                { type = "cursor"; key = " ├ Cursor"; }
                { type = "terminal"; key = " ├ Terminal"; }
                { type = "terminalfont"; key = " └ Font"; }
              ]
              # Read now-playing metadata from the Linux session bus via MPRIS.
              ++ lib.optional pkgs.stdenv.hostPlatform.isLinux {
                type = "media";
                key = "Media";
                keyColor = "#9ece6a";
                format = "{combined:-50}{?player-name} · {player-name}{?}";
              }
              ++ [ "break" ]
              ++ fetchGroup "#7dcfff" [
                { type = "host"; key = "Host"; }
                { type = "cpu"; key = " ├ CPU"; }
                { type = "gpu"; key = " ├ GPU"; }
                { type = "memory"; key = " ├ Memory"; }
                { type = "swap"; key = " ├ Swap"; }
                { type = "disk"; key = " ├ Disk"; }
                { type = "monitor"; key = " └ Monitor"; }
              ];
          };
        };
        home-manager.enable = true;
        nix-index = {
          enable = true;
          enableFishIntegration = true;
        };
        nix-index-database.comma.enable = true;
        zellij.enable = true;
      };
    }
  ];
}

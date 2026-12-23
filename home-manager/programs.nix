{
  config,
  lib,
  pkgs,
  ...
}: let
  # Get personalConfig - handle both NixOS and home-manager contexts
  personalConfig = config._module.args.personalConfig or config.personalConfig or {};
  users = personalConfig.users or {};

  # Determine username - in home-manager context, use config.home.username
  username =
    config.home.username or (
      if lib.length (lib.attrNames users) == 1
      then lib.head (lib.attrNames users)
      else null
    );

  # Get user config
  userConfig =
    if username != null && users ? ${username}
    then users.${username}
    else {};

  # Determine the user's shell
  userShell = userConfig.shell or "bash";
in {
  programs.fish.interactiveShellInit = lib.mkIf (
    config.programs.television.enable
    && config.programs.television.enableFishIntegration
  ) (lib.mkAfter ''
    # Keep multiline selections intact and pass the current history namespace to tv.
    function tv_shell_history
      if set -q fish_history
        set -fx fish_history "$fish_history"
      end

      set -l current_prompt (commandline -cp)
      printf "\n"
      set -l selection (tv fish-history --input "$current_prompt" --inline --no-status-bar | string collect)
      if test -n "$selection"
        commandline --replace -- "$selection"
      end
      printf "\033[A"
      commandline -f repaint
    end
  '');

  programs = {
    television = {
      enable = true;
      enableBashIntegration = userShell == "bash";
      enableFishIntegration = userShell == "fish";
      enableZshIntegration = userShell == "zsh";
      channels.fish-history = lib.mkIf config.programs.television.enableFishIntegration {
        metadata = {
          name = "fish-history";
          description = "Search Fish command history";
        };
        source = {
          command = "${lib.getExe pkgs.fish} --no-config -c 'builtin history search --null'";
          entry_delimiter = "\\0";
          no_sort = true;
        };
      };
    };
    # fzf = {
    #   enable = true;
    #   enableBashIntegration = userShell == "bash";
    #   enableFishIntegration = userShell == "fish";
    #   enableZshIntegration = userShell == "zsh";
    # };
    lsd = {
      enable = true;
      enableBashIntegration = userShell == "bash";
      enableFishIntegration = userShell == "fish";
      enableZshIntegration = userShell == "zsh";
    };
    zoxide = {
      enable = true;
      enableBashIntegration = userShell == "bash";
      enableFishIntegration = userShell == "fish";
      enableZshIntegration = userShell == "zsh";
      options = ["--cmd cd"];
    };
    broot = {
      enable = true;
      enableBashIntegration = userShell == "bash";
      enableFishIntegration = userShell == "fish";
      enableZshIntegration = userShell == "zsh";
    };
    direnv = {
      enable = true;
      nix-direnv.enable = true;
    };
  };
}

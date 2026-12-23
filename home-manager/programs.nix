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
  televisionTheme = "tokyonight-transparent";
in {
  # Television 0.15 leaves the terminal background alone when this key is omitted.
  xdg.configFile."television/themes/${televisionTheme}.toml".source = lib.mkIf config.programs.television.enable (
    (pkgs.formats.toml {}).generate "${televisionTheme}.toml" {
      border_fg = "#565f89";
      text_fg = "#c0caf5";
      dimmed_text_fg = "#a9b1d6";
      input_text_fg = "#c0caf5";
      result_count_fg = "#7aa2f7";
      result_name_fg = "#7aa2f7";
      result_line_number_fg = "#e0af68";
      result_value_fg = "#a9b1d6";
      selection_bg = "#394260";
      selection_fg = "#c0caf5";
      match_fg = "#7dcfff";
      preview_title_fg = "#bb9af7";
      channel_mode_fg = "#1a1b26";
      channel_mode_bg = "#7aa2f7";
      remote_control_mode_fg = "#1a1b26";
      remote_control_mode_bg = "#9ece6a";
      action_picker_mode_fg = "#1a1b26";
      action_picker_mode_bg = "#bb9af7";
    }
  );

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
      settings.ui = {
        theme = televisionTheme;
        input_bar = {
          prompt = "❯";
          border_type = "rounded";
        };
        results_panel.border_type = "rounded";
        preview_panel.border_type = "rounded";
        status_bar = {
          separator_open = "";
          separator_close = "";
        };
      };
      channels.fish-history = lib.mkIf config.programs.television.enableFishIntegration {
        metadata = {
          name = "fish-history";
          description = "Search Fish command history";
        };
        source = {
          shell = "bash";
          # Fish selects the history file at startup; preserve an empty private history.
          command = ''fish_history="''${fish_history-fish}" ${lib.getExe pkgs.fish} --no-config -c 'builtin history search --null' '';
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

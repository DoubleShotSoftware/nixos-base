{
  config,
  lib,
  ...
}: let
  personalConfig = config._module.args.personalConfig or config.personalConfig or {};
  users = personalConfig.users or {};
  userNames = builtins.attrNames users;
  username =
    config.home.username or (
      if builtins.length userNames == 1
      then builtins.head userNames
      else null
    );
  languages =
    if username == null
    then []
    else users.${username}.languages or [];
  hasLanguage = language: builtins.elem language languages;
  toolSegment = content: {
    style = "fg:crust bg:green";
    format = "[ ${content} ]($style)";
  };
in {
  programs = {
    starship.enable = true;
    starship.presets = ["catppuccin-powerline"];
    starship.settings = {
      # Adapt the preset while keeping the prompt on one line.
      add_newline = false;
      format =
        "[](red)$os$hostname"
        + "[](fg:red bg:peach)$directory"
        + "[](fg:peach bg:yellow)$git_branch$git_status$git_state"
        + "[](fg:yellow bg:green)$nodejs$bun$rust$golang$php$python$dotnet$java$kotlin$terraform"
        + "[](fg:green bg:sapphire)$direnv$nix_shell"
        + "[](fg:sapphire bg:lavender)$time"
        + "[ ](fg:lavender)$cmd_duration$jobs$character";

      os.symbols.NixOS = "";
      hostname = {
        ssh_only = false;
        trim_at = "";
        style = "fg:crust bg:red";
        format = "[ $hostname ]($style)";
      };
      directory = {
        style = "fg:crust bg:peach";
        read_only_style = "fg:crust bg:peach";
        format = "[ $path]($style)[$read_only]($read_only_style)[ ]($style)";
        truncate_to_repo = false;
        truncation_length = 8;
        truncation_symbol = "…/";
        substitutions = {
          Documents = "Documents";
          Downloads = "Downloads";
          Music = "Music";
          Pictures = "Pictures";
          Developer = "Developer";
        };
      };
      git_branch = {
        symbol = "";
        style = "fg:crust bg:yellow";
        format = "[ $symbol $branch ]($style)";
      };
      git_status = {
        style = "fg:crust bg:yellow";
        format = "[($all_status$ahead_behind )]($style)";
      };
      git_state = {
        style = "fg:crust bg:yellow";
        format = "[ $state( $progress_current/$progress_total) ]($style)";
      };
      direnv = {
        disabled = false;
        style = "fg:crust bg:sapphire";
        format = "[ direnv:$loaded/$allowed ]($style)";
      };
      nix_shell = {
        style = "fg:crust bg:sapphire";
        format = "[ nix:$state( \\($name\\)) ]($style)";
      };
      cmd_duration = {
        min_time = 2000;
        style = "bold yellow";
        format = "[took $duration]($style) ";
        show_milliseconds = false;
        show_notifications = false;
      };
      time = {
        disabled = false;
        time_format = "%R";
        style = "fg:crust bg:lavender";
        format = "[  $time ]($style)";
      };

      # Use the same per-user selection as components/languages.
      dotnet =
        toolSegment "$symbol($version)( 🎯 $tfm)"
        // {
          disabled = lib.mkDefault (!hasLanguage "dotnet");
        };
      java =
        toolSegment "$symbol($version)"
        // {
          disabled = lib.mkDefault (!hasLanguage "kotlin");
        };
      kotlin =
        toolSegment "$symbol($version)"
        // {
          disabled = lib.mkDefault (!hasLanguage "kotlin");
        };
      nodejs = toolSegment "node:($version)" // {
        disabled = lib.mkDefault (!hasLanguage "typescript");
      };
      python =
        toolSegment "$symbol($version)( \\($virtualenv\\))"
        // {
          disabled = lib.mkDefault (!hasLanguage "python");
        };
      rust = toolSegment "rust:($version)" // {
        disabled = lib.mkDefault (!hasLanguage "rust");
      };
      terraform =
        toolSegment "$symbol$workspace"
        // {
          disabled = lib.mkDefault (!(hasLanguage "terraform" || hasLanguage "tofu"));
          detect_extensions = lib.mkDefault ["tf" "tfplan" "tfstate" "tofu"];
        };
      gcloud.disabled = true;
      kubernetes.disabled = true;
      ruby.disabled = true;

      character = {
        success_symbol = "[❯](bold green)";
        error_symbol = "[❯](bold red)";
      };
    };
  };
}

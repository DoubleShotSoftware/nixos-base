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
    style = "fg:#769ff0 bg:#212736";
    format = "[ ${content} ]($style)";
  };
in {
  programs = {
    starship.enable = true;
    starship.presets = ["tokyo-night"];
    starship.settings = {
      # Extend the preset with the host's OS and selected development tools.
      add_newline = false;
      format =
        "[░▒▓](#a3aed2)$os$hostname"
        + "[](fg:#a3aed2 bg:#769ff0)$directory"
        + "[](fg:#769ff0 bg:#394260)$git_branch$git_status"
        + "[](fg:#394260 bg:#212736)"
        + "$nix_shell$nodejs$bun$rust$golang$php$python$dotnet$java$kotlin$terraform$cmd_duration"
        + "[](fg:#212736 bg:#1d2230)$time"
        + "[ ](fg:#1d2230)$character";

      os = {
        disabled = false;
        style = "fg:#090c0c bg:#a3aed2";
        format = "[ $symbol ]($style)";
        symbols = {
          Linux = "󰌽";
          Macos = "󰀵";
          NixOS = "";
        };
      };
      hostname = {
        ssh_only = true;
        style = "fg:#090c0c bg:#a3aed2";
        format = "[$hostname ]($style)";
      };

      nix_shell = toolSegment "$symbol$state( \\($name\\))";
      cmd_duration = toolSegment "$duration";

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
      nodejs.disabled = lib.mkDefault (!hasLanguage "typescript");
      python =
        toolSegment "$symbol($version)( \\($virtualenv\\))"
        // {
          disabled = lib.mkDefault (!hasLanguage "python");
        };
      rust.disabled = lib.mkDefault (!hasLanguage "rust");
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
        success_symbol = "[❯](bold #9ece6a)";
        error_symbol = "[❯](bold #f7768e)";
      };
    };
  };
}

{config, lib, ...}: let
  personalConfig = config._module.args.personalConfig or config.personalConfig or {};
  users = personalConfig.users or {};
  userNames = builtins.attrNames users;
  username = config.home.username or (if builtins.length userNames == 1 then builtins.head userNames else null);
  languages = if username == null then [] else users.${username}.languages or [];
  hasLanguage = language: builtins.elem language languages;
in {
  programs = {
    starship.enable = true;
    starship.settings = {
      # Use the same per-user selection as components/languages.
      aws.disabled = lib.mkDefault (!hasLanguage "aws");
      dotnet.disabled = lib.mkDefault (!hasLanguage "dotnet");
      java.disabled = lib.mkDefault (!hasLanguage "kotlin");
      kotlin.disabled = lib.mkDefault (!hasLanguage "kotlin");
      nodejs.disabled = lib.mkDefault (!hasLanguage "typescript");
      python.disabled = lib.mkDefault (!hasLanguage "python");
      rust.disabled = lib.mkDefault (!hasLanguage "rust");
      terraform = {
        disabled = lib.mkDefault (!(hasLanguage "terraform" || hasLanguage "tofu"));
        detect_extensions = lib.mkDefault ["tf" "tfplan" "tfstate" "tofu"];
      };

      gcloud.disabled = true;
      kubernetes.disabled = true;
      ruby.disabled = true;

      palette = "tokyo_night";
      palettes.tokyo_night = {
        blue = "#7aa2f7";
        cyan = "#7dcfff";
        green = "#9ece6a";
        purple = "#bb9af7";
        red = "#f7768e";
        yellow = "#e0af68";
      };

      directory = {
        style = "bold blue";
        truncate_to_repo = false;
        truncation_length = 8;
      };
      git_branch.style = "purple";
      git_status.style = "bold red";
      hostname = {
        ssh_only = false;
        style = "bold cyan";
      };
      cmd_duration.style = "bold yellow";
      character = {
        success_symbol = "[❯](bold green)";
        error_symbol = "[❯](bold red)";
      };
    };
  };
}

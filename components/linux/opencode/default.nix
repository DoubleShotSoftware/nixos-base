# opencode 2 (https://opencode.ai) installed per-user via npm (@opencode/cli,
# the V2 rename of opencode-ai) into the user's ~/.npm-global, run as a
# home-manager systemd user service:
#   - opencode-web        : the server + web UI (opencode serve), restart-on-failure
#   - opencode-update     : manual npm update to @latest, restarts the web server
#   - opencode-web-reload : restarts the web server when opencode.jsonc changes
# The server is deliberately never restarted on a schedule: OpenCode 2 keeps all
# live sessions in one central process, so updates are applied only when the
# user starts opencode-update, or on a config change / reboot.
# Linger is enabled for the chosen users so the server survives logout.
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit
    (lib)
    concatMap
    concatStringsSep
    escapeShellArg
    genAttrs
    hasAttr
    makeBinPath
    mapAttrsToList
    mkEnableOption
    mkIf
    mkOption
    replaceStrings
    types
    ;
  cfg = config.personalConfig.linux.opencode;
  languages = import ../../languages/default.nix {inherit config lib pkgs;};

  envExports =
    concatStringsSep "\n"
    (mapAttrsToList (k: v: "export ${k}=${escapeShellArg v}") cfg.environment);

  # Language session variables may deliberately refer to the service user's
  # home and inherited PATH, so retain those shell expansions while quoting
  # the rest of each value.
  shellEnvValue = value: let
    homeMarker = "__OPENCODE_HOME__";
    pathMarker = "__OPENCODE_PATH__";
    escapedValue = escapeShellArg (replaceStrings ["$HOME" "$PATH"] [homeMarker pathMarker] value);
  in
    replaceStrings [homeMarker pathMarker] ["\"$HOME\"" "\"$PATH\""] escapedValue;

  environmentFiles = map (path: "-%h/${path}") cfg.environmentFiles;

  # install: ensure the configured package is present; update: force @latest.
  # Both target the user's ~/.npm-global prefix (same convention as the
  # typescript component). Presence is checked by package name rather than
  # `command -v opencode` so the opencode-ai -> @opencode/cli rename migrates
  # automatically: the stale V1 package is left in place (uninstalling it could
  # remove the shared bin/opencode link), and the latest npm install always
  # wins the bin link.
  npmScript = pkgs.writeScript "opencode-npm" ''
    #!/usr/bin/env bash
    set -euo pipefail
    export npm_config_prefix="$HOME/.npm-global"
    export PATH="${pkgs.nodejs}/bin:$HOME/.npm-global/bin:$PATH"
    ${pkgs.coreutils}/bin/mkdir -p "$npm_config_prefix"
    case "''${1:-install}" in
      install) npm ls -g --depth=0 -- '${cfg.package}' >/dev/null 2>&1 || npm install -g '${cfg.package}@latest' ;;
      update)  npm install -g '${cfg.package}@latest' ;;
      *) echo "usage: opencode-npm install|update" >&2; exit 2 ;;
    esac
  '';

  # V2 serves the web UI from the same server that powers the TUI; `opencode
  # serve` is the foreground form for supervisors like systemd (the alternative
  # `opencode service` background daemon is per-user interactive, not fitted to
  # a unit). The server is password-protected: pin OPENCODE_PASSWORD via
  # cfg.environment or an environment file, else a new password is generated on
  # every start (Basic auth username is always `opencode`).
  webScript = user: let
    languageConfig = languages.getUserLanguageConfigs (config.personalConfig.users.${user} or {}) user;
    languagePackages = languageConfig.packages;
    languageEnvExports =
      concatStringsSep "\n"
      (mapAttrsToList (k: v: "export ${k}=${shellEnvValue v}") languageConfig.sessionVariables);
  in
    pkgs.writeScript "opencode-web-${user}" ''
      #!/usr/bin/env bash
      set -euo pipefail
      export PATH="$HOME/.npm-global/bin:${pkgs.nodejs}/bin:${makeBinPath languagePackages}:$PATH"
      ${languageEnvExports}
      ${envExports}
      exec "$HOME/.npm-global/bin/opencode" serve --hostname ${cfg.hostname} --port ${toString cfg.port}
    '';

  restartWeb = "${pkgs.systemd}/bin/systemctl --user try-restart opencode-web.service";

  userUnits = user: {
    systemd.user.services.opencode-web = {
      Unit = {
        Description = "opencode server + web UI";
        Documentation = ["https://opencode.ai"];
      };
      Service = {
        Type = "simple";
        # The leading '-' makes each user-owned file optional. Keep MCP tokens
        # out of the Nix store by placing KEY=value entries in these files.
        EnvironmentFile = environmentFiles;
        # Self-heal: install on first start (and after a failed/absent install),
        # then run the web server. Restart retries the whole chain.
        ExecStartPre = "${npmScript} install";
        ExecStart = "${webScript user}";
        Restart = "on-failure";
        RestartSec = "10s";
      };
      Install.WantedBy = ["default.target"];
    };

    # Not on a timer on purpose: V2 holds all live sessions in this one
    # process, so only restart when the user asks for an update
    # (`systemctl --user start opencode-update`), on a config change, or at
    # login. V1 plugins do not load under V2, so after the opencode-ai ->
    # @opencode/cli jump, check the plugin config as well.
    systemd.user.services.opencode-update = {
      Unit.Description = "Update opencode to the latest npm release and restart the web server (manual)";
      Service = {
        Type = "oneshot";
        ExecStart = "${npmScript} update";
        ExecStartPost = restartWeb;
      };
    };

    # A .path unit activates the .service of the same name on change.
    systemd.user.paths.opencode-web-reload = {
      Unit.Description = "Watch opencode.jsonc for changes";
      Path.PathModified = "%h/.config/opencode/opencode.jsonc";
      Install.WantedBy = ["paths.target"];
    };

    systemd.user.services.opencode-web-reload = {
      Unit.Description = "Restart opencode web after config change";
      Service = {
        Type = "oneshot";
        ExecStart = restartWeb;
      };
    };
  };
in {
  imports = [./litellm-models.nix];

  options.personalConfig.linux.opencode = {
    enable = mkEnableOption "opencode npm install + web server (per-user, home-manager)";
    users = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Users to install opencode for and run the web server as.";
    };
    package = mkOption {
      type = types.str;
      default = "@opencode/cli";
      description = "npm package installed globally into the user's ~/.npm-global. OpenCode 2 renamed opencode-ai to @opencode/cli (opencode-ai is frozen at the last V1 release).";
    };
    port = mkOption {
      type = types.port;
      default = 4096;
      description = "Port the opencode web server listens on.";
    };
    hostname = mkOption {
      type = types.str;
      default = "0.0.0.0";
      description = "Hostname/IP the opencode web server binds to.";
    };
    environment = mkOption {
      type = types.attrsOf types.str;
      default = {
        OPENCODE_ENABLE_EXA = "1";
        OPENCODE_ENABLE_PARALLEL = "1";
      };
      description = "Environment variables exported for the opencode web server. Set OPENCODE_PASSWORD here (or in an environment file) to pin the web UI password; otherwise V2 generates a new one on every start.";
    };
    environmentFiles = mkOption {
      type = types.listOf types.str;
      default = [".config/opencode/environment"];
      description = "Optional environment files, relative to each configured user's home directory, loaded by opencode-web in order.";
    };
  };

  config = mkIf cfg.enable {
    # Refuse to fabricate a home-manager profile for a user that isn't a
    # declared account (catches typos in `users`).
    assertions =
      concatMap (u: [
        {
          assertion = hasAttr u config.users.users;
          message = "personalConfig.linux.opencode.users: \"${u}\" is not a configured system account (users.users.\"${u}\" is unset). Declare it, e.g. via an entry in personalConfig.users.\"${u}\" or a users.users.\"${u}\" block in the host config.";
        }
        {
          assertion = hasAttr u config.personalConfig.users;
          message = "personalConfig.linux.opencode.users: \"${u}\" has no entry in personalConfig.users, so home-manager builds no profile for it (home.stateVersion ends up undefined and the build fails). Add users.\"${u}\" = { userType = \"normal\"; ...; } to the host's personalConfig.users.";
        }
      ])
      cfg.users;

    # The web server must outlive interactive logins.
    personalConfig.linux.linger = {
      enable = true;
      users = cfg.users;
    };
    home-manager.users = genAttrs cfg.users userUnits;
  };
}

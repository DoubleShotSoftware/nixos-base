# opencode 2 (https://opencode.ai) installed per-user via npm (@opencode/cli,
# the V2 rename of opencode-ai) into the user's ~/.npm-global, run as a
# home-manager systemd user service:
#   - opencode-web    : configures + starts OpenCode's shared background server
#   - opencode-update : manual npm update to @latest, restarts the server
# OpenCode 2 keeps all live sessions in one shared process and reloads
# opencode.json(c) by itself, so config edits never restart it. It reads its
# service config (hostname, port, password, env) only at start, so it is
# stopped only when that changes, on a manual update, or when systemd restarts
# opencode-web (e.g. a home-manager switch that changes the unit).
# Linger is enabled for the chosen users so the server survives logout.
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit
    (lib)
    attrNames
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
    remove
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

  environmentFileArgs = concatStringsSep " " (map escapeShellArg cfg.environmentFiles);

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
      install) npm ls -g --depth=0 -- ${escapeShellArg cfg.package} >/dev/null 2>&1 || npm install -g ${escapeShellArg "${cfg.package}@latest"} ;;
      update)  npm install -g ${escapeShellArg "${cfg.package}@latest"} ;;
      *) echo "usage: opencode-npm install|update" >&2; exit 2 ;;
    esac
  '';

  # V2's shared server is a detached process that TUI clients discover (or
  # spawn) on their own, so it cannot rely on this unit's shell environment:
  # persist every required variable (and the language-tool PATH) in the
  # service config. That file is edited directly because `opencode service set`
  # takes values as argv (visible in /proc/<pid>/cmdline) and stops the running
  # server on every call, even when nothing changes. jq reads the values from
  # its environment instead.
  webScript = user: let
    languageConfig = languages.getUserLanguageConfigs (config.personalConfig.users.${user} or {}) user;
    languagePackages = languageConfig.packages;
    languageEnvExports =
      concatStringsSep "\n"
      (mapAttrsToList (k: v: "export ${k}=${shellEnvValue v}") languageConfig.sessionVariables);
    # Include variables declared by Nix and by each environment file. The
    # script sources those files before this loop runs.
    serviceEnvNames =
      concatStringsSep " "
      (
        map escapeShellArg (
          remove "OPENCODE_PASSWORD" (
            remove "PATH" (attrNames (languageConfig.sessionVariables // cfg.environment))
          )
          ++ ["PATH"]
        )
      );
  in
    pkgs.writeScript "opencode-web-${user}" ''
      #!/usr/bin/env bash
      set -euo pipefail
      export PATH="$HOME/.npm-global/bin:${pkgs.nodejs}/bin:${makeBinPath languagePackages}:$PATH"
      ${languageEnvExports}
      ${envExports}
      for relativeEnvFile in ${environmentFileArgs}; do
        envFile="$HOME/$relativeEnvFile"
        [ -r "$envFile" ] || continue
        set -a
        . "$envFile"
        set +a
      done

      mapfile -t serviceEnvNames < <(
        {
          printf '%s\n' ${serviceEnvNames}
          for relativeEnvFile in ${environmentFileArgs}; do
            envFile="$HOME/$relativeEnvFile"
            [ -r "$envFile" ] || continue
            ${pkgs.gnused}/bin/sed -n -E 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=.*/\2/p' "$envFile"
          done
        } | ${pkgs.gnugrep}/bin/grep -vx OPENCODE_PASSWORD | ${pkgs.coreutils}/bin/sort -u
      )

      opencode="$HOME/.npm-global/bin/opencode"
      serviceFile="$HOME/.config/opencode/service.json"
      umask 077
      ${pkgs.coreutils}/bin/mkdir -p "$HOME/.config/opencode"
      tmp="$(${pkgs.coreutils}/bin/mktemp "$serviceFile.XXXXXX")"
      trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT

      # Merge over the existing file: keeps the generated password and any
      # settings or variables the user added with `opencode service set`.
      { if [ -s "$serviceFile" ]; then ${pkgs.coreutils}/bin/cat "$serviceFile"; else echo '{}'; fi; } |
        ${pkgs.jq}/bin/jq \
          --arg hostname ${escapeShellArg cfg.hostname} \
          --argjson port ${toString cfg.port} \
          '.hostname = $hostname
           | .port = $port
           | if $ENV.OPENCODE_PASSWORD != null then .password = $ENV.OPENCODE_PASSWORD else . end
           | .env = ((.env // {}) + ($ENV | with_entries(select(.key | IN($ARGS.positional[])))))' \
          --args "''${serviceEnvNames[@]}" > "$tmp"

      # The server only reads this file at start, so stop it for a real change
      # only; `service start` is a no-op while it is already running.
      if [ ! -s "$serviceFile" ] ||
        [ "$(${pkgs.jq}/bin/jq -S . "$serviceFile")" != "$(${pkgs.jq}/bin/jq -S . "$tmp")" ]; then
        # Install before stopping: a client that respawns the server in
        # between must already read the new config.
        ${pkgs.coreutils}/bin/mv "$tmp" "$serviceFile"
        "$opencode" service stop
      fi

      unset OPENCODE_PASSWORD
      "$opencode" service start
    '';

  restartWeb = "${pkgs.systemd}/bin/systemctl --user restart opencode-web.service";

  # A legacy hand-written drop-in replaces ExecStart, but leaves ExecStartPre
  # intact. Remove only the exact obsolete override, then run the loader here:
  # the current start job may already have selected the old ExecStart.
  cleanupLegacyDropin = user:
    pkgs.writeShellScript "opencode-cleanup-legacy-dropin" ''
      set -eu
      dropin="$HOME/.config/systemd/user/opencode-web.service.d/override.conf"
      if [ -f "$dropin" ] && [ ! -L "$dropin" ] &&
        ${pkgs.diffutils}/bin/cmp -s "$dropin" <(printf '%s\n' \
          '[Service]' \
          'Type=oneshot' \
          'RemainAfterExit=yes' \
          'ExecStart=' \
          "ExecStart=$HOME/.npm-global/bin/opencode service start" \
          "ExecStop=$HOME/.npm-global/bin/opencode service stop"); then
        ${pkgs.coreutils}/bin/rm -- "$dropin"
        ${pkgs.systemd}/bin/systemctl --user daemon-reload
        ${webScript user}
      fi
    '';

  userUnits = user: {
    systemd.user.services.opencode-web = {
      Unit = {
        Description = "opencode server + web UI";
        Documentation = ["https://dev.opencode.ai/v2/docs/cli"];
      };
      Service = {
        # `service start` launches OpenCode's detached central server and
        # returns; keep the unit active while that server is expected to run.
        Type = "oneshot";
        RemainAfterExit = true;
        # Self-heal: install on first start (and after a failed/absent install),
        # then run the web server. Restart retries the whole chain.
        ExecStartPre = [
          "${npmScript} install"
          "${cleanupLegacyDropin user}"
        ];
        ExecStart = "${webScript user}";
        Restart = "on-failure";
        RestartSec = "10s";
      };
      Install.WantedBy = ["default.target"];
    };

    # Not on a timer on purpose: V2 holds all live sessions in this one
    # process, so only restart when the user asks for an update
    # (`systemctl --user start opencode-update`). V1 plugins do not load under
    # V2, so after the opencode-ai -> @opencode/cli jump, check the plugin
    # config as well.
    systemd.user.services.opencode-update = {
      Unit.Description = "Update opencode to the latest npm release and restart the server (manual)";
      Service = {
        Type = "oneshot";
        ExecStart = "${npmScript} update";
        # A client-spawned server lives outside opencode-web's cgroup, so stop
        # it explicitly or it would keep running the old release. `restart`
        # (not try-restart) brings it back even if the unit was inactive.
        ExecStartPost = [
          "-%h/.npm-global/bin/opencode service stop"
          restartWeb
        ];
      };
    };
  };
in {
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
      description = "Non-secret environment variables for the shared OpenCode server (these end up in the world-readable Nix store). Put secrets, including OPENCODE_PASSWORD to pin the service password, in environmentFiles instead.";
    };
    environmentFiles = mkOption {
      type = types.listOf types.str;
      default = [".config/opencode/mcp.env"];
      description = "Optional shell-style environment files, relative to each configured user's home directory, sourced by opencode-web and registered on the central OpenCode service in order.";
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

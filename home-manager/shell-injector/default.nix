{ config, lib, pkgs, ... }:
with lib;
let
  # Get personalConfig - handle both NixOS and home-manager contexts
  personalConfig = config._module.args.personalConfig or config.personalConfig or {};
  users = personalConfig.users or {};
  
  # Determine username - in home-manager context, use config.home.username
  username = config.home.username or (if length (attrNames users) == 1 then head (attrNames users) else null);
  
  # Get user config
  userConfig = if username != null && users ? ${username} then users.${username} else {};
  
  # Check if this user needs shell injection
  shellInjector = userConfig.shellInjector or "auto";
  userShell = userConfig.shell or "bash";
  effectiveShellInjector =
    if shellInjector == "auto" then
      if userShell != "bash" then "bash" else "disabled"
    else
      shellInjector;
  needsInjection = effectiveShellInjector != "disabled";
  
  # Shell paths
  shellPaths = {
    bash = "${pkgs.bash}/bin/bash";
    zsh = "${pkgs.zsh}/bin/zsh";
    fish = "${pkgs.fish}/bin/fish";
  };
  
  # Create injection script that launches the user's preferred shell
  # Home Manager's own bash integration is off when the trampoline owns these
  # files, so nothing else loads hm-session-vars.sh: home.sessionPath
  # (~/.npm-global/bin, ~/.dotnet/tools) and home.sessionVariables never
  # reach bash. Load it first, before the early returns below, so tool
  # transports (`bash -l -i -c`, `ssh host cmd`) get them too. The file
  # guards itself against being loaded twice.
  hmSessionVars = "${config.home.profileDirectory}/etc/profile.d/hm-session-vars.sh";

  mkInjectionScript = ''
    if [ -f "${hmSessionVars}" ]; then
        . "${hmSessionVars}"
    fi

    # Tool transports can force an interactive-looking shell. Codex, for
    # example, re-enters the login shell with something like `bash -l -i -c`.
    # A real user session has a terminal and no command string.
    if [[ -n "''${BASH_EXECUTION_STRING-}" ]] ||
       [[ -n "''${ZSH_EXECUTION_STRING-}" ]] ||
       [[ ! -t 0 ]] ||
       [[ -n "''${SSH_ORIGINAL_COMMAND-}" ]]; then
        return 0
    fi

    # Codex's SSH transport launches an interactive login shell only to run
    # its payload. Do not hand that shell off to the user's interactive shell;
    # doing so runs prompts, direnv, and other integrations before the probe.
    if [[ -n "''${CODEX_REMOTE_PAYLOAD-}" ]]; then
        return 0
    fi

    # NOTE: Do NOT source zsh system config (/etc/zshenv, /etc/zshrc) here.
    # This script runs in bash; zsh config contains zsh-only syntax (setopt,
    # autoload, ''${(z)...}) that causes bash parse errors. Zsh will source
    # its own system config automatically when exec'd below.

    # Initialize homebrew if on macOS (append to PATH to preserve Nix precedence)
    if [[ "$(uname)" == "Darwin" ]]; then
        if [[ -e /opt/homebrew/bin/brew ]]; then
            OLD_PATH="$PATH"
            eval "$(/opt/homebrew/bin/brew shellenv)"
            export PATH="$OLD_PATH:$HOMEBREW_PREFIX/bin:$HOMEBREW_PREFIX/sbin"
        elif [[ -e /usr/local/bin/brew ]]; then
            OLD_PATH="$PATH"
            eval "$(/usr/local/bin/brew shellenv)"
            export PATH="$OLD_PATH:$HOMEBREW_PREFIX/bin:$HOMEBREW_PREFIX/sbin"
        fi
    fi
    
    # Shell injector - launches ${userShell}
    NIX_SHELL="${shellPaths.${userShell}}"
    
    # Only exec if not already in target shell and in interactive mode
    if [[ -n "''${PS1-}" && "$SHELL" != "$NIX_SHELL" ]]; then
        # Check parent process to avoid infinite loops
        PARENT_PROCESS=$(ps -p $PPID -o comm= 2>/dev/null || echo "unknown")
        
        # Check if parent is a known terminal application
        case "$PARENT_PROCESS" in
            *wezterm*|*alacritty*|*kitty*|*Terminal*|*iTerm*|*ghostty*)
                IS_TERMINAL_APP=true
                ;;
            *)
                IS_TERMINAL_APP=false
                ;;
        esac
        
        if [[ "$PARENT_PROCESS" != "${userShell}" ]]; then
            # Allow injection from terminal apps or at shell level 1
            if [[ ''${SHLVL} == 1 ]] || [[ "$IS_TERMINAL_APP" == "true" ]]; then
                # Preserve login shell status
                LOGIN_OPTION=""
                if [[ "$0" == "-"* ]] || [[ -o login ]] 2>/dev/null; then
                    LOGIN_OPTION="--login"
                fi
                
                # Set SHELL environment variable and exec
                export SHELL="$NIX_SHELL"
                exec "$NIX_SHELL" $LOGIN_OPTION
            fi
        fi
    fi
  '';
  
in {
  config = mkIf needsInjection {
    home.file = mkMerge [
      # Inject into bash if specified
      (mkIf (effectiveShellInjector == "bash") {
        ".bashrc".text = mkInjectionScript;
        ".bash_profile".text = ''
          # Source bashrc for login shells
          if [ -f ~/.bashrc ]; then
              . ~/.bashrc
          fi
        '';
      })
      # Inject into zsh if specified
      (mkIf (effectiveShellInjector == "zsh") {
        ".zshrc".text = mkInjectionScript;
        ".zprofile".text = ''
          # Source zshrc for login shells
          if [ -f ~/.zshrc ]; then
              . ~/.zshrc
          fi
        '';
      })
    ];
  };
}

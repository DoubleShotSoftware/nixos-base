# Generates the LiteLLM-facing parts of opencode's config from litellm's own
# /model/info catalog, so opencode.json never has to be hand-edited when
# models come and go in litellm.nix:
#   providers.<id>  : every chat model litellm serves, with context/output caps
#   mcp.servers.<id>: litellm's aggregated /mcp endpoint (all MCP backends in
#                   one URL, one key) instead of per-backend tokens
#
# How it merges: opencode deep-merges BOTH opencode.json and opencode.jsonc
# from ~/.config/opencode. This sync owns opencode.json exclusively; the
# user's hand-edited opencode.jsonc is never touched. If the jsonc also
# declares providers.<id>/mcp.servers.<id>, its values win the merge — keep
# those out of the jsonc or this sync is
# decorative.
#
# Key handling: with litellmModels.key set, sops-nix renders the API key to
# keyFile (mode 0600) as a home-manager secret, and the sync service orders
# itself after sops-nix so the first post-boot run sees it. Without it, drop
# a key into keyFile manually. The generated opencode.json only references the
# key as {file:...}, so it holds no secret and OpenCode reads keyFile itself.
# OpenCode reloads config changes live; the sync never restarts it.
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit
    (lib)
    escapeShellArg
    genAttrs
    makeBinPath
    mkEnableOption
    mkIf
    mkOption
    optionalAttrs
    types
    ;
  cfg = config.personalConfig.linux.opencode;
  lit = cfg.litellmModels;

  userUnits = user: let
    # keyFile is home-relative by default; a leading '/' is honored verbatim
    # so system-rendered sops secrets (/run/secrets/...) work too.
    keyAbsPath =
      if lib.hasPrefix "/" lit.keyFile
      then lit.keyFile
      else "${config.users.users.${user}.home}/${lit.keyFile}";

    syncScript =
      pkgs.writeScript "opencode-litellm-sync"
      /*
      bash
      */
      ''
        #!/usr/bin/env bash
        set -euo pipefail
        umask 077
        export PATH="${makeBinPath [pkgs.curl pkgs.jq pkgs.coreutils pkgs.diffutils]}:$PATH"

        cfgDir="$HOME/.config/opencode"
        outFile="$cfgDir/opencode.json"
        tmp="$cfgDir/.opencode.json.tmp"
        keyFile=${escapeShellArg keyAbsPath}
        includeMcp=${
          if lit.mcp.enable
          then "true"
          else "false"
        }

        # No key on this host yet: skip quietly, the timer retries.
        [ -r "$keyFile" ] && [ -s "$keyFile" ] || exit 0
        mkdir -p "$cfgDir"

        # The key goes to curl on stdin, never argv (printf is a builtin).
        # -f: a down/broken litellm must keep the last good list, not blank it.
        catalog="$(printf 'Authorization: Bearer %s\n' "$(< "$keyFile")" |
          curl -sf --max-time 20 -H @- ${escapeShellArg (lit.url + "/model/info")})" || exit 0

        # Chat models only — opencode can't consume embeddings, and openrouter/*
        # is a passthrough alias, not an enumerable model. Model keys MUST be
        # the litellm model_names verbatim: the key is the model id litellm
        # receives, including any "[Local] " prefix. limit maps litellm's
        # context/output caps so opencode can compact before oversized prompts.
        # Unknown capabilities: assume tools (agents need them), not vision.
        # /mcp aggregates every MCP backend behind one URL and one key.
        printf '%s' "$catalog" | jq \
          --arg id ${escapeShellArg lit.providerId} \
          --arg baseURL ${escapeShellArg (lit.url + "/v1")} \
          --arg mcpURL ${escapeShellArg (lit.url + "/mcp")} \
          --arg keyRef "{file:$keyFile}" \
          --argjson includeMcp "$includeMcp" '
          ([.data[]
            | select(.model_info.mode == "chat" and .model_name != "openrouter/*")
            | {(.model_name): {
                name: .model_name,
                capabilities: {
                  tools: (.model_info.supports_function_calling != false),
                  input: (if .model_info.supports_vision == true then ["text", "image"] else ["text"] end),
                  output: ["text"]
                },
                limit: {
                  context: (.model_info.max_input_tokens // 128000),
                  output: (.model_info.max_output_tokens // .model_info.max_tokens // 16384)
                }
              }
            }]
           | add // {}) as $models
          | {providers: {($id): {
              name: "LiteLLM",
              package: "@opencode/ai/providers/openai-compatible",
              settings: {baseURL: $baseURL, apiKey: $keyRef},
              models: $models
            }}}
          + if $includeMcp
            then {mcp: {servers: {($id): {
              type: "remote",
              url: $mcpURL,
              oauth: false,
              headers: {Authorization: ("Bearer " + $keyRef)}
            }}}}
            else {}
            end' > "$tmp"

        # OpenCode watches its config dir, not necessarily keyFile (e.g.
        # /run/secrets/...). Replacing opencode.json, even with identical
        # content, makes it re-read {file:...} after a key rotation.
        if [ ! -f "$outFile" ] || ! cmp -s "$tmp" "$outFile" || [ "$keyFile" -nt "$outFile" ]; then
          mv "$tmp" "$outFile"
        else
          rm -f "$tmp"
        fi
      '';
  in
    {
      systemd.user.services.opencode-litellm-models = {
        Unit =
          {Description = "Generate opencode LiteLLM provider + MCP config from litellm";}
          # sops ordering only matters when we provision the key ourselves.
          // optionalAttrs (lit.key != null) {After = ["sops-nix.service"];};
        Service = {
          Type = "oneshot";
          ExecStart = "${syncScript}";
        };
      };
      systemd.user.timers.opencode-litellm-models = {
        Unit.Description = "Periodically refresh opencode's LiteLLM model list";
        Timer = {
          OnBootSec = "2min";
          OnUnitActiveSec = lit.interval;
          Persistent = true;
        };
        Install.WantedBy = ["timers.target"];
      };
    }
    // (optionalAttrs (lit.key != null) {
      # Rendered to the same path the sync script reads; survives only as
      # long as the session by default — sops-nix hm renders on login.
      sops.secrets."opencode-litellm-key" =
        {
          sopsFile = lit.key.sopsFile;
          path = keyAbsPath;
          mode = "0600";
        }
        # sops-nix: an empty key means "the whole file".
        // {
          key =
            if lit.key.key == null
            then ""
            else lit.key.key;
        };
    });
in {
  options.personalConfig.linux.opencode.litellmModels = {
    enable = mkEnableOption "litellm model-list + MCP sync into opencode's config";

    url = mkOption {
      type = types.str;
      default = "http://172.25.0.5:4000";
      description = "Base URL of the litellm proxy (no /v1 or /mcp suffix).";
    };

    keyFile = mkOption {
      type = types.str;
      default = ".config/opencode/litellm-key";
      description = ''
        File containing a litellm API key (master key or, preferably, a
        scoped virtual key), relative to the user's home - or an absolute
        path (e.g. a system-rendered /run/secrets/... sops secret owned by
        the user). Provisioned by sops-nix when litellmModels.key is set;
        otherwise place it manually.
      '';
    };

    key = mkOption {
      default = null;
      type = types.nullOr (types.submodule {
        options = {
          sopsFile = mkOption {
            type = types.path;
            description = "SOPS-encrypted file containing the litellm key.";
          };
          key = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "Attribute inside sopsFile holding the key (null: whole file is the key).";
          };
        };
      });
      description = "When set, provision keyFile via sops-nix home-manager secrets.";
    };

    mcp = mkOption {
      type = types.submodule {
        options = {
          enable = mkOption {
            type = types.bool;
            default = true;
            description = "Also register litellm's aggregated /mcp endpoint in opencode.";
          };
        };
      };
      default = {};
      description = "MCP proxy registration.";
    };

    providerId = mkOption {
      type = types.str;
      default = "litellm";
      description = "opencode id under providers.<id> and mcp.servers.<id> in the generated config.";
    };

    interval = mkOption {
      type = types.str;
      default = "1h";
      description = "systemd timer interval between catalog refreshes.";
    };
  };

  config = mkIf (cfg.enable && lit.enable) {
    home-manager.users = genAttrs cfg.users userUnits;
  };
}

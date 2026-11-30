# nixcats/default.nix - Builder module for nixCats-based Neovim
#
# Usage:
#   nixcatsLib = import ./nixcats { inherit nixpkgs nixpkgs-unstable nixCats; };
#   package = nixcatsLib.mkNixCats {
#     system = "x86_64-linux";
#     pkgs = unstablePkgs;      # Pre-configured pkgs with overlay
#     stablePkgs = stablePkgs;  # Stable pkgs for packages needing stability
#     languages = ["dotnet" "rust"];
#     extra = { };             # Additional values exposed as nixCats.extra
#   };
#
{
  nixpkgs,
  nixpkgs-unstable,
  nixCats,
}: let
  # Import language modules
  languageModules = import ./languages {};
in
  # rec: mkNixCatsDevShell digests the mkNixCats editor built right above it.
  rec {
    # Main builder function
    mkNixCats = {
      system,
      pkgs, # Pre-configured pkgs (with overlay applied)
      stablePkgs, # Stable pkgs for packages that need stability
      languages ? ["nix"], # List of language names to enable
      theme ? "tokyonight", # Colorscheme: "tokyonight" or "catppuccin"
      wrapRc ? true, # true = hermetic, false = dev mode (live reload)
      extraCategories ? {}, # Additional category overrides
      extraPlugins ? [], # Additional plugins to include
      extraPackages ? [], # Additional runtime packages
      extra ? {}, # Additional values exposed as nixCats.extra
    }: let
      # Alias outer pkgs — the package function args below shadow `pkgs` with
      # nixCats's builder pkgs (derived from stable nixpkgs input), so we need
      # a distinct name to reach the unstable pkgs we were passed.
      unstablePkgs = pkgs;

      # Custom plugins from overlay (using outer pkgs which has the overlay)
      telescopeTabs = pkgs.customVimPlugins.telescope-tabs;
      codediff = pkgs.customVimPlugins.codediff;
      deltaview = pkgs.customVimPlugins.deltaview;
      gitWorktree = pkgs.customVimPlugins.git-worktree;

      # Convert languages list to category enables
      # e.g., ["dotnet" "rust"] -> { "languages.dotnet" = true; "languages.rust" = true; }
      languageCategories = builtins.listToAttrs (
        map (lang: {
          name = "languages.${lang}";
          value = true;
        })
        languages
      );

      # Build category definitions from language modules
      # Note: The `pkgs` in packageDef is from nixCats, not our overlay.
      # Use outer-scope variables for overlay-specific packages.
      categoryDefinitions = {
        pkgs,
        settings,
        categories,
        extra,
        name,
        mkNvimPlugin,
        ...
      } @ packageDef: {
        # General/shared dependencies
        lspsAndRuntimeDeps =
          {
            general = with pkgs; [
              ripgrep
              fd
              tree-sitter
              fzf
              git
              lazygit
              delta # Required for deltaview
              nodejs # Required for copilot + prettier
              stylua # Lua formatter
              lua-language-server # Lua LSP
              # Config-language baseline — JSON, YAML, TOML are universal
              # enough (CI, package manifests, k8s, terraform-tfvars, dotfiles,
              # editorconfig, lockfiles, ...) that the LSPs and formatters
              # ship in every nixcats build, not gated behind a `languages.*`
              # category.
              vscode-json-languageserver
              yaml-language-server
              taplo # TOML LSP + formatter (single binary)
              prettier # json/jsonc/yaml formatter
              jq # JSON CLI tooling
              just # task runner + `just --fmt` formatter — ft=just files get
              # highlighting from the bundled tree-sitter-just grammar
              # (withAllGrammars); the Nvim 0.12 runtime detects
              # justfile/Justfile/.justfile itself. See plugins/just.lua
              # (runner) and plugins/formatting.lua for the rest of the stack.
              just-lsp # justfile LSP — recipe/param completion, hover, definitions
            ];
          }
          // langConfigs.lspsAndRuntimeDeps;

        # Startup plugins (always loaded)
        startupPlugins =
          {
            general = with pkgs.vimPlugins;
              [
                plenary-nvim
                nvim-web-devicons
                # Colorschemes
                catppuccin-nvim
                tokyonight-nvim
                # Core UI
                lualine-nvim
                noice-nvim
                nui-nvim
                nvim-notify
                # Core editing
                comment-nvim
                nvim-autopairs
                # Treesitter
                nvim-treesitter.withAllGrammars
                nvim-treesitter-textobjects
                nvim-treesitter-context
                # Folding
                promise-async
                nvim-ufo
                # LSP
                nvim-lspconfig
                fidget-nvim
                lspsaga-nvim
                # Completion
                blink-cmp
                # Telescope
                telescope-nvim
                telescope-fzf-native-nvim
                # Git
                gitsigns-nvim
                diffview-nvim
                lazygit-nvim
                # File explorer
                neo-tree-nvim
                # Which-key
                which-key-nvim
                # Trouble
                trouble-nvim
                # Flash (navigation)
                flash-nvim
                # Indent guides
                indent-blankline-nvim
                # Misc
                todo-comments-nvim
                mini-nvim
                snacks-nvim
                # JSON/YAML schemas (used by jsonls + yamlls — see plugins/lsp.lua)
                SchemaStore-nvim
                # Tab bar
                tabby-nvim
                # Markdown preview
                render-markdown-nvim
                # Formatting
                conform-nvim
                # Navigation
                hardtime-nvim
                precognition-nvim
              ]
              ++ [
                telescopeTabs # Custom plugin from overlay (outer scope)
                codediff # VSCode-style diff viewer
                deltaview # Inline diff viewer using delta
                gitWorktree # Git worktree management
              ]
              ++ extraPlugins;
          }
          // langConfigs.startupPlugins;

        # Optional plugins (loaded on demand)
        optionalPlugins =
          {
            debug = with pkgs.vimPlugins; [
              nvim-dap
              nvim-dap-ui
              nvim-dap-virtual-text
            ];
          }
          // langConfigs.optionalPlugins;

        # Environment variables
        environmentVariables =
          {
            general = {};
          }
          // langConfigs.environmentVariables;

        # Extra wrapper args
        extraWrapperArgs = {
          general = [];
        };

        # Shared libraries (for plugins with native deps)
        sharedLibraries = {
          general = [];
        };

        # Extra Python packages
        extraPython3Packages = {
          general = _: [];
        };

        # Extra Lua packages
        extraLuaPackages = {
          general = [];
        };
      };

      # Get language configs (used by both categoryDefinitions and packageDefinitions)
      langConfigs = languageModules.getLanguageConfigs {
        inherit pkgs stablePkgs languages;
      };

      # Package definition
      packageDefinitions = {
        nixcats-ide = {
          pkgs,
          mkNvimPlugin,
          ...
        }: {
          settings = {
            inherit wrapRc;
            configDirName = "nixcats";
            aliases = ["e" "nvim" "vim" "vi"];
            # Use neovim from unstable (0.12) rather than nixCats's default pkgs
            # (which is derived from the stable nixpkgs input = 25.11 = 0.11.x)
            neovim-unwrapped = unstablePkgs.neovim-unwrapped;
            # For wrapRc = false, use this path for lua config
            unwrappedCfgPath = ./lua;
          };
          categories =
            {
              general = true;
              debug = builtins.elem "debug" (builtins.attrNames extraCategories) || false;
            }
            // languageCategories // extraCategories;
          extra =
            {
              # Pass extra data to Lua via nixCats()
              enabledLanguages = languages;
              theme = theme;
            }
            // langConfigs.extra // extra;
        };
      };

      # Default package name
      defaultPackageName = "nixcats-ide";
    in
      nixCats.utils.baseBuilder ./lua {
        inherit nixpkgs system;
        extra_pkg_config = {
          allowUnfree = true;
        };
      }
      categoryDefinitions
      packageDefinitions
      defaultPackageName;

    # Development shell digesting the same language modules as the editor: the
    # nixcats package itself, plus the selected languages' LSPs/CLIs on the
    # shell PATH (the editor keeps its own copy inside its wrapper), with the
    # languages' wrapper env vars exported so bare tool invocations
    # (`dotnet build`, `sqlfluff`, ...) behave like they do in the editor.
    #
    # Usage:
    #   nixcatsLib.mkNixCatsDevShell {
    #     system = "x86_64-linux";
    #     pkgs = unstablePkgs;        # overlay-applied set, same as for mkNixCats
    #     stablePkgs = stablePkgs;
    #     languages = [ "dotnet" "typescript" "postgres" ];
    #   }
    mkNixCatsDevShell = {
      system,
      pkgs,
      stablePkgs,
      languages ? ["nix"],
      theme ? "tokyonight",
      extraPackages ? [],
      shellHook ? "",
    }: let
      editor = mkNixCats {
        inherit system pkgs stablePkgs languages theme;
      };
      langConfigs = languageModules.getLanguageConfigs {
        inherit pkgs stablePkgs languages;
      };
      # Language modules may hand nixCats `{ value = drv; pre = true; }`
      # prepend-items (see languages/dotnet.nix and the nixCats wrapper docs);
      # mkShell only accepts plain derivations, so unwrap them here.
      unwrapDep = el:
        if builtins.isAttrs el && el ? value
        then el.value
        else el;
      languagePackages =
        builtins.map unwrapDep
        (builtins.concatLists (builtins.attrValues langConfigs.lspsAndRuntimeDeps));
      languageEnv = builtins.foldl' (acc: e: acc // e) {} (builtins.attrValues langConfigs.environmentVariables);
    in
      pkgs.mkShell (languageEnv
        // {
          packages =
            [
              editor
              pkgs.git
              pkgs.ripgrep
              pkgs.fd
              pkgs.jq
              pkgs.just
            ]
            ++ languagePackages
            ++ extraPackages;
          shellHook = ''
            echo "nixcats dev shell — languages: ${builtins.concatStringsSep " " languages}"
            echo "editor on PATH as: nixcats-ide, e, nvim, vim, vi"
            ${shellHook}
          '';
        });
  }

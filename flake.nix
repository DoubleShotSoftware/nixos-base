{
  description = "Platform Craft Common Nix Config.";
  inputs = {
    nixgl.url = "github:nix-community/nixGL";
    nixpkgs.url = "nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nur.url = "github:nix-community/NUR";
    sops-nix.url = "github:Mic92/sops-nix";
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";
    deploy-rs.url = "github:serokell/deploy-rs";
    darwin = {
      url = "github:LnL7/nix-darwin?ref=nix-darwin-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-darwin = {
      url = "github:LnL7/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixCats = {
      url = "github:BirdeeHub/nixCats-nvim";
    };
    easy-kotlin = {
      url = "git+ssh://git@gitea.infra.lan.animus.design/platformcraft/easy-kotlin";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-unstable.follows = "nixpkgs-unstable";
    };
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    nix-index-database = {
      url = "github:Mic92/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-generators = {
      url = "github:nix-community/nixos-generators";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  outputs = {
    self,
    nixpkgs,
    nixpkgs-unstable,
    nixos-hardware,
    home-manager,
    nur,
    sops-nix,
    nix-darwin,
    nixCats,
    easy-kotlin,
    flake-parts,
    nixgl,
    nix-index-database,
    nixos-generators,
    ...
  }: let
    system = builtins.readFile ./system.ignore;
    hostPlatform = nixpkgs.lib.mkDefault system;
    forAllSystems = nixpkgs.lib.genAttrs [
      "aarch64-linux"
      "i686-linux"
      "x86_64-linux"
      "aarch64-darwin"
      "x86_64-darwin"
    ];

    # Define Linux-only systems for nixos-generators
    linuxSystems = [
      "aarch64-linux"
      "i686-linux"
      "x86_64-linux"
    ];

    # Import custom packages
    customPackages = import ./packages;

    # Import nixcats builder
    nixcatsLib = import ./nixcats {
      inherit nixpkgs nixpkgs-unstable nixCats;
    };

    # nixcats language catalog (see nixcats/languages/default.nix for the
    # modules; "json" has no module because JSON tooling is baseline and
    # ships in every build, kept here so nixcats-json stays a valid output).
    allLanguages = [
      "nix"
      "dotnet"
      "rust"
      "python"
      "typescript"
      "json"
      "sql"
      "postgres"
      "terraform"
      "aws"
      "kotlin"
    ];

    # Per-system package plumbing shared by packages, devShells and lib:
    # unstablePkgs is the editor/language toolchain set (nixpkgs-unstable with
    # the repo overlay applied: dotnetSDK, customVimPlugins, easy-kotlin, ...)
    # and stablePkgs backs anything that needs release stability.
    nixcatsPkgsFor = system: {
      unstablePkgs = import nixpkgs-unstable {
        inherit system;
        config = {
          allowUnfree = true;
          permittedInsecurePackages = [
            "dotnet-sdk-6.0.428"
            "dotnet-sdk-7.0.410"
          ];
        };
        overlays = [self.overlays.default];
      };
      stablePkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
    };
  in {
    formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.alejandra);

    # No `nixConfig` here on purpose: the private binary cache
    # (cache.infra.lan.animus.design) is only reachable from the infra LAN and
    # needs an access token, so flake consumers that cannot reach it would get
    # approval prompts and failed substitute attempts. Hosts that can reach it
    # opt in via `personalConfig.system.privateCache = true` (components/general/base.nix).

    nixosModules = {
      Models = import ./models;
      Common = {pkgs, ...}: {
        imports = [
          ./models
          ./components/general
        ];
        nixpkgs.overlays = [self.overlays.default];
      };
      Linux = import ./components/linux;
      MacOs = import ./components/macos;
      HomeManager = {
        config,
        lib,
        pkgs,
        ...
      }: {
        imports = [
          ./home-manager/nixos-module.nix
        ];
        _module.args.nix-index-database = nix-index-database;
      };
      Languages = import ./components/languages/nixos.nix;
      CommonWithOverlay = {pkgs, ...}: {
        imports = [self.nixosModules.Common];
        nixpkgs.overlays = [self.overlays.default];
      };
    };

    homeManagerModules = {
      default = import ./home-manager;
      languages = import ./components/languages/home-manager.nix;
      withOverlay = {pkgs, ...}: {
        imports = [self.homeManagerModules.default];
        nixpkgs.overlays = [self.overlays.default];
      };
    };

    packages = forAllSystems (
      system: let
        # Unstable pkgs with overlay applied (single source of truth for config)
        inherit (nixcatsPkgsFor system) unstablePkgs stablePkgs;

        # Use dotnetSDK and customVimPlugins from overlay
        dotnetSDK = unstablePkgs.dotnetSDK;
        customVimPlugins = unstablePkgs.customVimPlugins;

        # Use standard nixpkgs for custom packages (without overlay to avoid recursion)
        pkgs = stablePkgs;

        pkgsForNixcats = unstablePkgs;

        # nixCats packages - pass pre-configured pkgs
        nixcatsPackages =
          {
            nixcats = nixcatsLib.mkNixCats {
              inherit system stablePkgs;
              pkgs = pkgsForNixcats;
              languages = ["nix"];
            };
            nixcats-full = nixcatsLib.mkNixCats {
              inherit system stablePkgs;
              pkgs = pkgsForNixcats;
              languages = allLanguages;
            };
            nixcats-dev = nixcatsLib.mkNixCats {
              inherit system stablePkgs;
              pkgs = pkgsForNixcats;
              languages = ["nix"];
              wrapRc = false;
            };
          }
          // builtins.listToAttrs (map (v: {
              name = "nixcats-${v}";
              value = nixcatsLib.mkNixCats {
                inherit system stablePkgs;
                pkgs = pkgsForNixcats;
                languages = ["nix" v];
                wrapRc = false;
              };
            })
            allLanguages);

        # Base packages available on all systems
        basePackages =
          nixcatsPackages // (customPackages {inherit pkgs dotnetSDK;});
      in
        basePackages
    );

    # `nix develop` shell digesting nixcats: the editor package plus the
    # selected languages' LSPs/CLIs on the PATH (nixcatsLib.mkNixCatsDevShell).
    #
    # The language list defaults to Nix; override it without editing the
    # flake (builtins.getEnv reads the environment, so pass --impure — with
    # pure evaluation Nix scrubs it):
    #   NIXCATS_LANGUAGES="dotnet typescript postgres" nix develop --impure
    # A changed value simply re-evaluates; unknown names are inert, empty
    # categories. For a programmatic override from a consumer flake use
    # `inputs.nixos-base.lib.mkNixCatsDevShell` below.
    devShells = forAllSystems (
      system: let
        inherit (nixcatsPkgsFor system) unstablePkgs stablePkgs;
        shell = languages:
          nixcatsLib.mkNixCatsDevShell {
            inherit system stablePkgs languages;
            pkgs = unstablePkgs;
          };
        envLanguages = let
          raw = builtins.getEnv "NIXCATS_LANGUAGES";
          # builtins.split yields the non-matching text as strings interleaved
          # with match groups (lists); keep only the non-empty strings.
          split = builtins.filter (l: builtins.isString l && l != "") (builtins.split "[[:space:],]+" raw);
        in
          if raw == ""
          then []
          else split;
      in {
        default = shell (
          if envLanguages == []
          then ["nix"]
          else envLanguages
        );
      }
    );

    checks = forAllSystems (
      system: let
        pair = import ./packages/easy-dotnet-pair.nix;
        pkgs = import nixpkgs {
          inherit system;
          config.allowUnfree = true;
        };
      in {
        # Fails on easy-dotnet drift: the plugin commit and the EasyDotnet server
        # must be bumped together (protocol-coupled). See packages/easy-dotnet-pair.nix.
        easy-dotnet-pair = pkgs.runCommand "easy-dotnet-pair-check" {} ''
          if ${
            if pair.isCurrentPairRegistered
            then "true"
            else "false"
          }; then
            echo "ok: easy-dotnet plugin ${pair.pluginRev} <-> server ${pair.serverVersion} is a registered pair"
          else
            echo "FAIL: easy-dotnet plugin ${pair.pluginRev} <-> server ${pair.serverVersion} is NOT a registered pair (packages/easy-dotnet-pair.nix)" >&2
            exit 1
          fi
          touch $out
        '';
      }
    );

    overlays = {
      default = final: prev: let
        unstable = import nixpkgs-unstable {
          system = prev.stdenv.hostPlatform.system;
          config = {
            allowUnfree = prev.config.allowUnfree or false;
            permittedInsecurePackages =
              (prev.config.permittedInsecurePackages or [])
              ++ [
                "dotnet-sdk-6.0.428"
                "dotnet-sdk-7.0.410"
              ];
          };
        };
        # Centralized dotnet SDK configuration
        dotnetSDK = unstable.dotnetCorePackages.combinePackages ([
            unstable.dotnet-sdk_6
            unstable.dotnet-sdk_7
          ]
          ++ (with unstable.dotnetCorePackages; [
            sdk_8_0-bin
            sdk_9_0-bin
            runtime_10_0-bin
            sdk_10_0-bin
            runtime_11_0-bin
            sdk_11_0-bin
          ]));
        # easy-kotlin flake packages: vim plugin + bundled kotlin-lsp
        easyKotlinPkgs = easy-kotlin.packages.${prev.stdenv.hostPlatform.system};
      in
        {
          inherit unstable dotnetSDK;
          # easy-kotlin owns the kotlin-lsp packaging; this override replaces
          # nixpkgs' kotlin-lsp so language modules can use `pkgs.kotlin-lsp`.
          kotlin-lsp = easyKotlinPkgs.kotlinLsp;
          easy-kotlin = easyKotlinPkgs.vimPlugin;
          easy-kotlin-sidecar = easyKotlinPkgs.easyKotlinSidecar;
          # squawk 2.74.0: nixpkgs (stable *and* unstable as of this pin) is
          # still on 2.70.0, which predates `squawk format` — the SQL
          # formatter we use in place of pg_format/pgformatter (Perl-free;
          # see nixcats/languages/{sql,postgres}.nix). Retire this override
          # once the pinned nixpkgs carries squawk >= 2.73.
          #
          # 2.74.0 declares MSRV rustc 1.100 and our pinned toolchain is one
          # patch short; --ignore-rust-version compiles cleanly (verified).
          # doCheck off: the workspace test suite is irrelevant to the
          # formatter use-case and trips MSRV harder than the binary.
          squawk = prev.squawk.overrideAttrs (finalSq: prevSq: {
            version = "2.74.0";
            # prev (not the hook's final — that is the derivation's own
            # finalAttrs here, without top-level fetchers) is the package set.
            src = prev.fetchFromGitHub {
              owner = "sbdchd";
              repo = "squawk";
              tag = "v${finalSq.version}";
              hash = "sha256-8d6xhD5xiAjLetucn0ha2FzhozdAqzV29qi8vvYQJXc=";
            };
            cargoHash = "sha256-8vu4i8M9ZNDxQ9scwRZehR8Z9BLwaEUtenXrrmXahoE=";
            cargoBuildFlags = ["-p" "squawk" "--ignore-rust-version"];
            doCheck = false;
          });
          # Custom vim plugins shared into nixcats
          customVimPlugins = import ./packages/vimPlugins {pkgs = unstable;};

          # Dynamic nixcats builder - builds slim editor with only specified languages
          # Usage: pkgs.mkNixCatsIDE { languages = ["dotnet" "typescript"]; }
          mkNixCatsIDE = {
            languages ? [],
            theme ? "catppuccin",
            wrapRc ? true,
            extraCategories ? {},
            extraPlugins ? [],
            extraPackages ? [],
          }: let
            # Keep NixCats on the unstable Neovim base, but merge in the
            # repo's custom package set so language modules can see
            # kotlin-lsp and the other overlay-defined helpers.
            pkgsForNixcats =
              unstable
              // {
                # NixCats expects this attrset for shared plugin inputs.
                customVimPlugins = import ./packages/vimPlugins {pkgs = unstable;};
                # Language modules (e.g. nixcats/languages/dotnet.nix) read
                # `pkgs.dotnetSDK` directly; surface it here since `unstable`
                # is imported without the overlay applied.
                inherit dotnetSDK;
                # Mirror the main overlay's `pkgs.unstable` handle so language
                # modules (e.g. nixcats/languages/kotlin.nix) can keep using
                # `pkgs.unstable.X` for explicit unstable pins.
                inherit unstable;
                # easy-kotlin flake provides its own vim plugin and kotlin-lsp.
                kotlin-lsp = easyKotlinPkgs.kotlinLsp;
                easy-kotlin = easyKotlinPkgs.vimPlugin;
                easy-kotlin-sidecar = easyKotlinPkgs.easyKotlinSidecar;
              }
              // (customPackages {
                pkgs = final;
                inherit dotnetSDK;
              });
          in
            nixcatsLib.mkNixCats {
              system = prev.stdenv.hostPlatform.system;
              pkgs = pkgsForNixcats;
              stablePkgs = prev;
              languages = ["nix"] ++ languages; # always include nix
              inherit theme wrapRc extraCategories extraPlugins extraPackages;
            };
        }
        // (customPackages {
          pkgs = final;
          inherit dotnetSDK;
        });
    };

    homeConfigurations = forAllSystems (
      system: let
        homePackages = import ./home-manager/package.nix {
          inherit
            nixpkgs
            nixpkgs-unstable
            home-manager
            sops-nix
            nix-index-database
            nixgl
            system
            ;
        };
      in {
        sobrien = homePackages.sobrien;
      }
    );

    # Export nixcats lib for per-project use
    lib = {
      # Low-level editor builder; caller supplies the overlay-applied pkgs
      # (see the `packages` output for the canonical wiring):
      #   nixos-base.lib.mkNixCats { inherit system pkgs stablePkgs; languages = [ "dotnet" ]; }
      inherit (nixcatsLib) mkNixCats;
      # Self-contained dev shell (nixcats editor + the selected languages'
      # LSPs/CLIs on the PATH), wiring the pkgs plumbing internally:
      #   nixos-base.lib.mkNixCatsDevShell {
      #     system = "x86_64-linux";
      #     languages = [ "dotnet" "typescript" "postgres" ];
      #   }
      mkNixCatsDevShell = {
        system,
        languages ? ["nix"],
        extraPackages ? [],
        shellHook ? "",
      }: let
        inherit (nixcatsPkgsFor system) unstablePkgs stablePkgs;
      in
        nixcatsLib.mkNixCatsDevShell {
          inherit system stablePkgs languages extraPackages shellHook;
          pkgs = unstablePkgs;
        };
      # Language categories accepted by `languages = [ ... ]` above.
      nixcatsLanguages = allLanguages;
    };
  };
}

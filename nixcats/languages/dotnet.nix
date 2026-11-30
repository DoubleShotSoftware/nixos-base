# nixcats/languages/dotnet.nix - .NET/C# language support
# Uses pkgs.dotnetSDK from flake overlay
# easy-dotnet handles LSP (built-in roslyn), test runner, debugger, build
# easy-dotnet-server (dotnet-easydotnet) installed via dotnet tool, managed by systemd timer
{ pkgs, ... }:
{
  lspsAndRuntimeDeps = [
    # Prepend (not append) the two PATH-resolved pieces of the roslyn chain so the
    # editor wins over the login session: nixCats otherwise --suffix's these onto
    # PATH, and a stale session `dotnet` (host deployed from a branch whose combined
    # dotnetSDK predates 11.0) would shadow the editor's SDK. The dotnet muxer
    # resolves its root from its own store path and ignores DOTNET_ROOT, so a stale
    # front-of-PATH dotnet hides SDK/runtime 11 from easy-dotnet's healthcheck, its
    # roslyn auto-install, and every `dotnet` RPC. Same story for
    # dotnet-easydotnet: the pinned server must beat ~/.dotnet/tools.
    { value = pkgs.dotnetSDK; pre = true; }        # Combined SDKs incl. 11.0 (flake overlay)
    { value = pkgs.easy-dotnet-tool; pre = true; } # Pinned dotnet-easydotnet RPC server (matches plugin)
  ] ++ (with pkgs; [
    csharpier
    netcoredbg             # Fallback, easy-dotnet bundles its own
    dotnet-outdated
    dotnetPackages.Nuget
    dotnet-ef
  ]);

  startupPlugins = [
    pkgs.customVimPlugins.easy-dotnet    # LSP, test runner, debugger, build
  ];

  optionalPlugins = with pkgs.vimPlugins; [
    nvim-dap
    nvim-dap-ui
    nvim-dap-virtual-text
  ];

  environmentVariables = {
    DOTNET_ROOT = "${pkgs.dotnetSDK}/share/dotnet";
    DOTNET_HOST_PATH = "${pkgs.dotnetSDK}/bin/dotnet";
    DOTNET_CLI_TELEMETRY_OPTOUT = "1";
  };

  # Pass tool paths to Lua
  extra = {
    csharpierPath = "${pkgs.csharpier}/bin/csharpier";
    # bin dirs of the pinned SDK and dotnet-easydotnet server; dotnet.lua strips
    # them from PATH and prepends them (belt to the nix side's `pre = true`) so
    # they beat any host ~/.dotnet/tools install or stale session dotnet (whose
    # protocol/runtime can drift from what this editor pins).
    easyDotnetServerBin = "${pkgs.easy-dotnet-tool}/bin";
    dotnetSdkBin = "${pkgs.dotnetSDK}/bin";
  };
}

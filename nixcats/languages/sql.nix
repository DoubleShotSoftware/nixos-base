# nixcats/languages/sql.nix - SQL language support
#
#   LSP    sqls (generic multi-driver; yields the sql filetype to
#          postgres-language-server when the postgres category is enabled)
#   Format squawk (squawk format, Postgres grammar — same tool the postgres
#          category lints with; see plugins/formatting.lua)
{
  pkgs,
  stablePkgs,
  ...
}: {
  lspsAndRuntimeDeps = with pkgs; [
    sqls
    squawk
  ];

  startupPlugins = [];

  optionalPlugins = [];

  environmentVariables = {};
}

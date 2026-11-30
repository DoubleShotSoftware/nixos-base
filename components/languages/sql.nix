# SQL language configuration function
{
  pkgs,
  username,
  lib,
  settings ? {},
}: {
  packages = with pkgs; [
    postgresql
    squawk # SQL formatter + Postgres linter (replaces Perl-based pgformatter)
  ];
  sessionVariables = {};
  shellPlugins = {
    zsh = []; # No specific zsh plugins for SQL
    fish = []; # No specific fish plugins for SQL
    bash = []; # No specific bash plugins for SQL
  };
  shellInitExtra = {
    zsh = "";
    fish = "";
    bash = "";
  };
  permittedInsecurePackages = [];
}

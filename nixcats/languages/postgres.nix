# nixcats/languages/postgres.nix - PostgreSQL language support
#
# Tooling split (all wired through the shared plugin configs, gated on the
# languages.postgres category):
#   LSP    postgres-language-server (packaged as postgres-lsp) — schema-aware
#          completion/hover/diagnostics against a live server. It resolves the
#          connection from the standard PG* env vars inherited from the shell
#          nvim was launched from, or from a per-project
#          postgres-language-server.jsonc (see plugins/lsp.lua).
#   Lint   sqlfluff (style/ANSI, dialect forced to postgres by
#          lua/lua/languages/postgres.lua) and squawk (migration-safety
#          checks) run through nvim-lint.
#   Format squawk (squawk format) through conform (see plugins/formatting.lua)
#          — same binary as the lint above; it replaced Perl-based
#          pg_format/pgformatter to keep perl out of the editor closure.
{pkgs, ...}: {
  lspsAndRuntimeDeps = with pkgs; [
    # binary: postgres-language-server (the package was renamed; the old
    # postgres-lsp alias still resolves, so prefer the new name — and note
    # the `or` default only works on explicit attribute selection)
    (pkgs.postgres-language-server or pkgs.postgres-lsp)
    sqlfluff
    squawk # migration-safety lint + SQL formatter (conform: ft=sql)
    pgcli # completion-enabled REPL for :terminal poking
    postgresql # psql / pg_dump for ad-hoc schema checks
  ];

  startupPlugins = with pkgs.vimPlugins; [
    nvim-lint # runs sqlfluff + squawk (configured in languages/postgres.lua)
  ];

  optionalPlugins = [];

  environmentVariables = {};
}

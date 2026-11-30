-- nixcats/lua/lua/languages/postgres.lua
-- Postgres extras beyond the LSP wiring in plugins/lsp.lua: nvim-lint with
-- sqlfluff (style/ANSI lint) and squawk (migration-safety checks).
--
-- postgres_lsp itself needs nothing here — it inherits the PG* connection
-- env vars from the shell nvim was started in (or reads a project-local
-- postgres-language-server.jsonc).

local nixCats = require('nixCats')

if not nixCats.cats['languages.postgres'] then
  return
end

local ok_lint, lint = pcall(require, 'lint')
if not ok_lint then
  vim.notify('nvim-lint not found (languages.postgres expects it)', vim.log.levels.WARN)
  return
end

-- nvim-lint's bundled sqlfluff linter passes no dialect, and sqlfluff refuses
-- to run without one. Force postgres here (this module only loads when the
-- postgres category is on); a project .sqlfluff file is still honoured for
-- everything except the dialect, which the CLI flag wins anyway.
table.insert(lint.linters.sqlfluff.args, '--dialect=postgres')

lint.linters_by_ft = {
  -- sqlfluff lints the buffer over stdin; squawk reads the file from disk
  -- (both linters ship with nvim-lint).
  sql = { 'sqlfluff', 'squawk' },
}

-- nvim-lint deliberately ships no autocmds; lint sql buffers on open and
-- after writes (squawk's file-based lint is only accurate post-write).
local group = vim.api.nvim_create_augroup('PostgresLint', { clear = true })
vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufWritePost' }, {
  group = group,
  pattern = '*',
  callback = function(ev)
    if vim.bo[ev.buf].filetype == 'sql' then
      lint.try_lint()
    end
  end,
})

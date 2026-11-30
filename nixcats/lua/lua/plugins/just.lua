-- nixcats/lua/plugins/just.lua
-- justfile runner — baseline tier (the `just` CLI ships in every build via
-- lspsAndRuntimeDeps.general; highlighting and ft detection are native, and
-- plugins/lsp.lua wires just-lsp). This adds recipe *running*:
--
--   <leader>r   pick a recipe from `just --list --unsorted` (telescope)
--   <leader>rr  run the previously picked recipe, or `default` if none yet
--
-- Recipes run in a terminal split so interactive recipes, long output, and
-- `just` errors all land somewhere readable — and it runs the `just` from
-- inside the editor wrapper, not whatever the calling shell has.

-- Nvim 0.12's vim.fn.executable is a one-arg native implementation.
if vim.fn.executable('just') == 0 then
  return
end

local M = {}
local last_recipe

-- Parse `just --list --unsorted` ("    recipe    # optional comment" lines
-- under an "Available recipes:" header). Returns {} when there is no
-- justfile (just exits non-zero) or nothing matches.
local function list_recipes()
  local out = vim.fn.systemlist({ 'just', '--list', '--unsorted' })
  if vim.v.shell_error ~= 0 then
    return {}
  end
  local recipes = {}
  for _, line in ipairs(out) do
    local name, rest = line:match('^%s+([%w_%-%.]+)%s*(.*)$')
    if name then
      local desc = rest and rest:match('^#%s*(.*)$')
      table.insert(recipes, { name = name, desc = (desc ~= nil and desc ~= '') and desc or nil })
    end
  end
  return recipes
end

function M.run(recipe)
  last_recipe = recipe
  vim.cmd('botright split | resize 12 | terminal just ' .. vim.fn.shellescape(recipe))
end

local function pick()
  local recipes = list_recipes()
  if #recipes == 0 then
    vim.notify('just: no recipes found (no justfile in this tree?)', vim.log.levels.WARN)
    return
  end
  local pickers = require('telescope.pickers')
  local finders = require('telescope.finders')
  local conf = require('telescope.config').values
  local actions = require('telescope.actions')
  local action_state = require('telescope.actions.state')
  pickers.new({}, {
    prompt_title = 'Just recipes',
    finder = finders.new_table({
      results = recipes,
      entry_maker = function(r)
        return {
          value = r.name,
          display = r.name .. (r.desc and ('  —  ' .. r.desc) or ''),
          ordinal = r.name .. ' ' .. (r.desc or ''),
        }
      end,
    }),
    sorter = conf.generic_sorter({}),
    attach_mappings = function(prompt_bufnr)
      actions.select_default:replace(function()
        local sel = action_state.get_selected_entry(prompt_bufnr)
        actions.close(prompt_bufnr)
        if sel then
          M.run(sel.value)
        end
      end)
      return true
    end,
  }):find()
end

vim.keymap.set('n', '<leader>r', pick, { desc = 'Run just recipe' })
vim.keymap.set('n', '<leader>rr', function()
  M.run(last_recipe or 'default')
end, { desc = 'Re-run last just recipe' })

return M

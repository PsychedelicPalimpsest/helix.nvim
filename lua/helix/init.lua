local state_mod = require("helix.state")
local render_mod = require("helix.render")
local keymaps_mod = require("helix.keymaps")
local movement_mod = require("helix.movement")
local select_mod = require("helix.select")
local operators_mod = require("helix.operators")
local search_mod = require("helix.search")
local textobjects_mod = require("helix.textobjects")
local insert_mod = require("helix.insert")
local modes_mod = require("helix.modes")

local M = {
  config = {
    default_yank_register = '"',
    auto_enable = true,
    highlights = {},
  },
  state = state_mod,
  render = render_mod,
  keymaps = keymaps_mod,
  movement = movement_mod,
  select = select_mod,
  operators = operators_mod,
  search = search_mod,
  textobjects = textobjects_mod,
  insert = insert_mod,
  modes = modes_mod,
}

local enabled_buffers = {}
local commands_defined = false

local function define_commands()
  if commands_defined then return end
  commands_defined = true
  vim.api.nvim_create_user_command("HelixEnable", function() M.enable() end, { desc = "Enable Helix mode" })
  vim.api.nvim_create_user_command("HelixDisable", function() M.disable() end, { desc = "Disable Helix mode" })
  vim.api.nvim_create_user_command("HelixToggle", function() M.toggle() end, { desc = "Toggle Helix mode" })
end

function M.enable(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return end

  local buftype = vim.bo[bufnr].buftype
  if buftype == "nofile" or buftype == "terminal" or buftype == "prompt" or buftype == "quickfix" then
    return
  end

  enabled_buffers[bufnr] = true
  keymaps_mod.setup_buffer(bufnr)
  render_mod.setup_highlights(M.config.highlights)

  -- Initialize state and render
  state_mod.get_state(bufnr)
  render_mod.render(bufnr)

  -- Helix always writes a document that ends with a newline; keep the buffer
  -- representation canonical so Neovim writes the same bytes.
  if not vim.b[bufnr].helix_write_normalize then
    vim.b[bufnr].helix_write_normalize = true
    vim.api.nvim_create_autocmd("BufWritePre", {
      group = "HelixPlugin",
      buffer = bufnr,
      callback = function(args) state_mod.normalize_eol(args.buf) end,
    })
  end
end

function M.disable(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  enabled_buffers[bufnr] = nil
  keymaps_mod.teardown_buffer(bufnr)
  pcall(vim.api.nvim_clear_autocmds, { group = "HelixPlugin", buffer = bufnr })
  vim.b[bufnr].helix_write_normalize = nil
  state_mod.clear_state(bufnr)
  pcall(vim.api.nvim_buf_clear_namespace, bufnr, vim.api.nvim_create_namespace("helix_selections"), 0, -1)
end

function M.toggle(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if enabled_buffers[bufnr] then
    M.disable(bufnr)
  else
    M.enable(bufnr)
  end
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})
  render_mod.setup_highlights(M.config.highlights)
  define_commands()

  local group = vim.api.nvim_create_augroup("HelixPlugin", { clear = true })

  if M.config.auto_enable then
    vim.api.nvim_create_autocmd({ "BufEnter", "BufWinEnter" }, {
      group = group,
      callback = function(args)
        M.enable(args.buf)
      end,
    })
    vim.api.nvim_create_autocmd({ "BufWipeout", "BufDelete" }, {
      group = group,
      callback = function(args)
        M.disable(args.buf)
      end,
    })
  end
end

return M

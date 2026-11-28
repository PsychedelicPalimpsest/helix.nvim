-- helix.nvim entry point, sourced automatically by Neovim's plugin loader.
-- Defines :HelixEnable/:HelixDisable/:HelixToggle and, unless disabled via
-- `vim.g.helix_auto_enable = false`, enables Helix mode in normal buffers.
-- A later `require("helix").setup({...})` call (e.g. from a plugin manager's
-- config block) merges its options over these defaults.
if vim.g.loaded_helix then
  return
end
vim.g.loaded_helix = true

local ok, helix = pcall(require, "helix")
if not ok then
  return
end

local auto = vim.g.helix_auto_enable
helix.setup({ auto_enable = not (auto == false or auto == 0) })

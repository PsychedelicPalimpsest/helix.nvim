-- Trace helix.nvim state after each action chunk for debugging fuzz failures.
-- Run with the target file as a command-line argument (matching the fuzzer):
--   TRACE_ACTIONS=$'C\x01rZ\x01cval\x1b' nvim --headless -u NONE -i NONE FILE \
--     -c 'lua require("helix").setup({auto_enable=false})' \
--     -c 'lua require("helix").enable()' \
--     -c "luafile tests/debug_trace.lua"
-- Actions are separated by \x01 and may contain \x1b / \n escapes.
local state = require("helix.state")

local function decode(s)
  return (s:gsub("\\x1b", "\27"):gsub("\\n", "\10"))
end

local function describe()
  local bufnr = vim.api.nvim_get_current_buf()
  local s = state.get_state(bufnr)
  local parts = {}
  for _, r in ipairs(s.ranges) do
    local f, t = state.range_from(r), state.range_to(r)
    table.insert(parts, string.format("[%d,%d->%d,%d]", f.row, f.col, t.row, t.col))
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  return string.format("mode=%s primary=%d ranges=%s buf=%q",
    s.mode, s.primary_index, table.concat(parts, " "), table.concat(lines, "\n"))
end

print("init: " .. describe())
local actions = vim.split(os.getenv("TRACE_ACTIONS") or "", "\1", { plain = true })
for _, raw in ipairs(actions) do
  if #raw > 0 then
    local chunk = decode(raw)
    vim.api.nvim_feedkeys(chunk, "xt", false)
    vim.cmd("redraw")
    print(string.format("after %-10q %s", chunk, describe()))
  end
end

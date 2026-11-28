-- Indentation helpers mirroring helix-core's indent::auto_detect_indent_style
-- and indent::indent_for_newline (fallback path), so new-line indentation in
-- `o` / `O` and linewise `c` matches native Helix.

local M = {}

local MAX_INDENT = 24
-- Helix's default `tab_width` editor setting.
local TAB_WIDTH = 4

-- Detected indent style is cached per buffer because Helix detects it once
-- when the document is opened, not on every new line.
local style_cache = {}

-- Returns nil, { tabs = true } or { width = n }
function M.detect_style(bufnr)
  local line_count = math.min(1000, vim.api.nvim_buf_line_count(bufnr))
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, line_count, false)

  -- Index 0 counts tabs, 1-MAX_INDENT count space increases.
  local histogram = {}
  for i = 0, MAX_INDENT do
    histogram[i] = 0
  end

  local prev_line_is_tabs = false
  local prev_leading = 0

  for _, line in ipairs(lines) do
    -- Blank (all whitespace) lines are ignored entirely.
    if line:find("%S") then
      local first = line:sub(1, 1)
      local is_tabs
      if first == "\t" then
        is_tabs = true
      elseif first == " " then
        is_tabs = false
      else
        prev_line_is_tabs = false
        prev_leading = 0
        is_tabs = nil
      end

      if is_tabs ~= nil then
        local run_char = is_tabs and "\t" or " "
        local leading = 0
        for i = 1, #line do
          if line:sub(i, i) == run_char then
            leading = leading + 1
          else
            break
          end
        end

        if leading <= 256 then
          if (prev_line_is_tabs == is_tabs or prev_leading == 0) and prev_leading < leading then
            if is_tabs then
              histogram[0] = histogram[0] + 1
            else
              local amount = leading - prev_leading
              if amount <= MAX_INDENT then
                histogram[amount] = histogram[amount] + 1
              end
            end
          end
          prev_line_is_tabs = is_tabs
          prev_leading = leading
        end
      end
    end
  end

  -- Tabs are a very strong indicator, so weight them.
  histogram[0] = histogram[0] * 2

  -- Rust's max_by_key keeps the last maximum.
  local indent, indent_freq = 0, -1
  for i = 0, MAX_INDENT do
    if histogram[i] >= indent_freq then
      indent = i
      indent_freq = histogram[i]
    end
  end

  local indent_freq_2 = 0
  for i = 0, MAX_INDENT do
    if i ~= indent and histogram[i] > indent_freq_2 then
      indent_freq_2 = histogram[i]
    end
  end

  if indent_freq >= 1 and (indent_freq_2 / indent_freq) < 0.66 then
    if indent == 0 then
      return { tabs = true }
    end
    return { width = indent }
  end
  return nil
end

function M.get_style(bufnr)
  if style_cache[bufnr] == nil then
    -- Helix falls back to tabs when detection is inconclusive.
    style_cache[bufnr] = M.detect_style(bufnr) or { tabs = true }
  end
  return style_cache[bufnr]
end

function M.clear(bufnr)
  style_cache[bufnr] = nil
end

local function indent_width(style)
  return style.tabs and TAB_WIDTH or style.width
end

local function indent_unit(style)
  return style.tabs and "\t" or string.rep(" ", style.width)
end

-- One indentation level, i.e. Helix's IndentStyle::as_str().
function M.unit(bufnr)
  return indent_unit(M.get_style(bufnr))
end

-- Visual width of one indentation level.
function M.width(bufnr)
  return indent_width(M.get_style(bufnr))
end

function M.tab_width()
  return TAB_WIDTH
end

-- Indentation for a new line inserted next to (0-indexed) line_idx.
function M.indent_for_newline(bufnr, line_idx)
  local lines = vim.api.nvim_buf_get_lines(bufnr, math.max(0, line_idx), line_idx + 1, false)
  local line = lines[1] or ""

  local style = M.get_style(bufnr)
  local width = indent_width(style)

  local len = 0
  for i = 1, #line do
    local c = line:sub(i, i)
    if c == "\t" then
      len = len + (TAB_WIDTH - (len % TAB_WIDTH))
    elseif c == " " then
      len = len + 1
    else
      break
    end
  end

  return indent_unit(style):rep(math.floor(len / width))
end

return M

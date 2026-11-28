local M = {}

-- Categorize character according to Helix CharCategory:
-- Whitespace, Eol, Word, Punctuation, Unknown
M.CATEGORY = {
  WHITESPACE = "whitespace",
  EOL = "eol",
  WORD = "word",
  PUNCTUATION = "punctuation",
  UNKNOWN = "unknown",
}

function M.is_eol(char)
  return char == "\n" or char == "\r"
end

function M.is_whitespace(char)
  if char == " " or char == "\t" or char == "\v" or char == "\f" then
    return true
  end
  local byte = string.byte(char)
  if not byte then return false end
  -- Common unicode spaces
  if char == "\u{00A0}" or char == "\u{2000}" or char == "\u{2001}" or char == "\u{2002}" or
     char == "\u{2003}" or char == "\u{2004}" or char == "\u{2005}" or char == "\u{2006}" or
     char == "\u{2007}" or char == "\u{2008}" or char == "\u{2009}" or char == "\u{200A}" or
     char == "\u{202F}" or char == "\u{205F}" or char == "\u{3000}" or char == "\u{FEFF}" then
    return true
  end
  return false
end

function M.is_word(char)
  if not char or #char == 0 then return false end
  if char == "_" then return true end
  -- Check alphanumeric
  if char:match("^[%w_]$") then
    return true
  end
  -- Non-ASCII word characters (UTF-8 multi-byte)
  local b = string.byte(char)
  if b and b > 127 then
    -- Let punctuation rule take precedence, otherwise consider unicode letter/digit
    if not M.is_punctuation(char) and not M.is_whitespace(char) and not M.is_eol(char) then
      return true
    end
  end
  return false
end

function M.is_punctuation(char)
  if not char or #char == 0 then return false end
  -- ASCII punctuation
  if char:match("^[!\"#$%%&'()*+,-./:;<=>?@[\\%]^_`{|}~]$") and char ~= "_" then
    return true
  end
  -- Common unicode punctuation/brackets
  local unicode_punct = {
    ["“"] = true, ["”"] = true, ["‘"] = true, ["’"] = true,
    ["«"] = true, ["»"] = true, ["「"] = true, ["」"] = true,
    ["（"] = true, ["）"] = true, ["【"] = true, ["】"] = true,
    ["《"] = true, ["》"] = true, ["—"] = true, ["–"] = true,
    ["…"] = true, ["・"] = true, ["、"] = true, ["。"] = true,
    ["；"] = true, ["："] = true, ["？"] = true, ["！"] = true,
  }
  return unicode_punct[char] == true
end

function M.categorize(char)
  if not char or #char == 0 then
    return M.CATEGORY.UNKNOWN
  elseif M.is_eol(char) then
    return M.CATEGORY.EOL
  elseif M.is_whitespace(char) then
    return M.CATEGORY.WHITESPACE
  elseif M.is_word(char) then
    return M.CATEGORY.WORD
  elseif M.is_punctuation(char) then
    return M.CATEGORY.PUNCTUATION
  else
    return M.CATEGORY.WORD
  end
end

-- UTF-8 character length at byte offset
function M.utf8_char_len(byte)
  if not byte then return 1 end
  if byte < 128 then return 1
  elseif byte < 224 then return 2
  elseif byte < 240 then return 3
  else return 4 end
end

-- Get character in line at 0-based byte index
function M.char_at(line, byte_idx)
  if not line or byte_idx >= #line or byte_idx < 0 then
    return nil, 0
  end
  local b = string.byte(line, byte_idx + 1)
  local len = M.utf8_char_len(b)
  return string.sub(line, byte_idx + 1, byte_idx + len), len
end

-- Visual (screen) column of a byte column in a line, expanding tabs the way
-- Helix's visual_offset_from_block does.
function M.visual_col(line, byte_col, tab_width)
  local vis = 0
  local i = 0
  while i < byte_col do
    local ch, len = M.char_at(line, i)
    if not ch or len == 0 then break end
    if ch == "\t" then
      vis = vis + (tab_width - (vis % tab_width))
    else
      vis = vis + 1
    end
    i = i + len
  end
  return vis
end

-- Byte column closest to a visual column, like Helix's
-- char_idx_at_visual_block_offset: a column inside a tab lands on the tab, and
-- a column past the end of the line lands on its end.
function M.col_at_visual(line, target, tab_width)
  local vis = 0
  local i = 0
  while i < #line do
    local ch, len = M.char_at(line, i)
    if not ch or len == 0 then break end
    local w = (ch == "\t") and (tab_width - (vis % tab_width)) or 1
    if w > target - vis then break end
    vis = vis + w
    i = i + len
  end
  return i
end

-- Get previous character in line before 0-based byte index
function M.prev_char_at(line, byte_idx)
  if not line or byte_idx <= 0 then
    return nil, 0
  end
  -- Search backwards for UTF-8 lead byte
  local idx = byte_idx - 1
  while idx > 0 and (string.byte(line, idx + 1) >= 128 and string.byte(line, idx + 1) < 192) do
    idx = idx - 1
  end
  local b = string.byte(line, idx + 1)
  local len = M.utf8_char_len(b)
  return string.sub(line, idx + 1, idx + len), len, idx
end

return M

local H = require("tests.harness")
local char_mod = require("helix.char")
local state_mod = require("helix.state")

H.describe("Character Categorization", function()
  H.it("categorizes ASCII characters correctly", function()
    H.assert_eq(char_mod.categorize("a"), char_mod.CATEGORY.WORD)
    H.assert_eq(char_mod.categorize("Z"), char_mod.CATEGORY.WORD)
    H.assert_eq(char_mod.categorize("0"), char_mod.CATEGORY.WORD)
    H.assert_eq(char_mod.categorize("_"), char_mod.CATEGORY.WORD)

    H.assert_eq(char_mod.categorize(" "), char_mod.CATEGORY.WHITESPACE)
    H.assert_eq(char_mod.categorize("\t"), char_mod.CATEGORY.WHITESPACE)
    H.assert_eq(char_mod.categorize("\n"), char_mod.CATEGORY.EOL)

    H.assert_eq(char_mod.categorize("."), char_mod.CATEGORY.PUNCTUATION)
    H.assert_eq(char_mod.categorize("("), char_mod.CATEGORY.PUNCTUATION)
    H.assert_eq(char_mod.categorize("-"), char_mod.CATEGORY.PUNCTUATION)
    H.assert_eq(char_mod.categorize("\""), char_mod.CATEGORY.PUNCTUATION)
  end)

  H.it("categorizes UTF-8 characters", function()
    H.assert_eq(char_mod.categorize("“"), char_mod.CATEGORY.PUNCTUATION)
    H.assert_eq(char_mod.categorize("」"), char_mod.CATEGORY.PUNCTUATION)
  end)
end)

H.describe("Positions and Continuous Offsets", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "hello", "world", "foo" })

  H.it("compares positions correctly", function()
    H.assert_eq(state_mod.pos_cmp(state_mod.pos_new(0, 0), state_mod.pos_new(0, 1)), -1)
    H.assert_eq(state_mod.pos_cmp(state_mod.pos_new(1, 0), state_mod.pos_new(0, 5)), 1)
    H.assert_eq(state_mod.pos_cmp(state_mod.pos_new(2, 3), state_mod.pos_new(2, 3)), 0)
  end)

  H.it("converts between (row, col) and byte offset", function()
    -- "hello\nworld\nfoo"
    -- "hello" is 5 bytes. Offset 5 is newline, offset 6 is 'w' at (1, 0).
    H.assert_eq(state_mod.pos_to_offset(buf, state_mod.pos_new(0, 0)), 0)
    H.assert_eq(state_mod.pos_to_offset(buf, state_mod.pos_new(0, 5)), 5)
    H.assert_eq(state_mod.pos_to_offset(buf, state_mod.pos_new(1, 0)), 6)
    H.assert_eq(state_mod.pos_to_offset(buf, state_mod.pos_new(1, 5)), 11)
    H.assert_eq(state_mod.pos_to_offset(buf, state_mod.pos_new(2, 0)), 12)

    H.assert_eq(state_mod.offset_to_pos(buf, 0), state_mod.pos_new(0, 0))
    H.assert_eq(state_mod.offset_to_pos(buf, 6), state_mod.pos_new(1, 0))
    H.assert_eq(state_mod.offset_to_pos(buf, 12), state_mod.pos_new(2, 0))
  end)

  H.it("extracts text ranges accurately", function()
    local text = state_mod.get_text_range(buf, state_mod.pos_new(0, 0), state_mod.pos_new(0, 5))
    H.assert_eq(text, "hello")

    local multiline = state_mod.get_text_range(buf, state_mod.pos_new(0, 3), state_mod.pos_new(1, 2))
    H.assert_eq(multiline, "lo\nwo")
  end)
end)

H.describe("Range & Selection Invariants", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "abcdefgh" })

  H.it("cursor sits on inward grapheme according to direction", function()
    -- Forward range: anchor = (0, 0), head = (0, 3) covers "abc"
    -- The cursor sits on 'c' (index 2)
    local fwd = state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(0, 3))
    H.assert_eq(state_mod.range_cursor(buf, fwd), state_mod.pos_new(0, 2))

    -- Backward range: anchor = (0, 3), head = (0, 0) covers "abc"
    -- The cursor sits on 'a' (index 0)
    local bwd = state_mod.range_new(state_mod.pos_new(0, 3), state_mod.pos_new(0, 0))
    H.assert_eq(state_mod.range_cursor(buf, bwd), state_mod.pos_new(0, 0))

    -- Length-1 selection at index 0: anchor = (0, 0), head = (0, 1)
    -- Cursor sits on index 0
    local p = state_mod.range_point(buf, state_mod.pos_new(0, 0))
    H.assert_eq(state_mod.range_cursor(buf, p), state_mod.pos_new(0, 0))
  end)

  H.it("merges overlapping and adjacent ranges in normalize_selection", function()
    local r1 = state_mod.range_new(state_mod.pos_new(0, 1), state_mod.pos_new(0, 4))
    local r2 = state_mod.range_new(state_mod.pos_new(0, 3), state_mod.pos_new(0, 6))
    local r3 = state_mod.range_new(state_mod.pos_new(0, 7), state_mod.pos_new(0, 8))

    local merged, prim_idx = state_mod.normalize_selection(buf, { r1, r2, r3 }, 2)
    H.assert_eq(#merged, 2)
    -- r1 and r2 merged into [1, 6)
    H.assert_eq(state_mod.range_from(merged[1]), state_mod.pos_new(0, 1))
    H.assert_eq(state_mod.range_to(merged[1]), state_mod.pos_new(0, 6))
    -- r3 is [7, 8)
    H.assert_eq(state_mod.range_from(merged[2]), state_mod.pos_new(0, 7))
    H.assert_eq(state_mod.range_to(merged[2]), state_mod.pos_new(0, 8))
    -- primary was r2, so primary is merged[1]
    H.assert_eq(prim_idx, 1)
  end)

  H.it("put_cursor transitions smoothly across anchor", function()
    local r = state_mod.range_point(buf, state_mod.pos_new(0, 2))
    -- Extend right
    local ext_r = state_mod.range_put_cursor(buf, r, state_mod.pos_new(0, 5), true)
    H.assert_eq(state_mod.range_direction(ext_r), "forward")
    H.assert_eq(ext_r.anchor, state_mod.pos_new(0, 2))
    H.assert_eq(ext_r.head, state_mod.pos_new(0, 6))

    -- Extend left past anchor
    local ext_l = state_mod.range_put_cursor(buf, r, state_mod.pos_new(0, 0), true)
    H.assert_eq(state_mod.range_direction(ext_l), "backward")
    H.assert_eq(ext_l.head, state_mod.pos_new(0, 0))
  end)
end)

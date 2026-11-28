local H = require("tests.harness")
local state_mod = require("helix.state")
local movement_mod = require("helix.movement")
local select_mod = require("helix.select")
local operators_mod = require("helix.operators")

H.describe("Character find motions", function()
  H.it("f and t select from the cursor to the match", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "abcdefgh" })
    local s = state_mod.get_state(buf)

    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 0)) }
    movement_mod.find_char(buf, "forward", true, false, "c", 1)
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(0, 0))
    -- ``f`` includes the match, so the selection ends after it.
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(0, 3))
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(0, 2))

    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 0)) }
    movement_mod.find_char(buf, "forward", false, false, "c", 1)
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(0, 0))
    -- ``t`` stops before the match.
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(0, 2))
  end)

  H.it("F skips the grapheme under the cursor", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "banana" })
    local s = state_mod.get_state(buf)

    -- The cursor is on the second 'a'; F reaches the previous one instead of
    -- matching the cursor's own grapheme.
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 3)) }
    movement_mod.find_char(buf, "backward", true, false, "a", 1)
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(0, 1))
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(0, 4))
  end)
end)

H.describe("Horizontal and Vertical Motions", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "line 1", "line 2", "line 3" })
  local s = state_mod.get_state(buf)

  H.it("h and l move cursor in normal mode with 1-length selection", function()
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 0)) }
    s.primary_index = 1
    s.mode = "normal"

    -- Move right 2
    movement_mod.move_char(buf, "right", 2, false)
    H.assert_eq(s.ranges[1].anchor, state_mod.pos_new(0, 2))
    H.assert_eq(s.ranges[1].head, state_mod.pos_new(0, 3))
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(0, 2))

    -- Move left 1
    movement_mod.move_char(buf, "left", 1, false)
    H.assert_eq(s.ranges[1].anchor, state_mod.pos_new(0, 1))
    H.assert_eq(s.ranges[1].head, state_mod.pos_new(0, 2))
  end)

  H.it("j and k move lines", function()
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 2)) }
    movement_mod.move_line(buf, "down", 1, false)
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(1, 2))

    movement_mod.move_line(buf, "up", 1, false)
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(0, 2))
  end)

  H.it("Select mode extends selections", function()
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 0)) }
    s.mode = "select"
    movement_mod.move_char(buf, "right", 3, true)
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(0, 0))
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(0, 4))
  end)
end)

H.describe("Word Motions (w, b, e, W, B, E)", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "hello world foo-bar_baz" })
  local s = state_mod.get_state(buf)

  H.it("w selects word in normal mode", function()
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 0)) }
    s.mode = "normal"
    movement_mod.move_word(buf, "next_word_start", 1, false, false)

    -- In Helix, w on "hello world" selects "hello " from 0 to 6
    local txt = state_mod.get_text_range(buf, state_mod.range_from(s.ranges[1]), state_mod.range_to(s.ranges[1]))
    H.assert_eq(txt, "hello ")

    -- Pressing w again selects "world "
    movement_mod.move_word(buf, "next_word_start", 1, false, false)
    local txt2 = state_mod.get_text_range(buf, state_mod.range_from(s.ranges[1]), state_mod.range_to(s.ranges[1]))
    H.assert_eq(txt2, "world ")
  end)

  H.it("; collapses selection to 1-width cursor", function()
    select_mod.collapse_selection(buf)
    H.assert_eq(s.ranges[1].anchor, state_mod.pos_new(0, 11))
    H.assert_eq(s.ranges[1].head, state_mod.pos_new(0, 12))
    local txt = state_mod.get_text_range(buf, state_mod.range_from(s.ranges[1]), state_mod.range_to(s.ranges[1]))
    H.assert_eq(txt, " ")
  end)

  H.it("W treats punctuation as part of WORD", function()
    -- On "foo-bar_baz", 'w' stops at '-' but 'W' moves past to the end of WORD
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 12)) }
    movement_mod.move_word(buf, "next_word_start", 1, false, true)
    local txt = state_mod.get_text_range(buf, state_mod.range_from(s.ranges[1]), state_mod.range_to(s.ranges[1]))
    H.assert_eq(txt, "foo-bar_baz")
  end)
end)

H.describe("Find Char Across Buffer (f, t, F, T)", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "first line [target]", "second line [target]" })
  local s = state_mod.get_state(buf)

  H.it("f finds character across lines and repeats with Alt-.", function()
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 0)) }
    s.mode = "normal"
    movement_mod.find_char(buf, "forward", true, false, "[", 1)

    -- Landed on first '['
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(0, 11))

    -- Repeat finds next '[' on second line!
    movement_mod.find_char(buf, s.last_motion.dir, s.last_motion.inclusive, false, s.last_motion.ch, 1)
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(1, 12))
  end)
end)

H.describe("Line Selection (x, X, Alt-x)", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "line 1", "line 2", "line 3" })
  local s = state_mod.get_state(buf)

  H.it("x selects whole line; second x extends to next line", function()
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 2)) }
    movement_mod.extend_line_below(buf, 1)

    -- First line selected: from (0, 0) to (1, 0)
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(0, 0))
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(1, 0))

    -- Second x: extends to (2, 0)
    movement_mod.extend_line_below(buf, 1)
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(0, 0))
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(2, 0))
  end)

  H.it("shrink_to_line_bounds (Alt-x)", function()
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 2), state_mod.pos_new(2, 3)) }
    movement_mod.shrink_to_line_bounds(buf)
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(1, 0))
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(2, 0))
  end)
end)

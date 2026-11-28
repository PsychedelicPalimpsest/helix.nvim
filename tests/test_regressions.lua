-- Regression tests for divergences found with tests/fuzz_test.py against
-- native Helix 25.07.1.
local H = require("tests.harness")
local state_mod = require("helix.state")
local movement_mod = require("helix.movement")
local operators_mod = require("helix.operators")
local textobjects_mod = require("helix.textobjects")
local insert_mod = require("helix.insert")

local function describe_ranges(s)
  local parts = {}
  for _, r in ipairs(s.ranges) do
    local f, t = state_mod.range_from(r), state_mod.range_to(r)
    table.insert(parts, string.format("%d,%d->%d,%d", f.row, f.col, t.row, t.col))
  end
  return table.concat(parts, " ")
end

local function new_buf(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  return buf, state_mod.get_state(buf)
end

H.describe("Fuzz regression fixes", function()
  H.it("append ('a') merges adjacent selections onto one cursor", function()
    local buf, s = new_buf({ "abc", "def", "ghi" })
    -- Two selections covering the first two whole lines, so they touch.
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(1, 0)),
      state_mod.range_new(state_mod.pos_new(1, 0), state_mod.pos_new(2, 0)),
    }
    s.primary_index = 2

    insert_mod.enter_insert(buf, "a")
    H.assert_eq(#s.ranges, 1, "adjacent selections merge before appending")
    H.assert_eq(describe_ranges(s), "2,0->2,0")

    insert_mod.insert_char(buf, "Z")
    insert_mod.exit_insert(buf)
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "abc", "def", "Zghi" })
  end)

  H.it("indent keeps a head at an indented line start before the indent", function()
    local buf, s = new_buf({ "abc", "def", "ghi" })
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(1, 0)),
      state_mod.range_new(state_mod.pos_new(1, 0), state_mod.pos_new(2, 0)),
    }
    s.primary_index = 1

    operators_mod.indent(buf, 1, false)
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "\tabc", "\tdef", "ghi" })
    H.assert_eq(describe_ranges(s), "0,1->1,0 1,1->2,0")
  end)

  H.it("vertical motion keeps the visual column across a tab", function()
    local buf, s = new_buf({ "\tabc def", "0123456789" })
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 1)) }
    s.primary_index = 1

    movement_mod.move_line(buf, "down", 1, false)
    local cur = state_mod.range_cursor(buf, s.ranges[1])
    -- The tab puts the cursor on screen column 4, so it lands on '4'.
    H.assert_eq(cur.row, 1)
    H.assert_eq(cur.col, 4)
  end)

  H.it("open above ('O') opens one line per cursor on the same line", function()
    local buf, s = new_buf({ "abc", "def" })
    s.ranges = {
      state_mod.range_point(buf, state_mod.pos_new(0, 0)),
      state_mod.range_point(buf, state_mod.pos_new(0, 2)),
    }
    s.primary_index = 1

    insert_mod.enter_insert(buf, "O")
    insert_mod.insert_char(buf, "X")
    insert_mod.exit_insert(buf)
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "X", "X", "abc", "def" })
  end)

  H.it("surround add places both selections correctly on one line", function()
    local buf, s = new_buf({ "foo bar baz" })
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 3), state_mod.pos_new(0, 4)),
      state_mod.range_new(state_mod.pos_new(0, 7), state_mod.pos_new(0, 8)),
    }
    s.primary_index = 1

    textobjects_mod.surround_add(buf, "[")
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "foo[ ]bar[ ]baz" })
    -- Each range is shifted only by the pairs inserted before it (2 chars),
    -- exactly like Helix's surround_add.
    H.assert_eq(describe_ranges(s), "0,3->0,6 0,9->0,12")
  end)

  H.it("align (&) pads to the visual column, expanding tabs", function()
    local buf, s = new_buf({ "\tabc def", "0123456789" })
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 1), state_mod.pos_new(0, 2)),
      state_mod.range_new(state_mod.pos_new(1, 6), state_mod.pos_new(1, 7)),
    }
    s.primary_index = 1

    require("helix.select").align_selections(buf)
    -- The tab makes the first cursor column 4, so only two spaces are needed.
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "\t  abc def", "0123456789" })
    -- Both selections are mapped through the change; the second one only moves
    -- in absolute offsets, so its line and column stay put.
    H.assert_eq(describe_ranges(s), "0,3->0,4 1,6->1,7")
  end)

  H.it("align (&) does nothing with multi-line selections", function()
    local buf, s = new_buf({ "abc", "def" })
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(1, 0)),
      state_mod.range_new(state_mod.pos_new(1, 1), state_mod.pos_new(1, 2)),
    }
    s.primary_index = 1

    require("helix.select").align_selections(buf)
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "abc", "def" })
  end)

  H.it("split on newlines (Alt-s) drops the selection direction", function()
    local buf, s = new_buf({ "abcdef" })
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 2), state_mod.pos_new(0, 1)) }
    s.primary_index = 1

    require("helix.select").split_selection_on_newline(buf)
    -- Helix rebuilds the range forward even for a single-line selection.
    H.assert_eq(#s.ranges, 1)
    H.assert_eq(describe_ranges(s), "0,1->0,2")
    H.assert_eq(s.ranges[1].anchor.col, 1)
    H.assert_eq(s.ranges[1].head.col, 2)
  end)

  H.it("split on newlines makes a point range for an empty line", function()
    local buf, s = new_buf({ "abc", "", "def" })
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(2, 0)) }
    s.primary_index = 1

    require("helix.select").split_selection_on_newline(buf)
    H.assert_eq(#s.ranges, 2)
    -- Helix's set_selection widens the empty-line point to cover its newline.
    H.assert_eq(describe_ranges(s), "0,0->0,3 1,0->2,0")
  end)

  H.it("split on newlines keeps a newline-only selection covering it", function()
    local buf, s = new_buf({ "ab", "cd" })
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 2), state_mod.pos_new(1, 0)) }
    s.primary_index = 1

    require("helix.select").split_selection_on_newline(buf)
    H.assert_eq(describe_ranges(s), "0,2->1,0")

    -- Deleting it joins the lines, like Helix (the final newline stays).
    require("helix.operators").delete_selection(buf, true, '"')
    H.assert_eq(state_mod.get_text(buf), "abcd\n")
  end)

  H.it("trim (_) drops all-whitespace selections", function()
    local buf, s = new_buf({ "  abc", "  def" })
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(0, 2)),
      state_mod.range_new(state_mod.pos_new(1, 0), state_mod.pos_new(1, 2)),
    }
    s.primary_index = 2

    require("helix.select").trim_selections(buf)
    -- Helix collapses to the primary cursor when nothing is left to trim.
    H.assert_eq(#s.ranges, 1)
    H.assert_eq(describe_ranges(s), "1,1->1,2")
  end)

  H.it("insert at line start ('I') merges overlapping extended selections", function()
    local buf, s = new_buf({ "abcdefgh" })
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 1), state_mod.pos_new(0, 2)),
      state_mod.range_new(state_mod.pos_new(0, 5), state_mod.pos_new(0, 6)),
    }
    s.primary_index = 1
    s.mode = "select"

    insert_mod.enter_insert(buf, "I")
    H.assert_eq(#s.ranges, 1, "selections extended to the same line start merge")

    insert_mod.insert_char(buf, "Z")
    insert_mod.exit_insert(buf)
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "Zabcdefgh" })
  end)

  H.it("replace ('r') over the whole document drops its final newline", function()
    local buf, s = new_buf({ "abc", "def", "ghi" })
    require("helix.movement").select_all(buf)
    require("helix.operators").replace_char(buf, "Z")

    -- Helix replaced every grapheme, the final newline included.
    H.assert_eq(state_mod.get_text(buf), string.rep("Z", 12))
    H.assert_eq(vim.bo[buf].endofline, false)

    -- Deleting the line therefore empties the document instead of leaving a
    -- blank line behind.
    require("helix.operators").delete_selection(buf, true, '"')
    H.assert_eq(state_mod.get_text(buf), "")
  end)

  H.it("replace ('r') over adjacent selections collapses against the merged change", function()
    local buf, s = new_buf({ "abc", "def", "ghi" })
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(1, 0)),
      state_mod.range_new(state_mod.pos_new(1, 0), state_mod.pos_new(2, 0)),
      state_mod.range_new(state_mod.pos_new(2, 0), state_mod.pos_new(3, 0)),
    }
    s.primary_index = 1

    operators_mod.replace_char(buf, "Z")
    H.assert_eq(state_mod.get_text(buf), string.rep("Z", 12))
    -- Helix merges the touching replacements into one change, so the middle
    -- range collapses into the first and only two remain (xCCrZ in Helix).
    H.assert_eq(#s.ranges, 2, "adjacent replacements merge")
    H.assert_eq(describe_ranges(s), "0,0->0,4 0,8->0,12")

    operators_mod.delete_selection(buf, true, '"')
    H.assert_eq(state_mod.get_text(buf), "ZZZZ")
  end)

  H.it("typing keeps the other cursors after their own inserted text", function()
    local buf, s = new_buf({ "abcdef", "ghijkl" })
    vim.api.nvim_set_current_buf(buf)
    require("helix.keymaps").setup_buffer(buf)
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(0, 0)),
      state_mod.range_new(state_mod.pos_new(0, 3), state_mod.pos_new(0, 3)),
      state_mod.range_new(state_mod.pos_new(0, 6), state_mod.pos_new(0, 6)),
    }
    s.primary_index = 3

    insert_mod.enter_insert(buf, "i")
    -- `change` drops the selection mapping `i` would apply.
    s.insert_meta = nil
    -- Type at the primary cursor; the insertion at the lower cursors is
    -- replicated by the sync callback and shifts the later ones.
    vim.api.nvim_buf_set_text(buf, 0, 6, 0, 6, { "X" })
    vim.wait(500, function()
      return #(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or "") >= 9
    end)
    insert_mod.exit_insert(buf)

    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1], "XabcXdefX")
    -- Each cursor sits after its own X, even though the X at column 0 was
    -- inserted last.
    local cursors = {}
    for i = 1, #s.ranges do
      local c = state_mod.range_cursor(buf, s.ranges[i])
      cursors[i] = string.format("%d,%d", c.row, c.col)
    end
    H.assert_eq(cursors[1] .. " " .. cursors[2], "0,1 0,5")
  end)

  H.it("replace ('r') widens a range the mapping collapsed away", function()
    local buf, s = new_buf({ "ab", "cd" })
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(1, 0)),
      state_mod.range_new(state_mod.pos_new(1, 0), state_mod.pos_new(2, 0)),
    }
    s.primary_index = 1

    operators_mod.replace_char(buf, "#")
    H.assert_eq(state_mod.get_text(buf), "######")

    -- Helix's set_selection widens the collapsed first range to one grapheme.
    operators_mod.yank(buf, '"')
    H.assert_eq(table.concat(s.registers['"'], "|"), "#|###")

    operators_mod.delete_selection(buf, true, '"')
    H.assert_eq(state_mod.get_text(buf), "##")
  end)

  H.it("upper case moves each selection's head to the start of the change", function()
    local buf, s = new_buf({ "abc def ghi", "jkl mno pqr" })
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(1, 0)),
      state_mod.range_new(state_mod.pos_new(1, 0), state_mod.pos_new(2, 0)),
    }
    s.primary_index = 1

    operators_mod.switch_case(buf, "upper")
    H.assert_eq(state_mod.get_text(buf), "ABC DEF GHI\nJKL MNO PQR\n")
    -- Helix maps the selection through the change: the first head sticks to
    -- its start while the second ends past the merged replacement.
    H.assert_eq(describe_ranges(s), "0,0->0,1 1,0->2,0")
  end)

  H.it("open above ('O') from the empty final line appends at the end", function()
    local buf, s = new_buf({ "ab", "cd" })
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 1), state_mod.pos_new(0, 1)),
      state_mod.range_new(state_mod.pos_new(1, 1), state_mod.pos_new(1, 1)),
      state_mod.range_new(state_mod.pos_new(2, 0), state_mod.pos_new(2, 0)),
    }
    s.primary_index = 3

    insert_mod.enter_insert(buf, "O")
    -- insert_char types at every cursor at once.
    insert_mod.insert_char(buf, "x")
    insert_mod.exit_insert(buf)

    -- The virtual final line is below both buffer lines, so its new line goes
    -- after "cd" instead of above it.
    H.assert_eq(state_mod.get_text(buf), "x\nab\nx\ncd\nx\n")
  end)

  H.it("select mode widens a cursor at the end of a file without a final newline", function()
    local buf, s = new_buf({ "abc" })
    vim.bo[buf].endofline = false
    require("helix.keymaps").setup_buffer(buf)
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 3), state_mod.pos_new(0, 3)) }
    s.primary_index = 1

    vim.api.nvim_buf_call(buf, function() vim.cmd("normal v") end)
    H.assert_eq(s.mode, "select")
    H.assert_eq(describe_ranges(s), "0,2->0,3")
  end)

  H.it("writes an empty document as an empty file", function()
    local path = vim.fn.tempname()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
    vim.bo[buf].endofline = false

    state_mod.normalize_eol(buf)
    vim.api.nvim_buf_call(buf, function() vim.cmd("silent write! " .. vim.fn.fnameescape(path)) end)
    H.assert_eq(vim.fn.getfsize(path), 0)
    os.remove(path)
  end)
end)

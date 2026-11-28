local H = require("tests.harness")
local state_mod = require("helix.state")
local select_mod = require("helix.select")
local operators_mod = require("helix.operators")
local textobjects_mod = require("helix.textobjects")
local insert_mod = require("helix.insert")

H.describe("Multicursor & Deletion/Change", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "apple 10", "banana 20", "cherry 30" })
  local s = state_mod.get_state(buf)

  H.it("C adds cursor on next line at same column", function()
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 0)) }
    s.primary_index = 1
    select_mod.copy_selection_on_line(buf, "next", 2)

    H.assert_eq(#s.ranges, 3)
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(0, 0))
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[2]), state_mod.pos_new(1, 0))
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[3]), state_mod.pos_new(2, 0))
  end)

  H.it("s selects regex inside selections", function()
    -- Select entire buffer with select_all
    require("helix.movement").select_all(buf)
    -- Select all numbers "\d+"
    select_mod.select_regex(buf, "%d+")

    H.assert_eq(#s.ranges, 3)
    local t1 = state_mod.get_text_range(buf, state_mod.range_from(s.ranges[1]), state_mod.range_to(s.ranges[1]))
    local t2 = state_mod.get_text_range(buf, state_mod.range_from(s.ranges[2]), state_mod.range_to(s.ranges[2]))
    local t3 = state_mod.get_text_range(buf, state_mod.range_from(s.ranges[3]), state_mod.range_to(s.ranges[3]))
    H.assert_eq(t1, "10")
    H.assert_eq(t2, "20")
    H.assert_eq(t3, "30")
  end)

  H.it("increment modifies numbers under all cursors", function()
    operators_mod.increment(buf, 5)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    H.assert_eq(lines, { "apple 15", "banana 25", "cherry 35" })
  end)

  H.it("rotate selection contents (Alt-))", function()
    -- Select fruits: "apple", "banana", "cherry"
    require("helix.movement").select_all(buf)
    select_mod.select_regex(buf, "%a+")
    H.assert_eq(#s.ranges, 3)

    select_mod.rotate_selection_contents(buf, "forward")
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    H.assert_eq(lines, { "cherry 15", "apple 25", "banana 35" })
  end)

  H.it("multicursor delete deletes all selections", function()
    operators_mod.delete_selection(buf, true, '"')
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    H.assert_eq(lines, { " 15", " 25", " 35" })
  end)

  H.it("multicursor paste pastes corresponding fragments", function()
    operators_mod.paste(buf, "before", '"', 1)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    H.assert_eq(lines, { "cherry 15", "apple 25", "banana 35" })
  end)
end)

H.describe("Textobjects and Surround (Match Mode)", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "func(arg1, arg2);", 'let x = "hello world";' })
  local s = state_mod.get_state(buf)

  H.it("mi( selects inside parentheses", function()
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 6)) }
    textobjects_mod.select_textobject(buf, "inside", "(")
    local txt = state_mod.get_text_range(buf, state_mod.range_from(s.ranges[1]), state_mod.range_to(s.ranges[1]))
    H.assert_eq(txt, "arg1, arg2")
  end)

  H.it("ma( selects around parentheses", function()
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 6)) }
    textobjects_mod.select_textobject(buf, "around", "(")
    local txt = state_mod.get_text_range(buf, state_mod.range_from(s.ranges[1]), state_mod.range_to(s.ranges[1]))
    H.assert_eq(txt, "(arg1, arg2)")
  end)

  H.it("ms surrounds with pair", function()
    -- Select "arg1, arg2"
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 6)) }
    textobjects_mod.select_textobject(buf, "inside", "(")
    -- Surround with brackets [ ]
    textobjects_mod.surround_add(buf, "[")
    local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
    H.assert_eq(line, "func([arg1, arg2]);")
  end)

  H.it("md deletes surrounding pair", function()
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 7)) }
    textobjects_mod.surround_delete(buf, "[")
    local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
    H.assert_eq(line, "func(arg1, arg2);")
  end)

  H.it("mr replaces surrounding pair", function()
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 7)) }
    textobjects_mod.surround_replace(buf, "(", "{")
    local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
    H.assert_eq(line, "func{arg1, arg2};")
  end)
end)

H.describe("Editing Helix's Empty Final Line", function()
  H.it("ms adds the pair after the last line ending", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "abc", "def" })
    local s = state_mod.get_state(buf)
    -- A cursor on the empty final line sits one past the last line ending.
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(2, 0)) }

    textobjects_mod.surround_add(buf, "{")
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "abc", "def", "{}" })
    -- Helix inserts after the final newline, so the text does not end with one
    -- (writing the file adds it back).
    H.assert_eq(state_mod.get_text(buf), "abc\ndef\n{}")

    operators_mod.delete_selection(buf, true, '"')
    H.assert_eq(state_mod.get_text(buf), "abc\ndef\n")
  end)

  H.it("paste on the empty final line does not leave an extra empty line", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "abc" })
    local s = state_mod.get_state(buf)
    s.registers['"'] = { "x" }

    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(0, 1)) }
    select_mod.copy_selection_on_line(buf, "next", 1)
    operators_mod.paste(buf, "before", '"', 1)
    H.assert_eq(state_mod.get_text(buf), "xabc\nx")

    operators_mod.delete_selection(buf, true, '"')
    H.assert_eq(state_mod.get_text(buf), "abc\n")
  end)

  H.it("J on the last line drops the final newline", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "abc", "def" })
    local s = state_mod.get_state(buf)
    -- Select the last line, like `ge` followed by `J`.
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(1, 0)) }

    operators_mod.join_selections(buf, false)
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "abc", "def" })
    H.assert_eq(state_mod.get_text(buf), "abc\ndef")
    H.assert_eq(vim.bo[buf].endofline, false)

    -- With no final newline, Helix's select-mode `A` inserts before the last
    -- grapheme instead of after it.
    s.mode = "select"
    insert_mod.enter_insert(buf, "A")
    for ch in ("hi_"):gmatch(".") do
      insert_mod.insert_char(buf, ch)
    end
    insert_mod.exit_insert(buf)
    H.assert_eq(state_mod.get_text(buf), "abc\ndehi_f")
  end)
end)

H.describe("Helix Mode and End-of-Document Fidelity", function()
  local function new_buf(lines)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    return buf, state_mod.get_state(buf)
  end

  H.it("typing on the empty final line leaves the document unterminated", function()
    local buf, s = new_buf({ "abc" })
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(1, 0)) }

    insert_mod.enter_insert(buf, "i")
    insert_mod.insert_char(buf, "X")
    insert_mod.exit_insert(buf)

    H.assert_eq(state_mod.get_text(buf), "abc\nX")
    H.assert_eq(vim.bo[buf].endofline, false)
  end)

  H.it("leaving insert on the empty final line without typing adds no line", function()
    local buf, s = new_buf({ "abc" })
    s.ranges = { state_mod.range_new(state_mod.pos_new(1, 0), state_mod.pos_new(1, 0)) }

    insert_mod.enter_insert(buf, "i")
    insert_mod.exit_insert(buf)

    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "abc" })
    H.assert_eq(vim.bo[buf].endofline, true)
    H.assert_eq(state_mod.get_text(buf), "abc\n")
  end)

  H.it("pasting an empty fragment at the empty final line changes nothing", function()
    local buf, s = new_buf({ "abc" })
    s.registers['"'] = { "" }
    s.ranges = { state_mod.range_new(state_mod.pos_new(1, 0), state_mod.pos_new(1, 0)) }

    operators_mod.paste(buf, "before", '"', 1)

    H.assert_eq(state_mod.get_text(buf), "abc\n")
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "abc" })
  end)

  H.it("R replaces the selection with the register text verbatim", function()
    local buf, s = new_buf({ "abc" })
    s.registers['"'] = { "x\ny" }
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(0, 3)) }

    operators_mod.replace_with_yanked(buf, '"')

    -- The line ending after the replaced text is kept, so the fragment's own
    -- newline does not become the document's final newline.
    H.assert_eq(state_mod.get_text(buf), "x\ny\n")
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "x", "y" })
  end)

  H.it("J keeps select mode", function()
    local buf, s = new_buf({ "abc", "def" })
    s.mode = "select"
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 0)) }

    operators_mod.join_selections(buf, false)

    H.assert_eq(state_mod.get_text(buf), "abc def\n")
    H.assert_eq(s.mode, "select")
  end)

  H.it("I in select mode extends the selection to the line start", function()
    local buf, s = new_buf({ "    apple" })
    s.mode = "select"
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 8)) }

    insert_mod.enter_insert(buf, "I")

    -- Helix keeps the old anchor and puts the head at the line start, so the
    -- line's word becomes selected once insert mode is left.
    H.assert_eq(state_mod.range_direction(s.ranges[1]), "backward")
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(0, 4))
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(0, 9))
  end)

  H.it("ms keeps the selection direction", function()
    local buf, s = new_buf({ "abc" })
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 1), state_mod.pos_new(0, 0)) }

    textobjects_mod.surround_add(buf, "{")

    H.assert_eq(state_mod.get_text(buf), "{a}bc\n")
    H.assert_eq(state_mod.range_direction(s.ranges[1]), "backward")
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(0, 0))
  end)

  H.it("mi\" gives up when the cursor sits on a quote", function()
    local buf = new_buf({ "\" \"   banana" })
    local s = state_mod.get_state(buf)
    -- Forward selection [0,3): its cursor is the closing quote at column 2.
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(0, 3)) }
    s.primary_index = 1

    textobjects_mod.select_textobject(buf, "inside", "\"")

    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(0, 0))
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(0, 3))
  end)

  H.it("mi\" selects the text between the surrounding quotes", function()
    local buf = new_buf({ "a \"b c\" d" })
    local s = state_mod.get_state(buf)
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 4)) }
    s.primary_index = 1

    textobjects_mod.select_textobject(buf, "inside", "\"")

    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(0, 3))
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(0, 6))
  end)

  H.it("a selection reaching the document end counts as linewise", function()
    local buf = new_buf({ "abc", "def" })
    require("helix.movement").select_all(buf)
    local s = state_mod.get_state(buf)

    H.assert_eq(state_mod.range_is_linewise(buf, s.ranges[1]), true)
  end)

  H.it("changing whole lines opens a line above instead of typing in place", function()
    local buf = new_buf({ "abc", "def" })
    require("helix.movement").select_all(buf)

    operators_mod.change_selection(buf, true, '"')

    -- Helix's `open above`: one blank line, cursor at its start.
    H.assert_eq(state_mod.get_text(buf), "\n")
    local s = state_mod.get_state(buf)
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(0, 0))
  end)

  H.it("normalize_eol drops a trailing empty line before saving", function()
    local buf = new_buf({ "val", "" })
    vim.bo[buf].endofline = false

    state_mod.normalize_eol(buf)

    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "val" })
    H.assert_eq(vim.bo[buf].endofline, true)
  end)

  H.it("normalize_eol keeps a real trailing empty line", function()
    local buf = new_buf({ "x", "" })
    vim.bo[buf].endofline = true

    state_mod.normalize_eol(buf)

    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "x", "" })
    H.assert_eq(vim.bo[buf].endofline, true)
  end)

  H.it("deleting every line leaves an empty document with no line ending", function()
    local buf = new_buf({ "abc", "def" })
    require("helix.movement").select_all(buf)

    operators_mod.delete_selection(buf, true, '"')

    H.assert_eq(state_mod.get_text(buf), "")
    H.assert_eq(vim.bo[buf].endofline, false)
  end)

  H.it("linewise paste into an empty document does not add a blank line", function()
    local buf = new_buf({ "abc" })
    require("helix.movement").select_all(buf)
    operators_mod.delete_selection(buf, true, '"')

    operators_mod.paste(buf, "after", '"', 1)

    H.assert_eq(state_mod.get_text(buf), "abc\n")
    H.assert_eq(vim.bo[buf].endofline, true)
  end)

  H.it("pasting in select mode maps the selection instead of the paste", function()
    local buf, s = new_buf({ "NEW  mut foo_bar" })
    s.registers['"'] = { " " }
    s.mode = "select"
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 3), state_mod.pos_new(0, 8)) }

    operators_mod.paste(buf, "before", '"', 1)

    H.assert_eq(state_mod.get_text(buf), "NEW   mut foo_bar\n")
    -- The old selection shifted past the inserted space.
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(0, 4))
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(0, 9))
    H.assert_eq(s.mode, "normal")
  end)

  H.it("pasting an empty register exits select mode without a change", function()
    local buf, s = new_buf({ "abc" })
    s.mode = "select"
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 0)) }

    operators_mod.paste(buf, "after", '"', 1)

    H.assert_eq(state_mod.get_text(buf), "abc\n")
    H.assert_eq(s.mode, "normal")
  end)

  H.it("R with an empty register does nothing and exits select mode", function()
    local buf, s = new_buf({ "abc" })
    s.mode = "select"
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 0)) }

    operators_mod.replace_with_yanked(buf, '"')

    H.assert_eq(state_mod.get_text(buf), "abc\n")
    H.assert_eq(s.mode, "normal")
  end)

  H.it("C copies onto the same visual column across a tab", function()
    local buf, s = new_buf({ "\tab", "     XY" })
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 2)) }

    select_mod.copy_selection_on_line(buf, "next", 1)

    H.assert_eq(#s.ranges, 2)
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[2]), state_mod.pos_new(1, 5))
  end)
end)

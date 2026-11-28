local H = require("tests.harness")
local state_mod = require("helix.state")
local movement_mod = require("helix.movement")
local select_mod = require("helix.select")
local operators_mod = require("helix.operators")
local search_mod = require("helix.search")
local textobjects_mod = require("helix.textobjects")
local insert_mod = require("helix.insert")
local modes_mod = require("helix.modes")

H.describe("Advanced Insert & Multi-cursor Editing", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "alpha = 1;", "beta = 2;", "gamma = 3;" })
  local s = state_mod.get_state(buf)

  H.it("multi-cursor insert at start of word", function()
    -- Select first word on each line using select_regex
    movement_mod.select_all(buf)
    select_mod.select_regex(buf, "%a+")
    -- Keep only the variable names (first 3)
    s.ranges = { s.ranges[1], s.ranges[2], s.ranges[3] }

    -- Enter insert before ("i")
    insert_mod.enter_insert(buf, "i")
    H.assert_eq(s.mode, "insert")

    -- Type "const_" across all cursors
    for ch in ("const_"):gmatch(".") do
      insert_mod.insert_char(buf, ch)
    end

    -- Exit insert mode
    insert_mod.exit_insert(buf)
    H.assert_eq(s.mode, "normal")

    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    H.assert_eq(lines, { "const_alpha = 1;", "const_beta = 2;", "const_gamma = 3;" })
  end)

  H.it("multi-cursor append at line end ('A') and backspace", function()
    -- Set cursor on each line
    s.ranges = {
      state_mod.range_point(buf, state_mod.pos_new(0, 0)),
      state_mod.range_point(buf, state_mod.pos_new(1, 0)),
      state_mod.range_point(buf, state_mod.pos_new(2, 0)),
    }

    insert_mod.enter_insert(buf, "A")
    for ch in (" // ok?"):gmatch(".") do
      insert_mod.insert_char(buf, ch)
    end
    -- Delete '?' with backspace
    insert_mod.delete_char_backward(buf)
    insert_mod.exit_insert(buf)

    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    H.assert_eq(lines, {
      "const_alpha = 1; // ok",
      "const_beta = 2; // ok",
      "const_gamma = 3; // ok",
    })
  end)

  H.it("open line below ('o') with indentation", function()
    local buf2 = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf2, 0, -1, false, { "  block1", "  block2" })
    local s2 = state_mod.get_state(buf2)
    s2.ranges = {
      state_mod.range_point(buf2, state_mod.pos_new(0, 2)),
      state_mod.range_point(buf2, state_mod.pos_new(1, 2)),
    }

    insert_mod.enter_insert(buf2, "o")
    for ch in ("stmt();"):gmatch(".") do
      insert_mod.insert_char(buf2, ch)
    end
    insert_mod.exit_insert(buf2)

    local lines = vim.api.nvim_buf_get_lines(buf2, 0, -1, false)
    H.assert_eq(lines, {
      "  block1",
      "  stmt();",
      "  block2",
      "  stmt();",
    })
  end)
end)

H.describe("Shell Piping and Case Transformations", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "hello world", "foo bar baz" })
  local s = state_mod.get_state(buf)

  H.it("pipe selections through shell command (| rev)", function()
    -- Select "hello" and "foo"
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(0, 5)),
      state_mod.range_new(state_mod.pos_new(1, 0), state_mod.pos_new(1, 3)),
    }
    s.primary_index = 1

    operators_mod.shell_pipe(buf, "rev")
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    H.assert_eq(lines, { "olleh world", "oof bar baz" })
  end)

  H.it("switch_case toggle (~), lower (`), upper (Alt-`)", function()
    -- Select "olleh"
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(0, 5)) }
    operators_mod.switch_case(buf, "upper")
    local l1 = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
    H.assert_eq(l1, "OLLEH world")

    operators_mod.switch_case(buf, "lower")
    local l2 = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
    H.assert_eq(l2, "olleh world")

    operators_mod.switch_case(buf, "toggle")
    local l3 = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
    H.assert_eq(l3, "OLLEH world")
  end)

  H.it("indent (>) and unindent (<)", function()
    -- This buffer has no indentation to detect, so Helix falls back to tabs.
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 0)) }
    operators_mod.indent(buf, 1, false)
    local l1 = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
    H.assert_eq(l1, "\tOLLEH world")

    operators_mod.indent(buf, 1, true)
    local l2 = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
    H.assert_eq(l2, "OLLEH world")
  end)

  H.it("indent uses the auto-detected indent style", function()
    local b = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(b, 0, -1, false, { "  alpha", "    beta" })
    local bs = state_mod.get_state(b)
    require("helix.movement").select_all(b)
    operators_mod.indent(b, 1, false)
    H.assert_eq(vim.api.nvim_buf_get_lines(b, 0, -1, false), { "    alpha", "      beta" })

    operators_mod.indent(b, 1, true)
    H.assert_eq(vim.api.nvim_buf_get_lines(b, 0, -1, false), { "  alpha", "    beta" })
    bs.ranges = {}
  end)

  H.it("join selections (J)", function()
    movement_mod.select_all(buf)
    operators_mod.join_selections(buf, false)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    H.assert_eq(lines, { "OLLEH world oof bar baz" })
  end)
end)

H.describe("Search and Goto Motions", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    "fn test_one() {",
    "    let val = 42;",
    "    let other = 42;",
    "}",
  })
  local s = state_mod.get_state(buf)

  H.it("* searches current word under cursor", function()
    -- Place selection on "42" at line 1 cols [14, 16)
    s.ranges = { state_mod.range_new(state_mod.pos_new(1, 14), state_mod.pos_new(1, 16)) }
    search_mod.search_selection(buf, true)

    -- Repeat search with 'n' jumps to next "42" on line 2
    search_mod.search_next_or_prev(buf, "forward", 1, false)
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(2, 16))
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(2, 18))

    -- Repeat search backward with 'N' jumps back to line 1
    search_mod.search_next_or_prev(buf, "backward", 1, false)
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(1, 14))
    H.assert_eq(state_mod.range_to(s.ranges[1]), state_mod.pos_new(1, 16))
  end)

  H.it("goto line start (gh), line end (gl), first non-whitespace (gs)", function()
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(1, 10)) }
    movement_mod.goto_line_start(buf, false)
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(1, 0))

    movement_mod.goto_first_nonwhitespace(buf, false)
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(1, 4))

    movement_mod.goto_line_end(buf, false)
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(1, 16))
  end)

  H.it("goto file start (gg) and file end (ge)", function()
    movement_mod.goto_file_end(buf, false)
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(3, 0))

    movement_mod.goto_file_start(buf, false)
    H.assert_eq(state_mod.range_cursor(buf, s.ranges[1]), state_mod.pos_new(0, 0))
  end)
end)

H.describe("Register Isolation and Multiple Selections", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "first", "second" })
  local s = state_mod.get_state(buf)

  H.it("named registers hold independent selection fragments", function()
    -- Yank "first" to register "a
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(0, 5)) }
    operators_mod.yank(buf, "a")

    -- Yank "second" to register "b
    s.ranges = { state_mod.range_new(state_mod.pos_new(1, 0), state_mod.pos_new(1, 6)) }
    operators_mod.yank(buf, "b")

    -- Verify registers stored fragments
    H.assert_eq(s.registers["a"], { "first" })
    H.assert_eq(s.registers["b"], { "second" })

    -- Paste register "a" after second line
    operators_mod.paste(buf, "after", "a", 1)
    local l = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1]
    H.assert_eq(l, "secondfirst")
  end)

  H.it("blackhole register '_' does not overwrite default register", function()
    -- Register " has "first"
    s.registers['"'] = { "preserve_me" }
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(0, 5)) }
    -- Delete using blackhole register
    operators_mod.delete_selection(buf, false, "_")
    H.assert_eq(s.registers['"'], { "preserve_me" })
  end)
end)

H.describe("Helix Expanded Features & Textobjects", function()
  H.it("search count with n/N advances multiple matches", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "a 1", "a 2", "a 3", "a 4", "a 5" })
    local s = state_mod.get_state(buf)

    search_mod.set_search_pattern(buf, "a", false)
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 0)) }
    s.primary_index = 1

    -- 2n jumps by 2 matches: from match 1 (a 1) -> match 3 (a 3)
    search_mod.search_next_or_prev(buf, "forward", 2, false)
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(2, 0))

    -- In select mode, 2n adds the next 2 matches to selections
    search_mod.search_next_or_prev(buf, "forward", 2, true)
    H.assert_eq(#s.ranges, 3)
  end)

  H.it("paragraph textobject (mip and map)", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "para 1 line 1", "para 1 line 2", "", "para 2 line 1" })
    local s = state_mod.get_state(buf)

    -- mip on line 0
    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 2)) }
    textobjects_mod.select_textobject(buf, "inside", "p")
    local txt_inside = state_mod.get_text_range(buf, state_mod.range_from(s.ranges[1]), state_mod.range_to(s.ranges[1]))
    H.assert_eq(txt_inside, "para 1 line 1\npara 1 line 2\n")

    -- map on line 0 includes trailing blank line
    textobjects_mod.select_textobject(buf, "around", "p")
    local txt_around = state_mod.get_text_range(buf, state_mod.range_from(s.ranges[1]), state_mod.range_to(s.ranges[1]))
    H.assert_eq(txt_around, "para 1 line 1\npara 1 line 2\n\n")
  end)

  H.it("shell operations: pipe, insert-output (!), append-output (Alt-!)", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "abc def", "123 456" })
    local s = state_mod.get_state(buf)

    -- Pipe multi-cursor with length change
    s.ranges = {
      state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(0, 3)),
      state_mod.range_new(state_mod.pos_new(1, 0), state_mod.pos_new(1, 3)),
    }
    operators_mod.shell_op(buf, "pipe", "echo -n X_VAL")
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "X_VAL def", "X_VAL 456" })
    -- Selections accurately cover the replaced text
    H.assert_eq(state_mod.get_text_range(buf, state_mod.range_from(s.ranges[1]), state_mod.range_to(s.ranges[1])), "X_VAL")
    H.assert_eq(state_mod.get_text_range(buf, state_mod.range_from(s.ranges[2]), state_mod.range_to(s.ranges[2])), "X_VAL")

    -- Insert-output (!) prepends output before selection
    s.ranges = { state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_new(0, 5)) }
    operators_mod.shell_op(buf, "insert", "echo -n PRE_")
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "PRE_X_VAL def", "X_VAL 456" })
  end)

  H.it("repeat last insert (.) across cursors", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "foo", "bar" })
    local s = state_mod.get_state(buf)

    -- Simulate inserting "X" with 'i'
    s.last_insert = { kind = "i", text = "X" }
    s.ranges = {
      state_mod.range_point(buf, state_mod.pos_new(0, 0)),
      state_mod.range_point(buf, state_mod.pos_new(1, 0)),
    }

    operators_mod.repeat_last_insert(buf, 1)
    H.assert_eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "Xfoo", "Xbar" })
  end)

  H.it("syntax selection expand (Alt-o) and shrink (Alt-i)", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "hello world" })
    local s = state_mod.get_state(buf)

    s.ranges = { state_mod.range_point(buf, state_mod.pos_new(0, 2)) }
    select_mod.expand_selection(buf)
    -- Expands to line or enclosing unit
    H.assert_eq(state_mod.range_from(s.ranges[1]).row, 0)
    H.assert_eq(state_mod.range_from(s.ranges[1]).col, 0)

    -- Shrinks back
    select_mod.shrink_selection(buf)
    H.assert_eq(state_mod.range_from(s.ranges[1]), state_mod.pos_new(0, 2))
  end)
end)

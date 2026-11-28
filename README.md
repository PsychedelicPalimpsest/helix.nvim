# helix.nvim

Helix-style editing in Neovim. Selections come first: motions select as they
move, and every command applies across all cursors at once.

If you like Helix but want to stay in Neovim — plugins, Lua config, LSP —
this gets you most of the way there.

## Features

- Selection-first editing. The cursor is always a one-grapheme selection;
  `w`, `e`, `f`, `x` and friends select as they move. `v` extends instead of
  replacing, `;` collapses back to a cursor.
- Multiple cursors everywhere. `C` spawns a cursor below, every edit applies
  to all of them, `,` keeps just the primary.
- The Helix binding set: line selections (`x`/`X`/Alt-`x`), surround and
  textobjects (`m`), goto / view / unimpaired / space prefix modes.
- Regex select/split/filter (`s`/`S`/`K`), align (`&`), trim (`_`), and
  per-selection shell pipes (`|`).
- Tested against the real thing: 85 headless tests plus a fuzzer that replays
  random keystreams against `helix` 25.07.1 and diffs the results.

## Installation

lazy.nvim:

```lua
{ "PsychedelicPalimpsest/helix.nvim", config = function() require("helix").setup({}) end }
```

packer.nvim:

```lua
use { "PsychedelicPalimpsest/helix.nvim", config = function() require("helix").setup({}) end }
```

Manual, no plugin manager:

```bash
git clone https://github.com/PsychedelicPalimpsest/helix.nvim ~/.local/share/nvim/site/pack/plugins/start/helix.nvim
```

or via `runtimepath`:

```lua
vim.opt.runtimepath:prepend("~/src/helix.nvim")
require("helix").setup({})
```

## Configuration

```lua
require("helix").setup({
  auto_enable = true, -- hook BufEnter so Helix mode starts in normal buffers
  default_yank_register = '"',
  highlights = {
    selection = { bg = "#3b4252" },
    primary_selection = { bg = "#434c5e" },
    secondary_cursor = { bg = "#eceff4", fg = "#2e3440" },
  },
})
```

`setup()` is optional — the plugin works with defaults out of the box, and
your table is merged over them. The `highlights` keys are `selection`,
`primary_selection`, `secondary_cursor`, `secondary_cursor_insert` (full
`Helix*` group names work too). To take over wiring yourself, set
`vim.g.helix_auto_enable = false` before the plugin loads.

## Usage

- `:HelixEnable` / `:HelixDisable` / `:HelixToggle` for the current buffer.
- Move with `hjkl`, `wbe`, `fFtT`. Whatever the motion crosses stays selected.
- `d`, `c`, `y`, `r`, `~`, `J`, `>` act on the selections, on every cursor.
- `C` / Alt-`C` add cursors below / above. `)` cycles the primary, `,`
  drops everything but it.

## Keybindings

Motions:

| Key | Does |
|---|---|
| `h j k l` | move (leaves a 1-wide selection) |
| `w b e` / `W B E` | word / WORD starts and ends |
| `f F t T` | find / till char; Alt-`.` repeats |
| `x` | select line, repeat to extend downward |
| `X` / Alt-`x` | whole line bounds / shrink to them |
| `%` | whole buffer |
| Ctrl-`d` / Ctrl-`u` | scroll half page down / up |
| Ctrl-`f` / Ctrl-`b` | scroll page down / up |
| Ctrl-`o` / Ctrl-`i` | jump list backward / forward |
| Ctrl-`s` | save current position to jump list |

Selections:

| Key | Does |
|---|---|
| `;` / Alt-`;` | collapse to cursor / flip anchor and head |
| Alt-`:` | force forward |
| `,` / Alt-`,` | keep primary only / drop primary |
| `( )` | rotate primary backward / forward |
| Alt-`( )` | rotate selection contents |
| `C` / Alt-`C` | new cursor below / above |
| `s` / `S` / Alt-`s` | regex select / split / split on newlines |
| `K` / Alt-`K` | keep / drop regex matches |
| `&` / `_` | align / trim whitespace |
| Alt-`o` / Alt-`i` | expand / shrink syntax tree selection (Treesitter) |

Operators:

| Key | Does |
|---|---|
| `d` / Alt-`d` | delete (Alt: without yanking) |
| `c` / Alt-`c` | change (Alt: without yanking) |
| `y` / `p` / `P` | yank / paste after / before |
| `R` | replace with yanked text |
| `r{char}` | replace chars |
| `.` | repeat last insert / change across selections |
| `~` / `` ` `` / Alt-`` ` `` | toggle / lower / upper case |
| `i a I A o O` | insert / append / line ends / open lines |
| `J` / Alt-`J` | join (Alt: keep the space selected) |
| `> <` | indent / unindent |
| `\|` | pipe selections through shell command |
| `!` / Alt-`!` | insert / append shell output |
| `$` | pipe selections to shell ignoring output |
| Ctrl-`c` | toggle line comment |
| Ctrl-`a` / Ctrl-`x` | increment / decrement numbers |
| `u` / `U` | undo / redo |

Prefix modes — `g` goto (`gh gl gs gg ge`, `gt gc gb ga g. gj gk`, `gd gy gr gi` via LSP),
`m` match/surround (`mm`, `ms`/`md`/`mr`, `mi`/`ma` for brackets, quotes, word `w/W`, and paragraph `p`),
`[`/`]` unimpaired (`[p ]p`, `[d ]d`, blank lines), `z` view, `Space` space mode, `/` search
(`n N * Alt-*`).

## Helix vs Vim

Background on how the two models differ — noun-verb grammar, grapheme
selections, multi-cursor behavior — lives in [doc/helix-vs-vim.md](doc/helix-vs-vim.md).
Bundled help is also available: `:help helix.nvim`.

## Testing

```bash
nvim --headless -u NONE -c "luafile tests/run_all.lua"
```

Differential fuzzing against native Helix (needs the `helix` binary):

```bash
python3 tests/fuzz_test.py --iterations 25 --seed 1
```

One known divergence remains: joining onto a whitespace-only line through an
align-produced selection keeps trailing spaces in native Helix where the
published join algorithm deletes them.

## License

MIT. See [LICENSE](LICENSE).

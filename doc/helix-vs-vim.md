# Helix vs. Vim: Architectural & Behavioral Differences

This document provides a comprehensive analysis of the fundamental differences between the Helix/Kakoune editing model and the traditional Vim/Neovim model, and details how `helix.nvim` bridges every gap.

---

## 1. Core Philosophy: Selection → Action vs. Action → Motion

### Vim (Verb → Noun)
In standard Vim:
- The user issues an operator (e.g., `d` for delete, `c` for change, `y` for yank) and then provides a motion/textobject target (e.g., `w`, `i"`, `$`):
  `d` + `w` = delete word.
- Visual mode (`v`) exists, but normal navigation (`w`, `b`, `h`, `j`, `k`, `l`) only moves a single 0-width/1-char cursor point without selecting text.
- Operations on arbitrary multiple regions require complex visual-block hacks, external macro replay, or plugins.

### Helix (Noun → Verb)
In Helix (inherited from Kakoune):
- **Selections are the fundamental primitive**: At all times, even in Normal mode, the cursor is not a 0-width point; it is a **selection range** with an `anchor` and a `head`.
- Every movement (`w`, `b`, `e`, `f`, `t`, `h`, `j`, `k`, `l`) produces or updates a selection.
- Actions (`d`, `c`, `y`, `r`, `~`, `|`) immediately act upon the currently selected text.
- Because the selection is visible *before* applying the verb, you always see what you are about to mutate.

---

## 2. Selection Representation: Anchor & Head, Directionality & Length-1 Cursors

### Vim
- Vim represents cursor position as `(line, col)`.
- When in Visual mode, Vim has visual marks `<` and `>` (or cursor and `v` anchor).
- However, Normal mode has no concept of selection anchor or direction.

### Helix
- Every selection in Helix is a directed half-open or 1-based character range:
  $$\text{Range} = (\text{anchor}, \text{head})$$
- When `head >= anchor`, the selection is **Forward**.
- When `head < anchor`, the selection is **Backward**.
- **The Cursor**: The block cursor visually sits on the `head` (inward 1 grapheme from the head edge).
- **Single Character Cursor**: When the cursor is "resting" on a single character, it is a selection of length 1 spanning that character.
- **Collapse (` ; `)**: Collapses the selection to a 1-character selection at the head cursor.
- **Flip (`Alt-;`)**: Swaps `anchor` and `head`. If the selection was forward, extending will now move the other end backward!
- **Ensure Forward (`Alt-:`)**: Ensures `anchor <= head`.

---

## 3. Normal Mode vs. Select Mode (Extend Mode)

In Helix:
- **Normal Mode**:
  - Movements **replace** the current selection with a new selection spanning from the previous cursor to the target (e.g., pressing `w` from position $p$ selects from $p$ to the start of the next word).
- **Select Mode (`v`)**:
  - Movements **extend** the selection from the current `anchor` to the new `head`.
  - Pressing `v` again or `Escape` returns to Normal mode.
  - Actions like `d`, `c`, `y` execute on the extended selection and automatically return to Normal mode.

---

## 4. Multi-Cursor & Multi-Selection Architecture

### Vim
- Vim natively has only 1 cursor and 1 window focus point.
- Visual-block mode (`Ctrl-v`) simulates columnar editing on consecutive lines, but cannot represent arbitrary discontiguous selections, selections of varying lengths, or selections across non-columnar points.

### Helix
- A selection is a list of non-overlapping, sorted `Range` objects:
  $$\text{Selection} = \{ R_0, R_1, \dots, R_{n-1} \}, \quad \text{primary\_index} \in [0, n-1]$$
- **Primary Selection**: Exactly one range is designated the "primary" selection. Status lines show its position; single-cursor commands (like `*`) query it.
- **Invariants**:
  1. Ranges are strictly sorted: $R_i.\text{from} \le R_{i+1}.\text{from}$.
  2. Overlapping or adjacent touching ranges are merged automatically upon normalization.
  3. All ranges are grapheme-aligned and at least 1 character in width (except at EOF).
- **Multi-cursor Operations**:
  - `C`: Duplicate selection onto the next line (skipping lines too short).
  - `Alt-C`: Duplicate selection onto the previous line.
  - `,`: Keep only the primary selection (drops all extra cursors).
  - `Alt-,`: Remove the primary selection (promoting the next).
  - `)` / `(`: Rotate primary selection forward / backward.
  - `Alt-)` / `Alt-(`: Rotate the literal contents of selections among each other!
  - `&`: Align selections in columns (pads whitespace before heads).
  - `_`: Trim whitespace from selections.

---

## 5. Regex Filtering, Splitting, and Shell Integration

Helix treats regex and shell filtering as first-class selection transformers:
- **`s` (select regex)**: Prompts for a regex; replaces each current selection with all matches found inside that selection.
- **`S` (split regex)**: Prompts for a regex; splits each selection into sub-selections separated by matches.
- **`Alt-s` (split on newlines)**: Splits multiline selections into one selection per line.
- **`K` (keep matching)**: Filters selections to only keep those matching a regex.
- **`Alt-K` (remove matching)**: Filters selections to discard those matching a regex.
- **`|` (pipe to shell)**: Pipes each selection through a shell filter command and replaces each selection with stdout.
- **`!` (insert shell output)**: Runs shell command, prepending output before each selection.
- **`Alt-!` (append shell output)**: Runs shell command, appending output after each selection.
- **`$` (pipe to shell ignoring output)**: Pipes each selection to a shell command, discarding output and leaving buffer text untouched.
- **`Alt-o` / `Alt-i` (syntax tree expand / shrink)**: Expands or shrinks selections along the Treesitter AST hierarchy.
- **`.` (repeat last insert)**: Repeats the last inserted/modified text across all current selections.

---

## 6. Motions & Word Boundaries

### Word Motions (`w`, `b`, `e` vs. `W`, `B`, `E`)
- In Vim:
  - `w` jumps to the start of the next word.
  - `e` jumps to the end of the word.
  - `b` jumps to the previous word.
  - Empty lines and newlines are stepped through as words.
- In Helix:
  - Helix categorizes every character into `Whitespace`, `Eol`, `Word` (`\w` + alphanumeric), and `Punctuation`.
  - `w` moves `head` to the next word start, selecting text from the previous cursor.
  - `e` moves `head` to the word end.
  - `b` moves `head` backward to the word start.
  - `W`, `B`, `E` treat all non-whitespace as one category (`WORD`).
  - Unlike Vim, `w` on the last character of a line wraps seamlessly to the next line without requiring special `whichwrap` settings.

### Character Find Motions (`f`, `t`, `F`, `T`)
- In Vim:
  - `f{char}`, `t{char}`, `F{char}`, `T{char}` are strictly confined to the current line.
- In Helix:
  - `f`, `t`, `F`, `T` search across lines through the entire buffer.
  - Pressing `Alt-.` repeats the last `f`/`t`/`F`/`T` motion.

---

## 7. Minor Modes & Key Hierarchy

Helix features structured sub-modes / layers:
1. **Goto Mode (`g`)**:
   - `gg`: Top of buffer.
   - `ge`: End of buffer.
   - `gh`: Line start.
   - `gl`: Line end.
   - `gs`: First non-whitespace char.
   - `gt` / `gc` / `gb`: Window top / center / bottom.
   - `ga`: Alternate buffer (`:b#`).
   - `g.`: Last modification location.
   - `gj` / `gk`: Move down / up visual display line.
   - `gw`: Jump labeler (Flash / Leap integration).
   - `g|`: Go to column $n$.
   - `gd` / `gy` / `gr` / `gi`: LSP Go to definition, type, references, implementation.
   - `gn` / `gp`: Next / previous buffer.
2. **Match Mode (`m`)**:
   - `mm`: Jump to matching bracket/delimiter.
   - `mi{obj}`: Select inside textobject (brackets, quotes, word `w/W`, paragraph `p`).
   - `ma{obj}`: Select around textobject (brackets, quotes, word `w/W`, paragraph `p`).
   - `ms{char}`: Surround selections with delimiter.
   - `mr{from}{to}`: Replace surrounding delimiter.
   - `md{char}`: Delete surrounding delimiter.
3. **View Mode (`z` / sticky `Z`)**:
   - `zz` / `zc`: Center screen on cursor.
   - `zt`: Align line to top.
   - `zb`: Align line to bottom.
   - `zj` / `zk`: Scroll window down / up without moving selection.
   - `Ctrl-d` / `Ctrl-u`: Scroll half page down / up.
   - `Ctrl-f` / `Ctrl-b`: Scroll page down / up.
   - `Ctrl-o` / `Ctrl-i`: Jump list backward / forward.
   - `Ctrl-s`: Save current position to jump list.
4. **Space Mode (`<space>`)**:
   - Leader-like menu for pickers, file explorer, LSP symbol pickers, clipboard yank/paste (`space y`, `space p`).
5. **Unimpaired (`[` and `]`)**:
   - `]d` / `[d`: Next / previous diagnostic.
   - `]f` / `[f`: Next / previous function.
   - `]c` / `[c`: Next / previous comment.
   - `]p` / `[p`: Next / previous paragraph.
   - `]space` / `[space`: Add newline below / above without leaving normal mode.

---

## 8. Line Selection & Linewise Operations

- **`x`**: Select the current line (from column 0 through the newline `\n`). If the line is already selected, extends to the next line.
- **`X`**: Extend the selection to line bounds (whole lines).
- **`Alt-x`**: Shrink selection to line bounds.
- **`J`**: Join lines in selection together, collapsing intermediate whitespace and comment tokens into a single space.
- **`Alt-J`**: Join lines and select the inserted joining spaces.

---

## 9. Register & Clipboard Model

- In Vim:
  - Unnamed register `"` is overwritten by almost any `d`, `c`, `x`, `s`.
  - System clipboard requires `"+y` / `"*y`.
- In Helix:
  - Default yank/paste uses `"`.
  - `Space y` / `Space p` yanks and pastes from the system clipboard `+`.
  - `Alt-d` and `Alt-c` are explicit "no-yank" deletion and change operators (deleting into the void register `_`).
  - Registers can store multiple selections as an array of strings. When pasted with multiple cursors, each cursor receives its corresponding string.

---

## 10. How `helix.nvim` Bridges the Gap in Neovim

`helix.nvim` implements:
1. **First-Class Selection Engine (`lua/helix/state.lua`)**:
   - Maintains an array of `Range = { anchor = {row, col}, head = {row, col} }` in 0-based buffer byte/char coordinates.
   - Tracks `primary_index`.
   - Custom normalizer that sorts ranges and merges overlaps.
2. **Buffer Highlight & Virtual Cursor Renderer (`lua/helix/render.lua`)**:
   - Uses Neovim extmarks (`nvim_buf_set_extmark`) with high priority.
   - Highlights selection bodies (`HelixSelection` highlight group).
   - Draws secondary block cursors (`HelixSecondaryCursor`) with virtual text or high-contrast inverse highlights.
   - Keeps Neovim's hardware cursor on the primary selection head.
3. **Modal Input Interception (`lua/helix/modes.lua` & `lua/helix/keymaps.lua`)**:
   - Remaps normal mode keys in buffers where `helix.nvim` is active.
   - Seamlessly transitions between Normal, Select, Insert, and submodes (`g`, `m`, `z`, `<space>`, `[`, `]`).
4. **Multicursor Insert Engine (`lua/helix/insert.lua`)**:
   - Replicates text entered across all cursors simultaneously during Insert mode, handling typing, backspacing, deletions, and Enter indentation.
5. **Full Test Suite & Parity Verifier**:
   - Differential and unit tests asserting exact cursor positions, selection bounds, and text content after operations.

#!/usr/bin/env python3
"""
Fuzz testing framework for helix.nvim vs native Helix.

Randomly generates buffer contents and sequences of Helix operations,
executes them concurrently in headless PTY instances of native Helix (helix)
and Neovim with helix.nvim, and verifies byte-for-byte output equivalence.
"""

import os
import pty
import sys
import time
import select
import signal
import difflib
import random
import argparse
import tempfile

WORDS = [
    "alpha", "beta", "gamma", "delta", "epsilon", "zeta",
    "foo_bar", "baz-qux", "test123", "value", "key",
    "fn", "let", "mut", "struct", "impl", "pub",
    "apple", "banana", "cherry", "date", "elderberry"
]

SYMBOLS = ["(", ")", "[", "]", "{", "}", "\"", "'", ";", ":", ",", ".", "=", "+", "-"]

def generate_random_text(rng, min_lines=2, max_lines=4):
    num_lines = rng.randint(min_lines, max_lines)
    lines = []
    for _ in range(num_lines):
        # Tabs and trailing blanks exercise visual-column handling (vertical
        # motions, duplication, align) which byte columns do not.
        indent = rng.choice(["", "  ", "    ", "\t", "\t  "])
        num_words = rng.randint(2, 6)
        line_words = [rng.choice(WORDS) for _ in range(num_words)]
        if rng.random() < 0.4:
            sym = rng.choice(SYMBOLS)
            idx = rng.randint(0, len(line_words) - 1)
            line_words[idx] = f"{sym}{line_words[idx]}{sym}"
        line = indent + " ".join(line_words)
        if rng.random() < 0.15:
            line += rng.choice([" ", "  ", "\t"])
        lines.append(line)
        if rng.random() < 0.15:
            lines.append("")
    text = "\n".join(lines)
    # Helix writes a final newline; a document without one is still a valid
    # starting point and exercises the end-of-document positions.
    if rng.random() < 0.75:
        text += "\n"
    return text

def generate_random_actions(rng, num_actions=6):
    actions = []
    for _ in range(num_actions):
        choice = rng.randint(1, 40)
        if choice == 1:
            # Word motions
            actions.append(rng.choice(["w", "b", "e", "W", "B", "E"]))
        elif choice == 2:
            # Character motions
            actions.append(rng.choice(["h", "j", "k", "l"]))
        elif choice == 3:
            # Count motions
            count = rng.choice([2, 3])
            motion = rng.choice(["w", "b", "e", "j", "k", "l", "h"])
            actions.append(f"{count}{motion}")
        elif choice == 4:
            # Line selections
            actions.append(rng.choice(["x", "xx", "X", "\x1bx"]))
        elif choice == 5:
            # Selection collapse / flip
            actions.append(rng.choice([";", ",", "\x1b;"]))
        elif choice == 6:
            # Multicursor
            actions.append(rng.choice(["C", "\x1bC"]))
        elif choice == 7:
            # Case transformations
            actions.append(rng.choice(["~", "`", "\x1b`"]))
        elif choice == 8:
            # Deletion
            actions.append("d")
        elif choice == 9:
            # Yank and Paste
            actions.append(rng.choice(["yp", "yP", "p", "P"]))
        elif choice == 10:
            # Replace character
            ch = rng.choice(["#", "$", "Z", "0", "_"])
            actions.append(f"r{ch}")
        elif choice == 11:
            # Change selection and type
            word = rng.choice(["NEW", "X", "val"])
            actions.append(f"c{word}\x1b")
        elif choice == 12:
            # Insert mode typing
            mode = rng.choice(["i", "a", "I", "A"])
            word = rng.choice(["hi_", "ok_", "1_"])
            actions.append(f"{mode}{word}\x1b")
        elif choice == 13:
            # Indent / unindent
            actions.append(rng.choice([">", "<"]))
        elif choice == 14:
            # Join selections
            actions.append("J")
        elif choice == 15:
            # Surround
            pair = rng.choice(["(", "[", "{", "\""])
            actions.append(f"ms{pair}")
        elif choice == 16:
            # Toggle select mode
            actions.append("v")
        elif choice == 17:
            # Replace selection with the yanked text
            actions.append(rng.choice(["yR", "yR", "yyR"]))
        elif choice == 18:
            # Find / till character
            kind = rng.choice(["f", "t", "F", "T"])
            ch = rng.choice(["a", "e", "o", " ", "(", "{", ";", "\""])
            actions.append(f"{kind}{ch}")
        elif choice == 19:
            # Textobjects and match brackets. `md`/`mr` are left out: Helix
            # opens a picker for the surrounding pair there, so plain keys
            # cannot drive them the way the emulator's inline form does.
            actions.append(rng.choice([
                "mi(", "ma(", "mi[", "ma{", "mi\"", "mm",
            ]))
        elif choice == 20:
            # Goto submode
            actions.append(rng.choice(["gh", "gl", "gs", "gg", "ge"]))
        elif choice == 21:
            # Selection ordering / rotation. Alt-( and Alt-) are left out:
            # a terminal parser eats `ESC (` / `ESC )` as ANSI charset
            # designators, so those bytes never reach Neovim's keymaps.
            actions.append(rng.choice([")", "(", ",", "\x1b;", "\x1b:", "\x1b,"]))
        elif choice == 22:
            # Open a line and type, or join with space
            if rng.random() < 0.5:
                mode = rng.choice(["o", "O"])
                actions.append(f"{mode}{rng.choice(['hi_', 'ok_'])}\x1b")
            else:
                actions.append("\x1bJ")
        elif choice == 23:
            # Whole document, line-bound and newline-splitting selections.
            # `\x1b`-prefixed actions are Alt-key chords (Alt-x shrinks to
            # line bounds, Alt-s splits on newlines), not Esc followed by a
            # key; the pty delivers them as a single escape sequence.
            actions.append(rng.choice(["%", "\x1bx", "\x1bs", "\x1b;", "\x1b:", "\x1b,"]))
        elif choice == 24:
            # Named registers
            reg = rng.choice(["a", "b"])
            actions.append(rng.choice([f'"{reg}y', f'"{reg}p', f'"{reg}P', f'"{reg}d', f'"{reg}cNEW\x1b']))
        elif choice == 25:
            # Count prefix on an operator
            n = rng.choice([2, 3])
            actions.append(rng.choice([f"{n}d", f"{n}x", f"{n}J", f"{n}p"]))
        elif choice == 26:
            # Goto line start / end with a selection, then operate
            actions.append(rng.choice(["vgl", "vgh", "vh", "vl", "vj", "vk"]))
        elif choice == 27:
            # Repeat last motion, case switch on a selection
            actions.append(rng.choice(["\x1b.", "v~", "v`", "v\x1b`"]))
        elif choice == 28:
            # Change/delete from select mode, then type
            actions.append(rng.choice(["vd", "vy", "v\x1bd", "vcX\x1b"]))
        elif choice == 29:
            # Trim / align selections. Only plain `_` is used: Helix leaves
            # Alt-_ unbound, and Neovim cannot tell an unbound Alt chord from
            # Esc followed by the plain key (which would trim here).
            actions.append(rng.choice(["_", "&"]))
        elif choice == 30:
            # Multi-cursor duplicate then operate
            actions.append(rng.choice(["CC", "CCl", "Cd", "Cx", "CCd", "CCC"]))
        elif choice == 31:
            # Repeat last insert
            actions.append(".")
        elif choice == 32:
            # Delete / change without yanking
            actions.append(rng.choice(["\x1bd", "\x1bcNEW\x1b"]))
        elif choice == 33:
            # Paragraph textobjects
            actions.append(rng.choice(["mipd", "mapd", "mip", "map"]))
        elif choice == 34:
            # Repeat last insert
            actions.append(".")
        elif choice == 35:
            # Search word and next/prev
            actions.append(rng.choice(["*n", "*N", "*nd"]))
        elif choice == 36:
            # Regex select inside selections
            actions.append(rng.choice(["s[a-z]+\r", "s[0-9]+\r"]))
        elif choice == 37:
            # Regex split
            actions.append(rng.choice(["S \r", "S-\r"]))
        elif choice == 38:
            # Keep / remove regex matches
            actions.append(rng.choice(["Ka\r", "\x1bKa\r", "Ke\r"]))
        elif choice == 39:
            # Forward search with prompt
            actions.append(rng.choice(["/alpha\r", "/fn\r", "/mut\r"]))
        elif choice == 40:
            # Shell pipe
            actions.append(rng.choice(["|rev\r", "|tr a-z A-Z\r"]))

    return actions

def run_in_pty(cmd_args, initial_text, key_sequence):
    f = tempfile.NamedTemporaryFile("w", delete=False)
    f.write(initial_text)
    f.flush()
    f.close()

    # Accept either one string or a list of actions. Sending actions
    # separately (with a short pause) prevents a trailing Esc from being
    # parsed as the prefix of an Alt-<key> chord by native Helix. The pause
    # must stay above Neovim's Esc timeout window (~50ms), otherwise an
    # Alt-<key> action sent right after an Esc is read as two plain keys.
    if isinstance(key_sequence, str):
        actions = [key_sequence]
    else:
        actions = key_sequence
    action_gap = 0.08

    pid, fd = pty.fork()
    if pid == 0:
        os.execlp(cmd_args[0], *cmd_args, f.name)
    else:
        # Initial editor startup wait
        time.sleep(0.3)
        # Send keys
        for action in actions:
            os.write(fd, action.encode("utf-8"))
            time.sleep(action_gap)
        # Save and quit
        os.write(fd, b":w!\r:q!\r")
        # Wait for the editor to actually exit instead of assuming a fixed
        # delay: reading the file before a slow save lands reports the
        # pre-edit content as if the editor had made no changes. Output is
        # drained while waiting so a full pty buffer cannot block the child.
        deadline = time.time() + 3.0
        exited = False
        while time.time() < deadline:
            ready, _, _ = select.select([fd], [], [], 0.02)
            if ready:
                try:
                    if not os.read(fd, 65536):
                        break
                except OSError:
                    break
            done_pid, _ = os.waitpid(pid, os.WNOHANG)
            if done_pid == pid:
                exited = True
                break
        if not exited:
            try:
                os.kill(pid, signal.SIGKILL)
            except OSError:
                pass
            os.waitpid(pid, 0)
        os.close(fd)

    with open(f.name, "r") as fp:
        result = fp.read()
    os.unlink(f.name)
    return result

def run_fuzz_iteration(rng, iter_idx, verbose=False):
    init_text = generate_random_text(rng)
    num_actions = rng.randint(3, 8)
    action_list = generate_random_actions(rng, num_actions)
    key_sequence = "".join(action_list)

    # Always compare against stock Helix: a user keymap in ~/.config/helix could
    # rebind keys and turn every comparison into a false mismatch.
    hx_args = ["helix", "--config", "/dev/null"]
    repo_dir = "/home/mitch/Documents/helix-vim"
    nvim_args = [
        "nvim", "-u", "NONE",
        "-c", f"set rtp^={repo_dir}",
        "-c", "lua require('helix').setup(); require('helix').enable()"
    ]

    hx_out = run_in_pty(hx_args, init_text, action_list)
    nvim_out = run_in_pty(nvim_args, init_text, action_list)

    if hx_out == nvim_out:
        if verbose:
            print(f"  \033[32m✔\033[0m [Iter {iter_idx}] {repr(key_sequence)}")
        return True, None
    else:
        diff = difflib.unified_diff(
            hx_out.splitlines(keepends=True),
            nvim_out.splitlines(keepends=True),
            fromfile="Helix",
            tofile="Neovim",
        )
        diff_str = "".join(diff)
        error_info = {
            "iter": iter_idx,
            "actions": action_list,
            "key_sequence": key_sequence,
            "init_text": init_text,
            "hx_out": hx_out,
            "nvim_out": nvim_out,
            "diff": diff_str,
        }
        return False, error_info

def main():
    parser = argparse.ArgumentParser(description="Differential fuzzer for helix.nvim")
    parser.add_argument("--iterations", type=int, default=30, help="Number of fuzz iterations")
    parser.add_argument("--seed", type=int, default=None, help="Random seed for reproducibility")
    parser.add_argument("--verbose", action="store_true", help="Print each test case")
    args = parser.parse_args()

    seed = args.seed if args.seed is not None else random.randint(100000, 999999)
    rng = random.Random(seed)

    print(f"\033[1;34m=== Helix.nvim Differential Fuzzer ===\033[0m")
    print(f"Seed: {seed} | Iterations: {args.iterations}")

    passed = 0
    failed = 0

    for i in range(1, args.iterations + 1):
        ok, err = run_fuzz_iteration(rng, i, verbose=args.verbose)
        if ok:
            passed += 1
            if not args.verbose:
                sys.stdout.write(".")
                sys.stdout.flush()
        else:
            failed += 1
            print(f"\n\n\033[1;31m✖ Mismatch at iteration {i}!\033[0m")
            print(f"Keys: {repr(err['key_sequence'])}")
            print(f"Actions: {err['actions']}")
            print("--- Initial Text ---")
            print(err["init_text"])
            print("--- Diff (Helix vs Neovim) ---")
            print(err["diff"])
            print(f"Reproduce with: python3 tests/fuzz_test.py --seed {seed} --iterations {i}")
            sys.exit(1)

    print(f"\n\n\033[32m✔ All {passed} fuzz iterations PASSED with identical state!\033[0m")
    print(f"Reproduce seed: {seed}")

if __name__ == "__main__":
    main()

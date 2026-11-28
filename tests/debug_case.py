#!/usr/bin/env python3
"""Ad-hoc reproduction helper: run one keylist in both editors and show state."""
import sys
sys.path.insert(0, __import__("os").path.dirname(__file__))
import fuzz_test


def main():
    init = sys.argv[1].encode().decode("unicode_escape")
    keys = sys.argv[2].encode().decode("unicode_escape")
    # split into single-char actions except explicit escape sequences
    actions = []
    i = 0
    while i < len(keys):
        if keys[i] == "\x1b" and i + 1 < len(keys):
            actions.append(keys[i:i + 2])
            i += 2
        else:
            actions.append(keys[i])
            i += 1
    hx = fuzz_test.run_in_pty(["helix"], init, actions)
    nv = fuzz_test.run_in_pty(
        ["nvim", "-u", "NONE",
         "-c", "set rtp^=/home/mitch/Documents/helix-vim",
         "-c", "lua require('helix').setup(); require('helix').enable()"],
        init, actions)
    print("--- init ---")
    print(repr(init))
    print("--- actions ---", actions)
    print("--- helix ---")
    print(repr(hx))
    print("--- nvim ---")
    print(repr(nv))
    print("MATCH" if hx == nv else "DIFF")


if __name__ == "__main__":
    main()

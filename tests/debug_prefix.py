#!/usr/bin/env python3
"""Compare helix vs helix.nvim at every prefix of an action list."""
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import fuzz_test

NVIM = ["nvim", "-u", "NONE",
        "-c", "set rtp^=/home/mitch/Documents/helix-vim",
        "-c", "lua require('helix').setup(); require('helix').enable()"]


def main():
    init = sys.argv[1].encode().decode("unicode_escape")
    actions = [a.encode().decode("unicode_escape") for a in sys.argv[2:]]
    for n in range(1, len(actions) + 1):
        hx = fuzz_test.run_in_pty(["helix"], init, actions[:n])
        nv = fuzz_test.run_in_pty(NVIM, init, actions[:n])
        status = "ok  " if hx == nv else "DIFF"
        print(f"{status} prefix {n} {actions[:n]}")
        if hx != nv:
            print(f"   helix: {hx!r}")
            print(f"   nvim : {nv!r}")
            break


if __name__ == "__main__":
    main()

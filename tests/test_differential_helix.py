#!/usr/bin/env python3
import pty
import os
import time
import tempfile
import sys

def split_actions(key_sequence):
    if isinstance(key_sequence, list):
        return key_sequence
    actions = []
    i = 0
    while i < len(key_sequence):
        if key_sequence[i] == "\x1b":
            actions.append("\x1b")
            i += 1
        else:
            actions.append(key_sequence[i])
            i += 1
    return actions

def run_helix(initial_text, key_sequence):
    f = tempfile.NamedTemporaryFile("w", delete=False)
    f.write(initial_text)
    f.flush()
    f.close()

    actions = split_actions(key_sequence)

    pid, fd = pty.fork()
    if pid == 0:
        # Compare against stock Helix keybindings (a user config could rebind keys).
        os.execlp("helix", "helix", "--config", "/dev/null", f.name)
    else:
        time.sleep(0.3)
        for a in actions:
            os.write(fd, a.encode("utf-8"))
            if a == "\x1b":
                time.sleep(0.08)
        # Give the editor time to see a trailing Esc as Esc instead of as the
        # prefix of an Alt-<key> chord with the ':' that starts the save command.
        time.sleep(0.12)
        os.write(fd, b":w\r:q\r")
        time.sleep(0.3)
        os.close(fd)
        os.waitpid(pid, 0)

    with open(f.name, "r") as fp:
        result = fp.read()
    os.unlink(f.name)
    return result

def run_nvim(initial_text, key_sequence):
    f = tempfile.NamedTemporaryFile("w", delete=False)
    f.write(initial_text)
    f.flush()
    f.close()

    actions = split_actions(key_sequence)

    pid, fd = pty.fork()
    if pid == 0:
        repo_dir = "/home/mitch/Documents/helix-vim"
        os.execlp(
            "nvim", "nvim", "-u", "NONE",
            "-c", f"set rtp^={repo_dir}",
            "-c", "lua require('helix').setup(); require('helix').enable()",
            f.name
        )
    else:
        time.sleep(0.3)
        for a in actions:
            os.write(fd, a.encode("utf-8"))
            if a == "\x1b":
                time.sleep(0.08)
        # Same Esc-timeout allowance as in run_helix.
        time.sleep(0.12)
        os.write(fd, b":w\r:q\r")
        time.sleep(0.3)
        os.close(fd)
        os.waitpid(pid, 0)

    with open(f.name, "r") as fp:
        result = fp.read()
    os.unlink(f.name)
    return result

def main():
    test_cases = [
        ("Word select & delete (wd)", "hello world\nfoo bar\n", "wd"),
        ("Single line select & delete (xd)", "line 1\nline 2\nline 3\n", "xd"),
        ("Multi-line extend & delete (xxd)", "line 1\nline 2\nline 3\n", "xxd"),
        ("Change word (cNEW<Esc>)", "hello world\n", "cNEW\x1b"),
        ("Replace char (r#)", "hello world\n", "r#"),
        ("Toggle case (~)", "hello world\n", "~"),
        ("Count word motion (2wd)", "one two three four\n", "2wd"),
        ("Word end motion & delete (ed)", "hello world\n", "ed"),
        ("Long word motion (Wd)", "foo-bar_baz extra\n", "Wd"),
        ("Yank and Paste after (yp)", "hello world\n", "yp"),
        ("Surround with pair (wms()", "hello world\n", "wms("),
        ("Surround delete (wms(md()", "hello world\n", "wms(md("),
        ("Surround replace (wms(mr({)", "hello world\n", "wms(mr({"),
        ("Paragraph inside delete (mipd)", "para 1\npara 2\n\npara 3\n", "mipd"),
        ("Paragraph around delete (mapd)", "para 1\npara 2\n\npara 3\n", "mapd"),
        ("Repeat last insert (.)", "foo\nbar\n", "iX\x1bj."),
        ("Goto window top (jgt)", "line 1\nline 2\nline 3\n", "jgtd"),
        ("Search count motion (2nd)", "a 1\na 2\na 3\na 4\na 5\n", "/a\r2nd"),
    ]

    print("\033[1;34m=== Differential Testing: Native Helix vs helix.nvim ===\033[0m")
    passed = 0
    failed = 0

    for name, init_text, keys in test_cases:
        hx_out = run_helix(init_text, keys)
        nvim_out = run_nvim(init_text, keys)

        if hx_out == nvim_out:
            print(f"  \033[32m✔\033[0m {name}")
            passed += 1
        else:
            print(f"  \033[31m✖\033[0m {name}")
            print(f"    Expected (Helix): {repr(hx_out)}")
            print(f"    Actual   (Nvim):  {repr(nvim_out)}")
            failed += 1

    print("\n" + "=" * 50)
    print(f"Differential Summary: \033[32m{passed} passed\033[0m, \033[31m{failed} failed\033[0m, {len(test_cases)} total")
    print("=" * 50)

    if failed > 0:
        sys.exit(1)

if __name__ == "__main__":
    main()

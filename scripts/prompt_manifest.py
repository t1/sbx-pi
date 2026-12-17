#!/usr/bin/env python3
"""Checkbox TUI for picking default pi packages.

Usage: prompt_manifest.py <pi-ref> [<pi-ref> ...]

All options start pre-checked ([x]). Keys: up/down move the cursor,
space toggles, return confirms, esc cancels. On confirm the selected refs
are printed to stdout, one per line (exit 0). On cancel: exit 2, no output.
Stdlib only (curses).
"""
import curses
import sys

ESC = 27


def main(stdscr, options):
    curses.curs_set(0)
    stdscr.keypad(True)
    cur = 0
    checked = [True] * len(options)
    while True:
        stdscr.clear()
        stdscr.addstr(0, 0, "Include default packages?  up/down: move  space: toggle  return: ok  esc: cancel")
        for i, opt in enumerate(options):
            mark = "x" if checked[i] else " "
            attr = curses.A_REVERSE if i == cur else curses.A_NORMAL
            stdscr.addstr(2 + i, 0, f" [{mark}] {opt}", attr)
        stdscr.refresh()
        ch = stdscr.getch()
        if ch == curses.KEY_UP:
            cur = (cur - 1) % len(options)
        elif ch == curses.KEY_DOWN:
            cur = (cur + 1) % len(options)
        elif ch == ord(" "):
            checked[cur] = not checked[cur]
        elif ch in (curses.KEY_ENTER, 10, 13):
            return [opt for opt, on in zip(options, checked) if on]
        elif ch == ESC:
            return None


if __name__ == "__main__":
    options = sys.argv[1:]
    if not options:
        sys.exit(2)
    try:
        selected = curses.wrapper(main, options)
    except KeyboardInterrupt:
        sys.exit(2)  # Ctrl+C = cancel (wrapper's finally restores the terminal)
    if selected is None:
        sys.exit(2)
    for ref in selected:
        print(ref)

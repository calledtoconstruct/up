# Desk modes: a workspace on every screen

Up Linux uses i3 and xrandr. Three desk modes are stored in `~/.config/up/desk-mode`: `together` (the default), `each`, and `list`. Active outputs are the ones i3 reports with `active` not false. Inactive names such as `xroot-0` take no workspace numbers. Primary outputs come first. Together and Each screen number a screen's stations as `index * 10 + station`, station 1 through that screen's count (1 to 10). One list numbers workspaces in that same output order, using each screen's count from `~/.config/up/desk-counts` (default 10).

## What the user sees

A second screen is a desktop: it has the UpQuick bar and a workspace. It is not a bare wallpaper with nowhere to put a window.

Keys, already bound:

- Super+1 through Super+0 run `up-desk switch N`.
- Super+Shift+1 through Super+Shift+0 run `up-desk move N`.
- Super+Shift+Control+Left, Right, Up, and Down run `up-desk carry` with `left`, `right`, `above`, or `below`.

Those three commands already follow the mode. This spec adds the two commands that were still missing.

## Seat

`up-desk seat` runs once at session start from i3 `exec`, not `exec_always`. A reload must not jump back to the first station.

It places one workspace on every active output and does not restart i3 or call xrandr.

- Together and Each screen: station 1 on every output (`index * 10 + 1`).
- One list: the first number that output owns.

The output that currently has the focused workspace is commanded last, so focus stays there. When nothing is focused, the first output in `up-desk`'s output order is last.

## Show

`up-desk show OUTPUT NUMBER` is how a screen's bar activates a workspace. NUMBER is 1 through 100. OUTPUT is an active output name. A bad name, an unknown output, or a number outside 1 through 100 is an error. A number that mode cannot place exits 0 and sends no i3 command.

- Together: station is `((NUMBER - 1) % 10) + 1`. Show that station on every output whose count includes it. OUTPUT's command is last, so the click focuses that screen even when the keyboard was on another screen.
- Each screen: if NUMBER is inside OUTPUT's own block (`index * 10 + 1` through `index * 10 + count`), use NUMBER. Otherwise if NUMBER is 1 through that output's count, use `index * 10 + NUMBER`. No other output is commanded.
- One list: NUMBER is a global workspace. Place it on the output that owns it. The OUTPUT argument does not move it onto a different screen.

## Bar

Each connected screen runs its own UpQuick, with `MONITOR` set to that output. A click or a scroll on a workspace chip of a pinned bar runs `up-desk show MONITOR INDEX`, where INDEX is that chip's i3 workspace number. An unpinned bar keeps focusing the workspace by its i3 name. The spawn is not a shell.

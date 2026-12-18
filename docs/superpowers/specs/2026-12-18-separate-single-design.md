# Separate and Single

This replaces Together, Each screen, and One list. Up Linux still uses i3 and xrandr. Two modes are stored in `~/.config/up/desk-mode`: `separate` (the default) and `single`.

A name belongs to a workspace number. It stays with that number in both modes and on every monitor.

## What you see

**Separate.** Every monitor has workspaces 1 through 9. The bar on that monitor lists 1 through 9. The highlighted number is the one that monitor is showing. Two monitors can both be on 3.

**Single.** There is one pool, 1 through 9, shared by the monitors. At the start it is divided as evenly as it can be. Earlier monitors, primary first, get the extra workspace. Two monitors start as 1–5 and 6–9. Three start as 1–3, 4–6, and 7–9. Four start as 3, 2, 2, 2. One monitor gets all nine. Day to day, each bar lists only the workspaces on that monitor.

**Edit mode.** Double-click a workspace chip, or press and hold it, to enter edit mode. Every bar enters together. Escape leaves edit mode and keeps the names and the split. The gesture that opens edit mode does not also switch to that workspace. While editing, a click on a chip selects it for a name and does not switch. The scroll wheel does nothing.

In Separate, edit mode is names only. Each bar still shows its own 1 through 9.

In Single, every bar shows the full 1 through 9 with a divider between the groups. Two monitors have one divider. Three have two. Dragging a divider trades workspaces between the two monitors that share it. A monitor keeps at least one workspace. The open windows go with the workspace. The split is remembered.

A chip shows the number, then a short name when it has one: `3 Mail`. The name is typed while that chip is selected. Enter saves it and stays in edit mode. Escape throws away unsaved typing and leaves edit mode.

The Display card offers Separate and Single. Choosing one applies it immediately. Place, role, and scale stay. The plus and minus for a workspace count are gone. The divider is how Single is divided. Separate is always nine per monitor.

## Keys

Already bound, and they stay bound, for 1 through 9:

- Super+N runs `up-desk switch N`. It shows that workspace and does not take a window along.
- Super+Shift+N runs `up-desk move N`. It takes the focused window there, then shows it.
- Super+Shift+Control+Left, Right, Up, and Down run `up-desk carry` with `left`, `right`, `above`, or `below`.

Super+0 and Super+Shift+0 no longer pick a workspace.

Separate: switch and move stay on the monitor that has the keyboard. Station 2 on the second monitor is that monitor's own 2. Carry puts the window on workspace 1 of the monitor in that direction and follows it there.

Single: switch and move go to that number on whichever monitor owns it, and the view follows. Carry puts the window on the first workspace of the monitor in that direction and follows it. That first workspace is whatever number the split gave that monitor.

A carry direction with no neighbor falls back to an i3 move in that direction.

## Migration

Reading the mode file:

- `separate`, `together`, `each`, empty, and anything else are Separate.
- `single` and `list` are Single.

Reading does not rewrite the file. Saving a mode writes only `separate` or `single`. `up-desk mode` rejects every other word.

A desk that was Each screen or Together becomes Separate. One list becomes Single and uses the even split, not the old per-screen counts.

## Commands

Inactive outputs, including `xroot-0`, take no numbers. Primary outputs come first. Output names use the existing `name_ok` rule.

Separate keeps a unique i3 number per screen: `index * 10 + station`, station 1 through 9. The first monitor uses 1–9. The second uses 11–19. The bar and the keys still say 1–9. This is how two monitors can both show 3. i3 workspace names stay the numbers. The bar paints the name from the names file.

Single uses i3 numbers 1 through 9. Each number sits on one monitor.

`up-desk seat` runs once at session start from i3 `exec`, not `exec_always`. It does not restart i3 or call xrandr. The focused output is commanded last.

- Separate: station 1 on every output (`index * 10 + 1`).
- Single: the first number that output owns.

`up-desk show OUTPUT NUMBER` is how a bar activates a workspace. NUMBER outside 1 through 100, or an output that fails `name_ok` or is not active, is an error. A number the mode cannot place exits 0 and sends no i3 command.

- Separate: a number inside that output's block (`index * 10 + 1` through `index * 10 + 9`) is used as itself. A number 1 through 9 becomes `index * 10 + NUMBER`. No other output is commanded.
- Single: NUMBER 1 through 9 goes to the output that owns it. OUTPUT must be active and does not move the number onto a different screen.

`up-desk split C1 C2 ...` saves the Single groups. There is one count per active output, each count is at least 1, and the counts sum to 9. Anything else is an error and does not change the file. On success, each workspace whose monitor changed is moved with `workspace number N; move workspace to output NAME`, in number order, and the previously focused workspace is shown again last. If nothing changed owner, no i3 command is sent. The file is `~/.config/up/desk-split`, one line of counts. A missing file, or a file whose count of numbers is not the count of active outputs, means the even split above. That computed split is not written until a split command succeeds.

More than nine active outputs in Single: the first nine get one workspace each, and the rest get none. `split` is an error in that case, because a count of 0 is not allowed. Separate allows ten outputs (indexes 0 through 9, i3 numbers through 99).

`up-desk name N TEXT` saves the name of number N. N is 1 through 9. TEXT is optional. Empty text, or text that is only spaces, clears the name. Otherwise TEXT is trimmed, at most 24 characters, and each character is a letter, a digit, a space, or a hyphen. Anything else is an error and does not change the file. The file is `~/.config/up/desk-names`, lines of `N TEXT`, one per named number, numbers ascending. The command does not talk to i3. The same file is used in both modes.

`up-desk count` may remain. Separate and Single ignore `desk-counts`.

## Bar

Each connected screen runs its own UpQuick, with `MONITOR` set to that output. A normal click or scroll on a workspace chip runs `up-desk show MONITOR INDEX`. INDEX is the chip's i3 number. The spawn is not a shell.

A workspace with no windows is slightly dimmed. That includes a number the bar paints before i3 has created it. A workspace that has a window uses the normal text color. The workspace this screen is showing keeps its highlight. When that one is empty, the highlight is the accent blended 30 percent toward the bar background. An empty chip that is not showing uses text blended 55 percent toward the bar background. Urgent chips stay urgent. Occupancy comes from the i3 tree: a workspace is occupied when any descendant has an X window. Opening, closing, or moving a window updates the chips.

Edit mode is the file `~/.config/up/desk-editing`. It contains `1` while editing and is removed on Escape. Bars notice it the same way they notice a mode change.

A second press on the same chip within 400ms, without the pointer leaving that chip, enters edit mode. A press held 500ms on the same chip, without the pointer leaving it, also enters edit mode. The release after that hold does not switch.

The bar that was clicked takes the keyboard. Letters, digits, spaces, and hyphens append to the draft. Backspace removes the last character. A draft longer than 24 characters, or a character outside that set, is ignored. Enter runs `up-desk name N DRAFT` and leaves the draft clear, still in edit mode. Escape drops the draft and leaves edit mode.

In Single edit mode, a divider is a mark between groups. Dragging it previews the new groups. Releasing it runs `up-desk split` with the new counts. The preview uses the same clamp as the command: the two groups that share the divider stay at least 1, and the other groups stay put.

## Non-goals

Together is not a third mode. The bar does not rename i3 workspaces. This work does not install the result onto a guest and does not push.

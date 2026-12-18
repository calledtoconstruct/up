# Desk Modes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give every connected screen a workspace at login, and make a bar click follow Together, Each screen, or One list.

**Architecture:** `up-desk seat` and `up-desk show` live in the existing desk script. i3 starts `seat` once. A pinned UpQuick bar spawns `show` with its monitor name and the chip's workspace number. Switch, move, and carry stay as they are.

**Tech Stack:** bash, i3-msg, xrandr, C++17, Qt is not added to the row test.

**Spec:** `docs/superpowers/specs/2026-12-18-desk-modes.md`

## Global Constraints

- Modes are exactly `together`, `each`, and `list`. Missing or unknown mode is `together`.
- Inactive i3 outputs, including `xroot-0`, are skipped. Primary outputs come first.
- Together and Each screen use `index * 10 + station`. Station and count are 1 through 10.
- One list walks outputs in that order and consumes each count from `desk-counts`, default 10.
- Super+number stays `up-desk switch`. Super+Shift+number stays `up-desk move`. Super+Shift+Control+arrow stays `up-desk carry`.
- `seat` is i3 `exec`, never `exec_always`.
- `show` numbers are 1 through 100. Output names use the existing `name_ok` rule.
- Do not push, and do not run bootstrap.sh, install.sh, install-unattended.sh, setup.sh, or an image build.
- Do not commit qmake output, object files, or binaries.
- Tests talk to the fake `i3-msg` and `xrandr` already in `tests/host/desk.sh`. Clear `I3_LOG` before each new assertion.
- A bad argument exits non-zero. A number the mode cannot place exits 0 and writes no i3 command.

## Review Focus

- An inactive output must not receive a workspace or consume a list number. The existing fake `get_outputs` includes inactive `xroot-0`; seat and show tests keep asserting only HDMI-1 and eDP-1.
- One list seat with counts 2 and 2 must place workspace 3 on eDP-1, not workspace 11.
- Each screen `show` must not mention the other output.
- Together `show` of eDP-1 must command eDP-1 last, even though the fake focused workspace is on HDMI-1.
- A pinned bar passes the monitor name and the chip index. An empty pin does not build a desk argv.

---

### Task 1: Seat a workspace on every screen

**Files:**
- Modify: `bin/up-desk`
- Modify: `configs/i3/config`
- Test: `tests/host/desk.sh`

**Interfaces:**
- Consumes: `read_mode`, `i3_outputs`, `focused_output`, `count_of`, `name_ok`
- Produces: `up-desk seat` with no arguments. Usage string includes `seat`.

- [ ] **Step 1: Write the failing test**

Append to `tests/host/desk.sh` before `echo "desk: OK"`:

```bash
bash "$ROOT/bin/up-desk" mode together
: >"$I3_LOG"
: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" seat
seat_other=$(sed -n '1p' "$I3_LOG")
seat_home=$(sed -n '2p' "$I3_LOG")
[ "$seat_other" = "workspace number 11; move workspace to output eDP-1" ] \
    || fail "together seat missed the other screen: $seat_other"
[ "$seat_home" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "together seat did not finish on the focused screen: $seat_home"
[ "$(wc -l <"$I3_LOG")" -eq 2 ] || fail "together seat moved an extra screen"
grep -F restart "$I3_LOG" >/dev/null && fail "seat restarted i3"
[ ! -s "$XRANDR_LOG" ] || fail "seat called xrandr"

bash "$ROOT/bin/up-desk" mode each
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" seat
each_seat=$(sed -n '1p' "$I3_LOG")
[ "$each_seat" = "workspace number 11; move workspace to output eDP-1" ] \
    || fail "each screen seat used the shared list: $each_seat"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "each screen seat skipped the focused screen"

bash "$ROOT/bin/up-desk" mode list
printf 'HDMI-1 2\neDP-1 2\n' >"$cfg/desk-counts"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" seat
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 3; move workspace to output eDP-1" ] \
    || fail "one list seat did not give eDP-1 its first number: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "one list seat did not give HDMI-1 workspace 1"

if bash "$ROOT/bin/up-desk" seat extra >/dev/null 2>&1; then
    fail "seat accepted an extra argument"
fi
grep -F 'exec --no-startup-id /usr/local/bin/up-desk seat' "$ROOT/configs/i3/config" >/dev/null \
    || fail "i3 does not seat screens at login"
if grep -F 'exec_always --no-startup-id /usr/local/bin/up-desk seat' "$ROOT/configs/i3/config" >/dev/null; then
    fail "a reload would jump back to the first station"
fi
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `bash tests/host/desk.sh`

Expected: FAIL because `seat` is not a command.

- [ ] **Step 3: Implement `seat` in `bin/up-desk`**

Add `seat_workspaces` and the `seat` arm. No arguments. Together and Each screen place `index * 10 + 1` when that screen's count is at least 1. One list places `owned_start` for that output (add `owned_start` only if this file does not already have it). Command the focused output last. Do not call xrandr and do not restart i3.

In `configs/i3/config`, next to the existing `exec_always` launch.sh line, add:

```
exec --no-startup-id /usr/local/bin/up-desk seat
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `bash tests/host/desk.sh`

Expected: the last line is `desk: OK`.

- [ ] **Step 5: Commit**

```bash
git add bin/up-desk configs/i3/config tests/host/desk.sh
git commit -m "$(cat <<'EOF'
Place a workspace on every screen when the session starts.

A second display otherwise stays on the wallpaper, with nowhere for a window to land.
EOF
)"
```

---

### Task 2: Show a workspace the way the mode requires

**Files:**
- Modify: `bin/up-desk`
- Test: `tests/host/desk.sh`

**Interfaces:**
- Consumes: `read_mode`, `i3_outputs`, `count_of`, `output_index`, `owned_start`, `name_ok`
- Produces: `up-desk show OUTPUT NUMBER`. OUTPUT is an active output name. NUMBER is 1 through 100. Usage string includes `show` and still includes `seat`.

- [ ] **Step 1: Write the failing test**

Append to `tests/host/desk.sh` before `echo "desk: OK"`:

```bash
rm -f "$cfg/desk-counts"
bash "$ROOT/bin/up-desk" mode together
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show eDP-1 12
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 2; move workspace to output HDMI-1" ] \
    || fail "together show did not move the other screen to that station: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 12; move workspace to output eDP-1" ] \
    || fail "together show did not finish on the clicked screen: $(sed -n '2p' "$I3_LOG")"

bash "$ROOT/bin/up-desk" mode each
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show eDP-1 15
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 15; move workspace to output eDP-1" ] \
    || fail "each screen show ignored that screen's workspace: $(sed -n '1p' "$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 1 ] || fail "each screen show moved another display"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show eDP-1 2
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 12; move workspace to output eDP-1" ] \
    || fail "each screen show did not treat 2 as that screen's station: $(sed -n '1p' "$I3_LOG")"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show HDMI-1 12
[ ! -s "$I3_LOG" ] || fail "each screen show placed another screen's number on HDMI-1: $(cat "$I3_LOG")"

bash "$ROOT/bin/up-desk" mode list
printf 'HDMI-1 2\neDP-1 2\n' >"$cfg/desk-counts"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show HDMI-1 3
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 3; move workspace to output eDP-1" ] \
    || fail "one list show did not use the screen that owns 3: $(sed -n '1p' "$I3_LOG")"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show HDMI-1 5
[ ! -s "$I3_LOG" ] || fail "one list show invented a workspace: $(cat "$I3_LOG")"

if bash "$ROOT/bin/up-desk" show --bad 1 >/dev/null 2>&1; then
    fail "show accepted a bad output"
fi
if bash "$ROOT/bin/up-desk" show HDMI-1 0 >/dev/null 2>&1; then
    fail "show accepted workspace 0"
fi
if bash "$ROOT/bin/up-desk" show HDMI-1 101 >/dev/null 2>&1; then
    fail "show accepted workspace 101"
fi
if bash "$ROOT/bin/up-desk" show DP-9 1 >/dev/null 2>&1; then
    fail "show accepted an output i3 does not have"
fi
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `bash tests/host/desk.sh`

Expected: FAIL because `show` is not a command.

- [ ] **Step 3: Implement `show_workspace` in `bin/up-desk`**

Together uses station `((NUMBER - 1) % 10) + 1` and commands OUTPUT last. Skip an output whose count is below that station. If OUTPUT itself cannot show the station, send nothing.

Each screen commands only OUTPUT. A NUMBER inside that output's block is used as itself. A NUMBER from 1 through the count becomes `index * 10 + NUMBER`. Anything else sends nothing.

One list places NUMBER on the output that owns it, ignoring OUTPUT for the destination. An unowned number sends nothing.

- [ ] **Step 4: Run the test to verify it passes**

Run: `bash tests/host/desk.sh`

Expected: the last line is `desk: OK`.

- [ ] **Step 5: Commit**

```bash
git add bin/up-desk tests/host/desk.sh
git commit -m "$(cat <<'EOF'
Activate a workspace from the screen that was clicked.

Together moves every screen to that station, Each screen stays on its own, and One list follows the number's owner.
EOF
)"
```

---

### Task 3: The pinned bar uses show

**Files:**
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/data/actions.h`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/data/actions.cc`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/data/i3.h`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/data/i3.cc`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/bar/layout.h`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/bar/controller.h`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/bar/controller.cc`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/bar/bar.cc`
- Test: `/home/joseph/code/worktrees/upquick-desk-modes/tests/row/row_test.cc`

**Interfaces:**
- Consumes: `up-desk show OUTPUT NUMBER` from Task 2. Argv is exactly `/usr/local/bin/up-desk`, `show`, the output name, and the decimal index with no leading zeros.
- Produces: `workspace_show_argv(output, index) -> std::vector<std::string>`, empty unless index is 1 through 100 and output is non-empty. `ActionRunner::show_workspace(output, index) -> bool`. `workspace_scroll_index(workspaces, direction) -> int`, 0 when there is nothing to select. `BarActions::focus_workspace(name, index)`.

- [ ] **Step 1: Write the failing test**

In `tests/row/row_test.cc`, next to the existing `workspace_scroll_name(workspaces, 1)` assertion that expects `"web"`:

```cpp
expect_int(workspace_scroll_index(workspaces, 1), 3, "next workspace index", __LINE__);
expect_int(workspace_scroll_index(workspaces, -1), 10, "wrap to workspace 10", __LINE__);
const std::vector<std::string> shown = workspace_show_argv("Virtual-2", 12);
expect_int(static_cast<int>(shown.size()), 4, "show argv", __LINE__);
expect_str(shown[0], "/usr/local/bin/up-desk", "desk program", __LINE__);
expect_str(shown[1], "show", "show command", __LINE__);
expect_str(shown[2], "Virtual-2", "clicked screen", __LINE__);
expect_str(shown[3], "12", "workspace number", __LINE__);
expect(workspace_show_argv("", 12).empty(), "an unpinned bar does not call up-desk", __LINE__);
expect(workspace_show_argv("Virtual-2", 0).empty(), "index 0 is not a workspace", __LINE__);
expect(workspace_show_argv("Virtual-2", 101).empty(), "index 101 is not a workspace", __LINE__);
ActionRunner desk;
desk.hook = [](const std::vector<std::string> &, void *) {};
expect(desk.show_workspace("Virtual-2", 12), "pinned show is recorded", __LINE__);
expect_int(desk.posix_spawns, 0, "the hook does not spawn", __LINE__);
expect_int(static_cast<int>(desk.recorded.size()), 1, "one show command", __LINE__);
expect_str(desk.recorded[0][2], "Virtual-2", "recorded screen", __LINE__);
expect(!desk.show_workspace("", 12), "empty pin is not a desk command", __LINE__);
```

Include the header that declares `workspace_show_argv` if this file does not already include it.

- [ ] **Step 2: Run the test to verify it fails**

Run from `/home/joseph/code/worktrees/upquick-desk-modes`:

```bash
rm -rf /tmp/upquick-rel-row
mkdir -p /tmp/upquick-rel-row
qmake6 tests/row/row.pro -o /tmp/upquick-rel-row/Makefile
make -C /tmp/upquick-rel-row -j"$(nproc)" row_test
/tmp/upquick-rel-row/row_test
```

Expected: FAIL to compile because `workspace_scroll_index` and `workspace_show_argv` are not declared.

- [ ] **Step 3: Implement the argv, the scroll index, and the click**

`workspace_scroll_index` uses the same workspace `workspace_scroll_name` would return, and returns that workspace's `index`.

`ActionRunner::show_workspace` records the argv and uses the same hook-or-spawn path as `run`. A hook set means do not spawn. Spawn with the existing `spawn_no_shell`. No shell.

`BarActions::focus_workspace` takes the name and the index. `bar.cc` passes `workspace_name` and `workspace_index`. The controller calls `actions_.show_workspace(pin_, index)` and, when that returns false, focuses `name` through i3 as it does today.

Scroll on a pinned bar uses `workspace_scroll_index` on the workspaces already filtered to `pin_`, then `show_workspace`. An unpinned bar keeps the current name focus.

- [ ] **Step 4: Run the test to verify it passes**

Same commands as Step 2.

Expected: the last line is `upquick: row_test ok`.

- [ ] **Step 5: Commit**

In `/home/joseph/code/worktrees/upquick-desk-modes` only:

```bash
git add src/data/actions.h src/data/actions.cc src/data/i3.h src/data/i3.cc \
  src/bar/layout.h src/bar/controller.h src/bar/controller.cc src/bar/bar.cc \
  tests/row/row_test.cc
git commit -m "$(cat <<'EOF'
Open a workspace from the bar with the desk mode's own rule.

A click on the second screen asks up-desk to show that screen, instead of focusing a workspace by name and leaving the other mode behind.
EOF
)"
```

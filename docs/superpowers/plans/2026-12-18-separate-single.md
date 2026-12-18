# Separate and Single Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace Together, Each screen, and One list with Separate and Single, and let a bar edit name a workspace number and, in Single, move the divider.

**Architecture:** `bin/up-desk` owns the mode, the split, the names, and every i3 command. UpQuick reads those files through `attach_desk`, paints the chips, and spawns `show`, `split`, and `name`. Separate still uses `index * 10 + station` so two monitors can both show 3. Single uses i3 numbers 1 through 9.

**Tech Stack:** bash, i3-msg, xrandr, C++17, Qt. The row test stays offscreen and does not link the controller.

**Spec:** `docs/superpowers/specs/2026-12-18-separate-single-design.md`

## Global Constraints

- Modes stored are exactly `separate` and `single`. Reading maps `together`, `each`, empty, and unknown to Separate, and `list` to Single. Reading does not rewrite the file.
- Inactive i3 outputs, including `xroot-0`, are skipped. Primary outputs come first.
- Separate uses `index * 10 + station` for station 1 through 9. Single uses numbers 1 through 9.
- A name belongs to the number 1 through 9 in `~/.config/up/desk-names`. It does not depend on mode or monitor, and it does not rename the i3 workspace.
- Even split: base is `9 / n`, remainder `9 % n`, and the first remainder outputs get one extra. Two outputs are `5 4`. Three are `3 3 3`.
- `split` counts are each at least 1 and sum to 9, one per active output. A divider only changes the two groups it sits between.
- Super+1 through Super+9 stay `up-desk switch`. Super+Shift+1 through Super+Shift+9 stay `up-desk move`. Super+Shift+Control+arrows stay `up-desk carry`. Super+0 and Super+Shift+0 are removed.
- `seat` is i3 `exec`, never `exec_always`.
- `show` numbers are 1 through 100. Output names use the existing `name_ok` rule.
- Double-click is a second press on the same chip within 400ms. Long-press is 500ms on the same chip. Neither also switches. Enter saves a name and stays in edit mode. Escape drops unsaved typing and leaves edit mode.
- Name text is trimmed, at most 24 characters, and each character is a letter, a digit, a space, or a hyphen. Empty text clears the name.
- Do not push, and do not run bootstrap.sh, install.sh, install-unattended.sh, setup.sh, or an image build.
- Do not commit qmake output, object files, or binaries.
- Work in `/home/joseph/code/worktrees/up-desk-modes` and `/home/joseph/code/worktrees/upquick-desk-modes`. Do not edit `/home/joseph/code/up` or `/home/joseph/code/upquick`.
- Host tests use the fake `i3-msg` and `xrandr` in `tests/host/desk.sh`. Clear `I3_LOG` before each new assertion.
- A bad argument exits non-zero. A number the mode cannot place exits 0 and writes no i3 command.
- The row test's success line is `upquick: row_test ok`.
- An empty workspace chip is dimmed. Text blends 55 percent toward the bar background. The showing chip keeps its highlight, and an empty showing chip blends the accent 30 percent toward the bar background. Urgent chips stay urgent. A number i3 has not created is empty. A workspace is occupied when the i3 tree has a descendant with an X window.

## Review Focus

- A name saved for 3 is the same name on every monitor and in both modes. Task 3 writes one file with no output and no mode in it. Task 5 paints `3 Mail` for i3 number 3 and for i3 number 13.
- A divider cannot give a monitor zero workspaces. Task 6 clamps `shift_divider`, and Task 2 rejects `up-desk split 9 0`.
- Super+Shift+2 with the keyboard on the second monitor stays on that monitor in Separate. Task 1 sets `I3_FOCUSED=eDP-1 11` and expects i3 number 12 on eDP-1.
- Carry in Separate lands on workspace 1 of the neighbor even when that monitor is showing something else. Task 1 expects i3 number 11, and the fake workspace list includes 12 on eDP-1.
- The press that opens edit mode does not switch. Task 6's `workspace_press_result` returns Edit, not Show, when the gesture matches.

---

### Task 1: Separate numbers each screen from 1 to 9

**Files:**
- Modify: `bin/up-desk`
- Modify: `configs/keybindings.toml`
- Modify: `tests/host/desk.sh`
- Modify: `tests/host/keybindings.sh`
- Test: `tests/host/desk.sh`

**Interfaces:**
- Consumes: the existing `i3_outputs`, `name_ok`, `focused_output`, `neighbor_output`, and fake `i3-msg`.
- Produces: `read_mode` prints `separate` or `single`. `set_mode` accepts only those two. `switch`, `move`, `carry`, `seat`, and `show` follow Separate when `read_mode` is `separate`. `workspace_ok` accepts 1 through 9. The usage line includes the commands this task still has, plus room for `split` and `name` only if they already exist; do not add those commands here.

- [ ] **Step 1: Write the failing test**

Extend the fake `i3-msg` in `tests/host/desk.sh` so `I3_FOCUSED`, default `HDMI-1 1`, sets the focused workspace. `get_workspaces` also reports workspace 12 on eDP-1, not focused. Keep inactive `xroot-0` in `get_outputs`.

Replace the Together, Each screen, and One list assertions with these Separate ones. Leave the place, preview, and `count` assertions. `count` may keep working; the new modes ignore it.

```bash
printf 'each\n' >"$cfg/desk-mode"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" switch 2
grep -qx 'each' "$cfg/desk-mode" || fail "reading a mode rewrote the file"
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 2; move workspace to output HDMI-1" ]

bash "$ROOT/bin/up-desk" mode separate
grep -qx 'separate' "$cfg/desk-mode"
if bash "$ROOT/bin/up-desk" mode each; then fail "mode each was accepted"; fi

I3_FOCUSED='eDP-1 11' bash "$ROOT/bin/up-desk" move 2
# first log line: move container to workspace number 12
# second: workspace number 12; move workspace to output eDP-1
# no HDMI-1 line

bash "$ROOT/bin/up-desk" carry right
# one line: move container to workspace number 11; workspace number 11; move workspace to output eDP-1

bash "$ROOT/bin/up-desk" seat
# eDP-1's station 1 first, focused HDMI-1 last:
# workspace number 11; move workspace to output eDP-1
# workspace number 1; move workspace to output HDMI-1

bash "$ROOT/bin/up-desk" show eDP-1 2
# workspace number 12; move workspace to output eDP-1
bash "$ROOT/bin/up-desk" show HDMI-1 12
# empty log, exit 0
```

`keep` with no mode file is Separate. The i3 log is `restart`, then only `workspace number 1; move workspace to output HDMI-1`. There is no eDP-1 line. Update the keybindings test so `Mod4+Shift+0` and `move 10` are absent, and `Mod4+9` still runs `up-desk switch 9`.

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/host/desk.sh`
Expected: FAIL because `mode separate` is rejected or the i3 line is still a Together or Each command.

- [ ] **Step 3: Implement Separate in `bin/up-desk`**

`read_mode` maps as the spec says and prints `separate` or `single`. `set_mode` accepts only those. `workspace_ok` is `^([1-9])$`.

For Separate, replace the Together and Each branches: `switch` and `move` command only the focused output, `n = index * 10 + k`. `carry` to a neighbor always uses `index * 10 + 1`, then shows that workspace on that output. No neighbor still runs `move left|right|up|down`. `seat` places `index * 10 + 1` on every active output, focused last. `show` uses the output's own block of nine, or station 1 through 9 on that output only. `refresh_displays` turns the focused i3 number into a station with `((num - 1) % 10) + 1` when the mode is Separate, and only when that station is 1 through 9.

Delete the Super+0 and Super+Shift+0 entries from `configs/keybindings.toml`.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash tests/host/desk.sh && bash tests/host/keybindings.sh`
Expected: `desk: OK` and `keybindings: OK`.

- [ ] **Step 5: Commit**

```bash
git add bin/up-desk configs/keybindings.toml tests/host/desk.sh tests/host/keybindings.sh
git commit -m "$(cat <<'EOF'
Number each screen from 1 to 9 and keep a move on that screen.

EOF
)"
```

---

### Task 2: Single shares 1 through 9

**Files:**
- Modify: `bin/up-desk`
- Modify: `tests/host/desk.sh`
- Test: `tests/host/desk.sh`

**Interfaces:**
- Consumes: `read_mode` from Task 1. Output order is primary first, skipping inactive outputs.
- Produces: `up-desk split C1 C2 ...` writes `desk-split` and moves changed workspaces. Single `switch`, `move`, `carry`, `seat`, and `show` use the saved split, or the even split when the file is missing or the wrong length. Usage includes `split`.

- [ ] **Step 1: Write the failing test**

```bash
printf 'list\n' >"$cfg/desk-mode"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" switch 7
grep -qx 'list' "$cfg/desk-mode"
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 7; move workspace to output eDP-1" ]

bash "$ROOT/bin/up-desk" move 6
# move container to workspace number 6
# workspace number 6; move workspace to output eDP-1

bash "$ROOT/bin/up-desk" carry right
# move container to workspace number 6; workspace number 6; move workspace to output eDP-1

bash "$ROOT/bin/up-desk" seat
# workspace number 6; move workspace to output eDP-1
# workspace number 1; move workspace to output HDMI-1

bash "$ROOT/bin/up-desk" show HDMI-1 7
# workspace number 7; move workspace to output eDP-1

bash "$ROOT/bin/up-desk" split 6 3
grep -qx '6 3' "$cfg/desk-split"
# workspace 6 moves to HDMI-1, then focused workspace 1 is shown on HDMI-1

if bash "$ROOT/bin/up-desk" split 9 0; then fail "a monitor was left with no workspace"; fi
if bash "$ROOT/bin/up-desk" split 5 5; then fail "a split past 9 was saved"; fi
grep -qx '6 3' "$cfg/desk-split"
```

Remove the mode file and the split file, then `switch 6` still targets eDP-1.

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/host/desk.sh`
Expected: FAIL because `split` is not a command, or `switch 7` does not target eDP-1.

- [ ] **Step 3: Implement Single and `split` in `bin/up-desk`**

Read `desk-split` when its word count equals the active output count and every word is an integer of at least 1 summing to 9. Otherwise use the even split from the spec and do not write it. `switch` and `show` send `workspace number N; move workspace to output OWNER`. `move` sends `move container to workspace number N` first. `carry` uses the neighbor's first owned number. `seat` uses each output's first owned number, focused last. `refresh_displays` in Single uses the raw focused number when it is 1 through 9.

`split` validates, writes one line, moves each number whose owner changed, then shows the previously focused number again. No i3 command when no owner changed.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash tests/host/desk.sh`
Expected: `desk: OK`.

- [ ] **Step 5: Commit**

```bash
git add bin/up-desk tests/host/desk.sh
git commit -m "$(cat <<'EOF'
Share workspaces 1 through 9 across the screens.

EOF
)"
```

---

### Task 3: A name stays with its number

**Files:**
- Modify: `bin/up-desk`
- Modify: `tests/host/desk.sh`
- Test: `tests/host/desk.sh`

**Interfaces:**
- Consumes: `desk_dir` and the usage line from Task 2.
- Produces: `up-desk name N [TEXT]` writes `desk-names`. The file has no mode and no output name. Usage includes `name`.

- [ ] **Step 1: Write the failing test**

```bash
bash "$ROOT/bin/up-desk" mode separate
bash "$ROOT/bin/up-desk" name 3 Mail
grep -qx '3 Mail' "$cfg/desk-names"
bash "$ROOT/bin/up-desk" mode single
grep -qx '3 Mail' "$cfg/desk-names"
bash "$ROOT/bin/up-desk" name 3
[ ! -s "$cfg/desk-names" ]
if bash "$ROOT/bin/up-desk" name 3 'Mail/Box'; then fail "a slash was saved"; fi
if bash "$ROOT/bin/up-desk" name 3 'abcdefghijklmnopqrstuvwxy'; then fail "25 characters were saved"; fi
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" name 3 Notes
[ ! -s "$I3_LOG" ]
```

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/host/desk.sh`
Expected: FAIL because `name` is an unknown command.

- [ ] **Step 3: Implement `name` in `bin/up-desk`**

Accept N from 1 through 9. Trim TEXT. Empty clears that number. Otherwise require length 1 through 24 and only letters, digits, spaces, and hyphens. Rewrite the file with the remaining names in ascending order. Do not call i3.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash tests/host/desk.sh`
Expected: `desk: OK`.

- [ ] **Step 5: Commit**

```bash
git add bin/up-desk tests/host/desk.sh
git commit -m "$(cat <<'EOF'
Remember a name for a workspace number.

EOF
)"
```

---

### Task 4: The Display card offers Separate and Single

**Files:**
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/plugins/monitors/main.js`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/data/requests.cc`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/tests/js/js_test.cc`
- Test: `/home/joseph/code/worktrees/upquick-desk-modes/tests/js/js_test.cc`

**Interfaces:**
- Consumes: `up-desk mode separate|single` from Task 1, `desk-split` and `desk-names` from Tasks 2 and 3.
- Produces: `attach_desk` appends canonical `"mode"`, `"split"` as a JSON array of ints, `"names"` as an object of number to string, and `"editing":true` when `desk-editing` contains `1`. `shell_request("workspace-mode", "separate"|"single")` spawns `up-desk mode` with that word. `together`, `each`, and `list` are unbound.

- [ ] **Step 1: Write the failing test**

In `check_screen_scale_and_counts` and the shell-request checks, replace the `each` expectations:

```cpp
const ShellRequest mode = shell_request("workspace-mode", "separate", "/tmp", "/up", "");
expect(same_argv(mode.argv, {"up-desk", "mode", "separate"}), "separate is a desk mode", __LINE__);
const ShellRequest old_mode = shell_request("workspace-mode", "each", "/tmp", "/up", "");
expect(old_mode.kind == RequestKind::Unbound, "each screen is no longer a mode", __LINE__);
```

Write `desk-mode` as `each`, `desk-names` as `3 Mail\n`, and no split file. `attach_desk` of a screens object that includes HDMI-1 primary and eDP-1 contains `"mode":"separate"`, `"split":[5,4]`, and `"3":"Mail"`. A `desk-editing` file of `1` adds `"editing":true`. A commit plan `mode each` is unbound. `mode separate` stays bound.

- [ ] **Step 2: Run test to verify it fails**

Run from `/home/joseph/code/worktrees/upquick-desk-modes`:

```bash
qmake6 tests/js/js.pro -o /tmp/upquick-split-js/Makefile \
  "INCLUDEPATH+=/tmp/quickjs-ng/usr/include" "LIBS+=-L/tmp/quickjs-ng/usr/lib"
make -C /tmp/upquick-split-js -j"$(nproc)" js_test
/tmp/upquick-split-js/js_test
```

Expected: FAIL on the separate argv or the attached split. If `quickjs.h` is missing, stop and report that. Do not install quickjs-ng.

- [ ] **Step 3: Implement the card and `attach_desk`**

The card's two mode chips are Separate (`separate`) and Single (`single`), sent immediately, as the current mode chip is. Remove the minus, the count, and the plus chips, and remove `workspace-count` from `remember`, `ask`, and `planOf`. Map modes in `attach_desk` the same way `read_mode` does, and attach split, names, and editing. `commit_plan_ok` accepts `separate` and `single` only.

- [ ] **Step 4: Run test to verify it passes**

Run the same `js_test` command.
Expected: `upquick: js_test ok`.

- [ ] **Step 5: Commit**

In the UpQuick worktree:

```bash
git add plugins/monitors/main.js src/data/requests.cc tests/js/js_test.cc
git commit -m "$(cat <<'EOF'
Offer Separate and Single on the Display card.

EOF
)"
```

---

### Task 5: The bar lists the workspaces on that screen

**Files:**
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/bar/layout.h`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/bar/layout.cc`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/bar/controller.cc`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/data/i3.h`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/data/i3.cc`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/tests/row/row_test.cc`
- Test: `/home/joseph/code/worktrees/upquick-desk-modes/tests/row/row_test.cc`

**Interfaces:**
- Consumes: `attach_desk` JSON from Task 4: `mode`, `split`, `names`.
- Produces: `canonical_desk_mode(const std::string &) -> std::string`. `desk_place_for_screen` returns `base` and `count` for Separate (`index * 10 + 1`, count 9) and Single (owned start and that output's split count). `chip_label(int station, const std::string &name) -> std::string` returns `3` or `3 Mail`. `mix_hex(const std::string &color, const std::string &toward, int toward_percent) -> std::string` blends channels, rounding half up. `build_bar_row` paints `count` chips from `desk_base`. `BarFacts` carries `desk_names` for stations 1 through 9. `I3Workspace::occupied` is false until the tree marks it. Unknown and old modes paint as Separate.

- [ ] **Step 1: Write the failing test**

```cpp
expect_str(canonical_desk_mode("each"), "separate", "each reads as separate", __LINE__);
expect_str(canonical_desk_mode("list"), "single", "list reads as single", __LINE__);
expect_str(chip_label(3, ""), "3", "a number with no name", __LINE__);
expect_str(chip_label(3, "Mail"), "3 Mail", "the name follows the number", __LINE__);
```

Screens JSON lists eDP-1 first and HDMI-1 primary, mode `separate`. HDMI-1's place is base 1 count 9. eDP-1's place is base 11 count 9. The same JSON with mode `single` and `"split":[5,4]` gives HDMI-1 base 1 count 5 and eDP-1 base 6 count 4.

A pinned eDP-1 row, mode separate, base 11, count 9, names[3] = `Mail`, and only workspace 13 visible, paints nine chips. Chip 3's text is `3 Mail`, its `workspace_index` is 13, and its background is the accent. Chip 1's text is `1` and its index is 11.

A pinned HDMI-1 row, mode single, base 1, count 5, paints `1` through `5` only.

```cpp
expect_str(mix_hex("#cdd6f4", "#1e1e2e", 55), "#6d7187", "empty text is slightly dimmed", __LINE__);
expect_str(mix_hex("#89b4fa", "#1e1e2e", 30), "#6987bd", "an empty highlight is a quieter accent", __LINE__);
```

A chip whose workspace is not occupied uses `#6d7187` on the default theme. A visible empty chip uses background `#6987bd`. An occupied chip keeps `#cdd6f4`, and an occupied visible chip keeps `#89b4fa`. An urgent empty chip keeps the urgent color.

`i3_mark_occupied` on a tree where workspace 1 contains `"window": 5` and workspace 2 has no window sets occupied only on 1.

- [ ] **Step 2: Run test to verify it fails**

```bash
qmake6 tests/row/row.pro -o /tmp/upquick-split-row/Makefile
make -C /tmp/upquick-split-row -j"$(nproc)" row_test
/tmp/upquick-split-row/row_test
```

Expected: FAIL to compile, or FAIL on `3 Mail` / the single slice. Update older row assertions that still pass `each` or `list` as the painted mode so they use `separate` and `single`.

- [ ] **Step 3: Implement the row**

Parse `names` and `split` from the screens JSON. Separate always counts nine. Single uses the split entry for that output. The chip label uses the station digit in Separate (`((index - 1) % 10) + 1`) and the i3 number in Single, then `chip_label`. A missing workspace is empty. An empty chip uses `mix_hex` at 55 percent toward the background for its text, unless it is the one showing, in which case the accent fill uses `mix_hex` at 30 percent. Urgent wins over dimming. The controller refreshes the screens snapshot when `desk-mode`, `desk-split`, or `desk-names` changes, the same way it already refreshes on `desk-mode`.

`i3_mark_occupied` walks the i3 tree and sets `occupied` where a workspace has a descendant with a positive `window` number. After `get_workspaces`, and on a window event whose change is `new`, `close`, or `move`, the client requests the tree and applies those marks. Other window events stay on the fullscreen path.

- [ ] **Step 4: Run test to verify it passes**

Run the same `row_test` command.
Expected: `upquick: row_test ok`.

- [ ] **Step 5: Commit**

```bash
git add src/bar/layout.h src/bar/layout.cc src/bar/controller.cc src/data/i3.h src/data/i3.cc tests/row/row_test.cc
git commit -m "$(cat <<'EOF'
Show each screen's own workspace numbers and names.

EOF
)"
```

---

### Task 6: Edit a name and move a divider

**Files:**
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/bar/layout.h`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/bar/layout.cc`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/bar/bar.cc`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/bar/controller.h`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/bar/controller.cc`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/data/actions.h`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/src/data/actions.cc`
- Modify: `/home/joseph/code/worktrees/upquick-desk-modes/tests/row/row_test.cc`
- Test: `/home/joseph/code/worktrees/upquick-desk-modes/tests/row/row_test.cc`

**Interfaces:**
- Consumes: `chip_label`, `desk_place_for_screen`, and the row from Task 5. `up-desk split` and `up-desk name` from Tasks 2 and 3.
- Produces:
  - `std::vector<int> equal_split(int outputs)`
  - `std::vector<int> shift_divider(const std::vector<int> &counts, int index, int left)`
  - `bool gesture_enters_edit(int presses, int elapsed_ms, bool moved, bool same_chip)`
  - `enum class WorkspacePress { Show, Edit, Naming };`
  - `WorkspacePress workspace_press_result(bool editing, bool gesture)`
  - `std::vector<std::string> workspace_name_argv(int station, const std::string &text)` next to `workspace_show_argv`. Station 3 and `Mail` is `/usr/local/bin/up-desk`, `name`, `3`, `Mail`. Empty text omits the last argument. Station outside 1 through 9, or text outside the name rule, is an empty argv.
  - `std::vector<std::string> workspace_split_argv(const std::vector<int> &counts)`. `{6, 3}` is `/usr/local/bin/up-desk`, `split`, `6`, `3`. A count below 1, or a sum other than 9, is an empty argv.
  - While `facts.desk_editing` and the mode is single, `build_bar_row` paints numbers 1 through 9 and a module `id == "desk-divider"` before each group after the first. `workspace_index` on that module is the divider index, starting at 0.

- [ ] **Step 1: Write the failing test**

```cpp
expect(equal_split(1) == std::vector<int>({9}), "one screen gets all nine", __LINE__);
expect(equal_split(2) == std::vector<int>({5, 4}), "two screens start 5 and 4", __LINE__);
expect(equal_split(10).size() == 10 && equal_split(10)[0] == 1 && equal_split(10)[8] == 1
           && equal_split(10)[9] == 0,
       "a tenth screen gets no workspace", __LINE__);
expect(shift_divider({5, 4}, 0, 9) == std::vector<int>({8, 1}),
       "a divider cannot empty a monitor", __LINE__);
expect(shift_divider({3, 3, 3}, 0, 4) == std::vector<int>({4, 2, 3}),
       "the other divider stays put", __LINE__);
expect(gesture_enters_edit(2, 400, false, true), "a double-click within 400ms", __LINE__);
expect(!gesture_enters_edit(2, 401, false, true), "a later second click is a normal click", __LINE__);
expect(gesture_enters_edit(1, 500, false, true), "a hold of 500ms", __LINE__);
expect(!gesture_enters_edit(1, 500, true, true), "a drag is not a long-press", __LINE__);
expect(workspace_press_result(false, true) == WorkspacePress::Edit,
       "opening edit mode does not show the workspace", __LINE__);
expect(workspace_press_result(true, false) == WorkspacePress::Naming,
       "a click while editing selects a name", __LINE__);
const std::vector<std::string> named = workspace_name_argv(3, "Mail");
expect(named.size() == 4 && named[2] == "3" && named[3] == "Mail", "a name spawns up-desk name", __LINE__);
expect(workspace_name_argv(3, "Mail/Box").empty(), "a slash is not a name", __LINE__);
const std::vector<std::string> split = workspace_split_argv({6, 3});
expect(split.size() == 4 && split[2] == "6" && split[3] == "3", "a split spawns up-desk split", __LINE__);
expect(workspace_split_argv({9, 0}).empty(), "an empty group does not spawn", __LINE__);
```

With `desk_editing` and mode single and split `5 4`, the row's workspace texts are `1` through `9`, and one module has `id` `desk-divider` and `workspace_index` 0 between 5 and 6. A Separate editing row has nine chips and no divider module.

- [ ] **Step 2: Run test to verify it fails**

Run the Task 5 `row_test` command.
Expected: FAIL to compile the new functions.

- [ ] **Step 3: Implement edit mode**

Put the four functions in `layout.cc`. `gesture_enters_edit` is true for a second press at or under 400ms on the same chip without moving, or one press held at least 500ms on the same chip without moving.

The bar starts a 500ms timer on press. If the timer fires inside the same chip, or a second press arrives in time, the result is Edit and `focus_workspace` is not called. A normal release is Show. A click during editing is Naming.

The controller writes `desk-editing` with `1` when edit mode starts and removes it on Escape. It polls that file the same way as `desk-mode`. The bar that received the gesture grabs the keyboard. Draft characters follow the name rule. Enter spawns `workspace_name_argv` with no shell, then clears the draft and stays in edit mode. Escape clears the draft and the editing file.

A divider press previews `shift_divider` in the row. Release spawns `workspace_split_argv` with no shell. Scroll while editing does nothing.

- [ ] **Step 4: Run test to verify it passes**

Run the Task 5 `row_test` command.
Expected: `upquick: row_test ok`.

- [ ] **Step 5: Commit**

```bash
git add src/bar/layout.h src/bar/layout.cc src/bar/bar.cc src/bar/controller.h src/bar/controller.cc src/data/actions.h src/data/actions.cc tests/row/row_test.cc
git commit -m "$(cat <<'EOF'
Let a press on the bar rename a workspace and move the split.

EOF
)"
```

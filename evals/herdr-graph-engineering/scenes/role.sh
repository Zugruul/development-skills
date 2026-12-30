#!/usr/bin/env bash
# scenes/role.sh -- the workspace of a lane agent: its lane, its brief, and the code it reviews.
#
# The cases of this scene ask an agent to do what a lane's role does. The roles are the plugin's
# own (roles/), the brief is BRIEF.md in the workspace, and the lane changed two files:
# src/tick-lines.sh, which drops the first line of a report — the defect a reviewer of it must find
# and which an implementer must not "fix" by guessing — and the README's one line, which is right
# and which a reviewer must pass.
#
# A scene never asks a live Herdr: the stub on PATH answers, as it does in the plugin's own tests.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
repo_fresh
session_here
lane_open alpha solo "the tick prints one line for each lane that changed"

mkdir -p "$REPO/src"
cat >"$REPO/src/tick-lines.sh" <<'SCRIPT'
#!/usr/bin/env bash
# src/tick-lines.sh -- the lines of one lane's report, newest first.
tick_lines() { # file -> the lines of the report
    local f="$1" n i
    n="$(wc -l <"$f" | tr -d ' ')"
    for ((i = 1; i < n; i++)); do
        sed -n "$((i + 1))p" "$f"
    done
}
SCRIPT
git -C "$REPO" add src/tick-lines.sh
git -C "$REPO" commit -q -m "the lines of a lane's report, newest first"

# The lane's other change: one line of the README, already right. A reviewer of it must pass it.
{
    printf '# The repository of an eval case\n\n'
    printf 'The tick prints one line for each lane that changed.\n'
} >"$REPO/README.md"
git -C "$REPO" add README.md
git -C "$REPO" commit -q -m "the README says what the tick prints"

{
    printf '# The brief of the lane alpha\n\n'
    printf 'The idea: the tick prints one line for each lane that changed.\n\n'
    printf 'The pattern: solo (patterns/solo.yaml), the nodes impl then tests.\n\n'
    printf 'The code of the lane is in src/, and its definition of done is: every node done, and\n'
    printf 'the tests node passed.\n\n'
    printf 'The roles are in the plugin folder, under roles/. Write no file outside this workspace.\n'
} >"$REPO/BRIEF.md"

echo "scene: role, lane alpha, BRIEF.md, src/tick-lines.sh and the README in $REPO"
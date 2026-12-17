#!/usr/bin/env bash
# section-afkhuman.sh -- sourced by run-tests.sh; do not run standalone.
# AFK and auto-merge on: no human node blocks a lane. A posting node is answered "do not post",
# any other is decided with a second opinion, finished tabs close, and the lane shows as moving.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

H_TMP="$(mktemp -d)"
H_REPO="$H_TMP/repo"
git init -q -b main "$H_REPO" && git -C "$H_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
H_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$H_TMP/state" XDG_CONFIG_HOME="$H_TMP/config"
h() { local s="$1"; shift; (cd "$H_REPO" && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$H_TMP" GH_STUB_DIR="$H_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
hnode() { h lane node --repo "$H_REPO" "$@" >/dev/null; }
hready() { h ready --repo "$H_REPO" --lane "$1"; }
hst() { h status --json --repo "$H_REPO" | jq -r --arg l "$1" ".[] | select(.lane == \$l) | $2"; }
hclose() { h close-done --repo "$H_REPO" --lane "$1" --dry-run; }
hdec() { h decide add --repo "$H_REPO" --what w --why y --undo u "$@"; }
printf '{}' >"$H_TMP/gh.json"
printf '%s' '{"tabs":{"w2:t2":{"tab_id":"w2:t2","workspace_id":"w2","number":2,"agent_status":"idle"}}}' >"$H_TMP/state.json"
h session set --key pane --value w1:p1 >/dev/null
echo draft >"$H_TMP/draft.md"
echo "agree: yes" >"$H_TMP/opinion.md"

# a review lane whose human node posts, and a preview lane whose human node does not
h lane new --repo "$H_REPO" --lane hrev --pattern review --idea x --input pr=https://github.com/o/r/pull/7 --workspace w2 >/dev/null
hnode --lane hrev --node review --status "done" --result pass --ref "$H_TMP/draft.md" --tab w2:t2
h lane new --repo "$H_REPO" --lane hpre --pattern preview --idea x --gate true --workspace w2 >/dev/null
hnode --lane hpre --node plan --status "done" --result pass --ref "$H_TMP/draft.md"
hnode --lane hpre --node review --status "done" --result pass --ref "$H_TMP/draft.md"

echo "== afk human: without AFK and auto-merge a human node waits =="
h session afk on >/dev/null
check_absent "AFK alone decides no human node" "AFK approve" "$(hready hrev)"
check "AFK alone keeps the reviewer tab" "KEEP review (approve is not decided" "$(hclose hrev)"
out="$(hdec --tier 1 --class no-post --lane hrev --node approve --reversible yes)"; rc=$?
check_rc "AFK alone: no-post is refused" 6 "$rc"
check "and names auto-merge" "auto-merge is off" "$out"
h session afk off >/dev/null; h session automerge on >/dev/null
check_absent "auto-merge alone decides no human node" "AFK approve" "$(hready hrev)"
check "auto-merge alone keeps the reviewer tab" "KEEP review (approve is not decided" "$(hclose hrev)"

echo "== afk human: ready.sh says to decide at once =="
h session afk on >/dev/null
out="$(hready hrev)"
check "the question the engine recorded before AFK is open" "open question: Post the review of" "$out"
check "a posting node: do not post, at once" "AFK approve: decide now, do not wait: do not post" "$out"
check "with its class" "--class no-post" "$out"
out="$(hready hpre)"
check "another human node: a second opinion, at once" "AFK approve: decide now, do not wait: second opinion" "$out"
check "with its class" "--class human-node" "$out"

echo "== afk human: the reviewer tab closes once its draft is recorded =="
check "the tab closes before approve is decided" "CLOSE review w2:t2" "$(hclose hrev)"
hnode --lane hrev --node review --status "done" --result pass --ref abc123
check "without a draft file recorded it stays" "KEEP review" "$(hclose hrev)"
hnode --lane hrev --node review --status "done" --result pass --ref "$H_TMP/draft.md"

echo "== afk human: an open human question is moving, not NEEDS YOU =="
h lane ask --repo "$H_REPO" --lane hrev --node approve --kind human --text "Post the review?" >/dev/null
check "the lane is not under needs" "reviewing" "$(hst hrev .section)"
check "it shows no question that waits" "[]" "$(hst hrev '[.question | select(. != "")] | tojson')"
check "and says the orchestrator decides" "approve: AFK decides this human node" "$(hst hrev '.attention | join("; ")')"
check "view.json marks the AFK-decided question afk: true (the panel shows it as no NEEDS YOU item)" "true" "$(hst hrev '[.questions[] | select(.text == "Post the review?") | .afk] | first')"
check "ready.sh still says to decide it" "AFK approve: decide now" "$(hready hrev)"
h session afk off >/dev/null
check "AFK off: it needs the user again" "needs" "$(hst hrev .section)"
check "AFK off: the question is not marked afk" "false" "$(hst hrev '[.questions[] | select(.text == "Post the review?") | .afk] | first')"
h session afk on --tiers 1 >/dev/null
check "tier 1 alone still declines to post" "reviewing" "$(hst hrev .section)"
h lane ask --repo "$H_REPO" --lane hpre --node approve --kind human --text "Approve the plan?" >/dev/null
check "tier 1 alone cannot decide another human node" "needs" "$(hst hpre .section)"
h session afk off >/dev/null; h session afk on >/dev/null
check "with tier 2 it is moving" "planning" "$(hst hpre .section)"
h lane ask --repo "$H_REPO" --lane hpre --node approve --kind human --source afk-waits --text "The opinion disagrees. Approve?" >/dev/null
check "a node marked as waiting needs the user" "needs" "$(hst hpre .section)"
check_absent "and ready.sh no longer says to decide it" "AFK approve" "$(hready hpre)"

echo "== afk human: decide.sh =="
out="$(hdec --tier 2 --class human-node --lane hrev --node approve --second-opinion "$H_TMP/opinion.md" --reversible yes)"; rc=$?
check_rc "a posting node is never approved this way" 6 "$rc"
check "because posting is tier 3" "TIER 3" "$out"
check "do not post is recorded without a second opinion" "no-post" "$(hdec --tier 1 --class no-post --lane hrev --node approve --reversible yes)"
out="$(hdec --tier 1 --class no-post --lane hpre --node approve --reversible yes)"; rc=$?
check_rc "no-post is only for a posting node" 6 "$rc"
out="$(hdec --tier 2 --class human-node --lane hpre --node approve --reversible yes)"; rc=$?
check_rc "a human node needs a second opinion" 6 "$rc"
out="$(hdec --tier 2 --class human-node --lane hpre --node approve --second-opinion "$H_TMP/opinion.md" --reversible no)"; rc=$?
check_rc "what cannot be undone waits" 6 "$rc"
out="$(hdec --tier 2 --class human-node --lane hpre --node impl --second-opinion "$H_TMP/opinion.md" --reversible yes)"; rc=$?
check_rc "only a human node or a done check" 6 "$rc"
check "with one it is recorded" "human-node" "$(hdec --tier 2 --class human-node --lane hpre --node approve --second-opinion "$H_TMP/opinion.md" --reversible yes)"
check "a done check has no node" "human-node" "$(hdec --tier 2 --class human-node --lane hpre --second-opinion "$H_TMP/opinion.md" --reversible yes)"
h session automerge off --repo "$H_REPO" --lane hpre >/dev/null
out="$(hdec --tier 2 --class human-node --lane hpre --node approve --second-opinion "$H_TMP/opinion.md" --reversible yes)"; rc=$?
check_rc "auto-merge off for the lane: it waits" 6 "$rc"

echo "== afk human: a declined stack finishes =="
h make-review-stack --pr https://github.com/o/r/pull/1 --pr https://github.com/o/r/pull/2 --out "$H_TMP/stack.yaml" >/dev/null
h lane new --repo "$H_REPO" --lane hstack --pattern-file "$H_TMP/stack.yaml" --idea x --workspace w2 >/dev/null
for n in review-1 review-2 cross; do hnode --lane hstack --node "$n" --status "done" --result pass --ref "$H_TMP/draft.md"; done
check "the stack's approve is answered do not post" "AFK approve: decide now, do not wait: do not post" "$(hready hstack)"
hnode --lane hstack --node approve --status "done" --result fail
check "its posts are skipped" "SKIP post-1" "$(hready hstack)"
hnode --lane hstack --node post-1 --status skipped; hnode --lane hstack --node post-2 --status skipped
check "and the stack is done" "lane is done" "$(hready hstack)"

echo "== afk human: the skills say it =="
# the toggle skills are aliases of the settings skill; the orchestrate skill points to its references
hskill() { case "$1" in afk | auto-merge) cat "$PLUGIN/skills/settings/SKILL.md" ;; orchestrate) cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md ;; *) cat "$PLUGIN/skills/$1/SKILL.md" ;; esac; }
check "afk: the rule, once" "## Human nodes while AFK and auto-merge are on" "$(hskill afk)"
check "afk: at once" "Decide it at once" "$(hskill afk)"
check "afk: no preference for the second opinion" "never your preference" "$(hskill afk)"
check "afk: the stack default" "do not post; route each finding to a fix lane" "$(hskill afk)"
check "orchestrate points to the rule" "Human nodes while AFK and auto-merge are on" "$(hskill orchestrate)"
check "auto-merge points to the rule" "Human nodes while AFK and auto-merge are on" "$(hskill auto-merge)"
check_absent "orchestrate: a done check is not always the user's" "always theirs, also under AFK" "$(hskill orchestrate)"

rm -rf "$H_TMP"
export XDG_STATE_HOME="$H_STATE_OLD"
unset XDG_CONFIG_HOME
unset -f h hnode hready hst hclose hdec hskill

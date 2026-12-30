#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031  # each runner sets PATH for its own subshell only
# section-standup.sh -- sourced by run-tests.sh; do not run standalone.
# The standup timeline (lane.sh standup): plain-language progress entries per lane, kept in the lane
# file's standup object apart from history and notes; a pinned In progress line; the shared marker,
# written only by lane.sh standup mark|unmark (the panel's [x] click); the engine's own entries
# (started, in_review, done, blocker), once per event; lane.sh standup show, the read-only renderer
# the standup skill prints.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SU_TMP="$(mktemp -d)"
SU_REPO="$SU_TMP/repo"
git init -q -b main "$SU_REPO" && git -C "$SU_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
SU_DIR="$SU_REPO/.git/herdr-graph"
export XDG_CONFIG_HOME="$SU_TMP/config"
su() { local s="$1"; shift; (cd "$SU_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$SU_TMP" GH_STUB_DIR="$SU_TMP" NO_COLOR=1 && gh_run "$s" "$@"); }
sul() { yq -r "$2" "$SU_DIR/$1.yaml"; }
suj() { yq -o=json '.' "$SU_DIR/$1.yaml" | jq -c "$2"; }
supr() { # number branch state
    jq -cn --argjson n "$1" --arg b "$2" --arg s "$3" \
        '{number: $n, url: "https://github.com/o/r/pull/\($n)", title: "the change", state: $s, isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: "abc1234", baseRefName: "main", mergedAt: "", createdAt: "2999-01-01T00:00:00Z"}'; }
sugh() { printf '%s' "$1" >"$SU_TMP/gh.json"; }
printf '{}' >"$SU_TMP/state.json"; sugh '{}'; : >"$SU_TMP/gh.log"
# a lane the engine leaves alone (paused): only the commands write
sunew() { su lane new --repo "$SU_REPO" --lane "$1" --pattern solo --idea "make the thing" --gate true --branch "feat/$1" >/dev/null 2>&1
    su engine pause --repo "$SU_REPO" --lane "$1" --text "test fixture" >/dev/null 2>&1; }

echo "== standup: add, progress, show =="
sunew a
out="$(su lane standup add --repo "$SU_REPO" --lane a --type main --text "split the parser from the renderer" --node impl 2>&1)"
check "add: prints the entry" "STANDUP a 1 main" "$out"
check_eq "add: the entry has its fields" '{"id":1,"type":"main","text":"split the parser from the renderer","by":"agent","node":"impl"}' \
    "$(suj a '.standup.entries[0] | {id, type, text, by, node}')"
check "add: the entry has a time" "true" "$(suj a '.standup.entries[0].at | test("^[0-9]{4}-")')"
su lane standup add --repo "$SU_REPO" --lane a --type review --text "renamed the flag as asked" --reviewer alice --ref "https://github.com/o/r/pull/9" >/dev/null 2>&1
check_eq "review: keeps the human reviewer and the ref" '{"id":2,"type":"review","reviewer":"alice","ref":"https://github.com/o/r/pull/9"}' \
    "$(suj a '.standup.entries[1] | {id, type, reviewer, ref}')"
su lane standup add --repo "$SU_REPO" --lane a --type scope --text "also covers the CLI" --by orchestrator >/dev/null 2>&1
check_eq "--by orchestrator is kept" "orchestrator" "$(sul a '.standup.entries[2].by')"
out="$(su lane standup progress --repo "$SU_REPO" --lane a --text "wiring the tab" 2>&1)"
check "progress: says so" "STANDUP a in progress" "$out"
su lane standup progress --repo "$SU_REPO" --lane a --text "writing the tests" >/dev/null 2>&1
check_eq "progress: one line, replaced in place" "writing the tests" "$(sul a '.standup.in_progress.text')"
check_eq "progress: never an entry" "3" "$(sul a '.standup.entries | length')"
check "a write appends one history line" "standup: main" "$(sul a '.history | join("\n")')"
check_eq "nothing goes to notes" "0" "$(sul a '(.notes // []) | length')"
out="$(su lane standup show --repo "$SU_REPO" --lane a 2>&1)"
check "show: names the lane" "a" "$(head -1 <<<"$out")"
check "show: never shared: A, every entry" "Not shared yet" "$out"
check "show: the In progress line" "In progress: writing the tests" "$out"
check "show: an entry with its type and text" "Approach: split the parser from the renderer" "$out"
check "show: a review names the reviewer" "Review (alice): renamed the flag as asked" "$out"
cp "$SU_DIR/a.yaml" "$SU_TMP/a.before"
su lane standup show --repo "$SU_REPO" --lane a >/dev/null 2>&1
su lane standup show --repo "$SU_REPO" >/dev/null 2>&1
check_eq "show writes nothing" "same" "$(cmp -s "$SU_DIR/a.yaml" "$SU_TMP/a.before" && echo same || echo changed)"

echo "== standup: what is refused =="
su lane standup add --repo "$SU_REPO" --lane a --type gossip --text x >/dev/null 2>&1
check_rc "an unknown type is refused" 2 $?
su lane standup add --repo "$SU_REPO" --lane a --type in_progress --text x >/dev/null 2>&1
check_rc "in_progress is the pinned line, never an entry type" 2 $?
su lane standup add --repo "$SU_REPO" --lane a --type main --text "" >/dev/null 2>&1
check_rc "empty text is refused" 2 $?
su lane standup add --repo "$SU_REPO" --lane a --type main --text "   " >/dev/null 2>&1
check_rc "blank text is refused" 2 $?
su lane standup add --repo "$SU_REPO" --lane a --type main --text "token ghp_abcdefghijklmnopqrstuvwxyz0123456789" >/dev/null 2>&1
check_rc "a secret is refused" 2 $?
su lane standup progress --repo "$SU_REPO" --lane a --text "ghp_abcdefghijklmnopqrstuvwxyz0123456789" >/dev/null 2>&1
check_rc "a secret in progress is refused" 2 $?
su lane standup add --repo "$SU_REPO" --lane a --type review --text "fixed it" >/dev/null 2>&1
check_rc "review without --reviewer is refused" 2 $?
su lane standup add --repo "$SU_REPO" --lane a --type main --text x --by bot >/dev/null 2>&1
check_rc "--by must be engine, orchestrator or agent" 2 $?
su lane standup progress --repo "$SU_REPO" --lane a --text "" >/dev/null 2>&1
check_rc "empty progress is refused" 2 $?
su lane standup mark --repo "$SU_REPO" --lane a --id 99 >/dev/null 2>&1
check_rc "mark: an unknown id is refused" 6 $?
su lane standup nope --repo "$SU_REPO" --lane a >/dev/null 2>&1
check_rc "an unknown standup command is refused" 2 $?
check_eq "nothing refused was stored" "3" "$(sul a '.standup.entries | length')"

echo "== standup: the shared marker (mark, unmark) and B =="
out="$(su lane standup mark --repo "$SU_REPO" --lane a --id 2 2>&1)"
check "mark: says so" "STANDUP a shared 2" "$out"
check_eq "mark: standup.shared is the entry id" "2" "$(sul a '.standup.shared')"
out="$(su lane standup show --repo "$SU_REPO" --lane a 2>&1)"
check "show after a mark: B, the entries after it" "New since the last share" "$out"
check "show B: the newer entry" "Scope: also covers the CLI" "$out"
check_absent "show B: no shared entry" "split the parser" "$out"
out="$(su lane standup show --repo "$SU_REPO" --lane a --unshared 2>&1)"
check "--unshared: the same B" "also covers the CLI" "$out"
su lane standup mark --repo "$SU_REPO" --lane a --id 3 >/dev/null 2>&1
out="$(su lane standup show --repo "$SU_REPO" --lane a --unshared 2>&1)"
check "--unshared with everything shared: nothing new" "nothing new since the last share" "$out"
check "--unshared still prints In progress" "In progress: writing the tests" "$out"
out="$(su lane standup unmark --repo "$SU_REPO" --lane a 2>&1)"
check "unmark: says so" "STANDUP a unshared" "$out"
check_eq "unmark: standup.shared is gone" "null" "$(sul a '.standup.shared')"

echo "== standup: the engine's entries, once per event =="
SU_PR="https://github.com/o/r/pull/7"
su lane new --repo "$SU_REPO" --lane e --pattern pair --idea "ship the timeline" --gate true --branch feat/e >/dev/null 2>&1
su engine tick --repo "$SU_REPO" >/dev/null 2>&1
check_eq "started: not before work starts" "0" "$(sul e '(.standup.entries // []) | length')"
su lane node --repo "$SU_REPO" --lane e --node impl --status running --agent claude-e >/dev/null 2>&1
su engine tick --repo "$SU_REPO" >/dev/null 2>&1
check_eq "started: once the lane starts work" "started" "$(sul e '[.standup.entries[] | select(.by == "engine")][0].type')"
check_eq "started: the first sentence of the idea, as one short line" 'Ship the timeline' "$(sul e '.standup.entries[0].text')"
check_eq "engine entries hold no absolute path and stay short" "[]" "$(suj e '[.standup.entries[] | select(.by == "engine") | select((.text | length) > 120 or (.text | test("(^|[^A-Za-z0-9])/[A-Za-z0-9._-]+/")))]')"
su lane set --repo "$SU_REPO" --lane e --key pr --value "$SU_PR" >/dev/null 2>&1
sugh "{\"$SU_PR\": $(supr 7 feat/e OPEN)}"
su engine tick --repo "$SU_REPO" >/dev/null 2>&1
su engine tick --repo "$SU_REPO" >/dev/null 2>&1
check_eq "started: one entry, a PR seen later adds none" "1" "$(sul e '[.standup.entries[] | select(.type == "started")] | length')"
# a node blocked on a question: one blocker entry, kept once over ticks
su lane ask --person access --repo "$SU_REPO" --lane e --node impl --kind human --title "which name" --text "which name do we use?" >/dev/null 2>&1
su engine tick --repo "$SU_REPO" >/dev/null 2>&1
su engine tick --repo "$SU_REPO" >/dev/null 2>&1
check_eq "blocker: one entry for one blocked node" "1" "$(sul e '[.standup.entries[] | select(.type == "blocker")] | length')"
check "blocker: names the question" "blocked: which name" "$(sul e '[.standup.entries[] | select(.type == "blocker")][0].text')"
check_eq "blocker: by the engine, with its node" "engine impl" "$(sul e '[.standup.entries[] | select(.type == "blocker")][0] | "\(.by) \(.node)"')"
# merged: done once, never again on a re-tick
sugh "{\"$SU_PR\": $(supr 7 feat/e MERGED)}"
su engine tick --repo "$SU_REPO" >/dev/null 2>&1
su engine tick --repo "$SU_REPO" >/dev/null 2>&1
check "the lane merged" "$(sul e '.state')" "merged done"
check_eq "done: one entry when it merged" "1" "$(sul e '[.standup.entries[] | select(.type == "done")] | length')"
check "done: names the PR" "PR #7 merged" "$(sul e '[.standup.entries[] | select(.type == "done")][0].text')"
check_eq "done: the PR is its ref" "$SU_PR" "$(sul e '[.standup.entries[] | select(.type == "done")][0].ref')"

echo "== standup: in_review once per review period =="
# the engine's step (lane.sh standup auto, as reconcile runs it inside a tick) on the states a lane passes
sunew r
suauto() { (cd "$SU_REPO" && export PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SU_TMP" HERDR_GRAPH_IN_TICK=1 && bash "$PLUGIN/scripts/lane.sh" standup auto --repo "$SU_REPO" --lane "$1" --text "${2:-}" 2>&1); }
yq -i '.state = "reviewing"' "$SU_DIR/r.yaml"
check "in_review: entering review adds it" "STANDUP r in_review" "$(suauto r)"
suauto r >/dev/null
yq -i '.state = "landable"' "$SU_DIR/r.yaml"
suauto r >/dev/null
check_eq "in_review: one entry for reviewing then landable" "1" "$(sul r '[.standup.entries[] | select(.type == "in_review")] | length')"
yq -i '.state = "working"' "$SU_DIR/r.yaml"
suauto r >/dev/null
yq -i '.state = "reviewing"' "$SU_DIR/r.yaml"
suauto r >/dev/null
check_eq "in_review: back from work, a new review period adds one more" "2" "$(sul r '[.standup.entries[] | select(.type == "in_review")] | length')"
# CI failed: one blocker per head, with the engine's own words
out="$(suauto r "CI check failed: lint (PR #3, head abc1234)")"
check "ci: a failed check is a blocker" "STANDUP r blocker" "$out"
suauto r "CI check failed: lint (PR #3, head abc1234)" >/dev/null
check_eq "ci: once for the same failure" "1" "$(sul r '[.standup.entries[] | select(.type == "blocker")] | length')"
check_eq "ci: a short line, how many checks fail" 'CI failing on 1 check' "$(sul r '[.standup.entries[] | select(.type == "blocker")][0].text')"
check_eq "auto: a re-run with nothing new writes nothing" "" "$(suauto r)"

echo "== standup: history noise never enters the timeline =="
su lane node --repo "$SU_REPO" --lane a --node impl --status running --agent x >/dev/null 2>&1
su engine tick --repo "$SU_REPO" >/dev/null 2>&1
check_eq "started: a paused lane whose node runs" "1" "$(sul a '[.standup.entries[] | select(.type == "started")] | length')"
n0="$(sul a '.standup.entries | length')"
su lane note --repo "$SU_REPO" --lane a --text "tab opened" >/dev/null 2>&1
su lane facts --repo "$SU_REPO" --lane a --key mentioned --value '[]' >/dev/null 2>&1
su lane ask --person access --repo "$SU_REPO" --lane a --kind stuck --text "still working?" >/dev/null 2>&1
su lane node --repo "$SU_REPO" --lane a --node impl --status failed --result fail >/dev/null 2>&1
su lane retry --repo "$SU_REPO" --lane a --node impl >/dev/null 2>&1
su engine tick --repo "$SU_REPO" >/dev/null 2>&1
check_eq "notes, facts, node runs, retries and ticks add no entry" "$n0" "$(sul a '.standup.entries | length')"
check_eq "every entry is one of the seven types" "true" \
    "$(su lane show --repo "$SU_REPO" --lane e --json | jq '[.standup.entries[].type] | all(IN("started", "main", "scope", "review", "blocker", "in_review", "done"))')"

echo "== standup: the view contract =="
su engine tick --repo "$SU_REPO" >/dev/null 2>&1
suv() { jq -c --arg l "$1" ".[] | select(.lane == \$l) | $2" "$SU_DIR/view.json"; }
check_eq "view: the entries, oldest first" '["main","review","scope","started"]' "$(suv a '[.standup.entries[].type]')"
check_eq "view: In progress" '"writing the tests"' "$(suv a '.standup.in_progress.text')"
check_eq "view: never shared: shared is null, every entry unshared" '[null,4]' "$(suv a '[.standup.shared, .standup.unshared]')"
su lane standup mark --repo "$SU_REPO" --lane a --id 2 >/dev/null 2>&1
su engine tick --repo "$SU_REPO" >/dev/null 2>&1
check_eq "view: after a mark, the entries after it" '[2,2]' "$(suv a '[.standup.shared, .standup.unshared]')"
check_eq "view: a lane with no timeline has empty fields" '{"entries":[],"in_progress":null,"shared":null,"unshared":0}' \
    "$(su lane new --repo "$SU_REPO" --lane quiet --pattern solo --idea q --gate true >/dev/null 2>&1; su engine tick --repo "$SU_REPO" >/dev/null 2>&1; suv quiet '.standup')"
out="$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def view -f "$PLUGIN/tests/view-schema.jq" "$SU_DIR/view.json")"
check_eq "view: the standup fields match the schema" "" "$(grep -i standup <<<"$out")"
check "schema: the lane names standup" '"standup"' "$(jq -c '."$defs".lane.properties | keys' "$PLUGIN/references/view.schema.json")"
check "contract: the view contract names the standup fields" "standup" "$(grep -i 'standup' "$PLUGIN"/references/view-contract/*.md)"
su lane standup unmark --repo "$SU_REPO" --lane a >/dev/null 2>&1

echo "== standup: show over every lane =="
out="$(su lane standup show --repo "$SU_REPO" 2>&1)"
check "show without --lane: lane a, by its idea" "== make the thing" "$out"
check "show without --lane: lane e, by its PR" "== PR #7: the change  https://github.com/o/r/pull/7" "$out"

echo "== standup: the skill =="
SU_SKILL="$PLUGIN/skills/standup/SKILL.md"
check "skill: its name is standup" "name: standup" "$(sed -n '1,5p' "$SU_SKILL" 2>/dev/null)"
check_absent "skill: no angle brackets in the description" "<" "$(grep '^description:' "$SU_SKILL" 2>/dev/null)"
check "skill: the description names a trigger" "standup" "$(grep '^description:' "$SU_SKILL" 2>/dev/null)"
check "skill: prints through lane.sh standup show" "lane.sh\" standup show" "$(cat "$SU_SKILL" 2>/dev/null)"
check "skill: read-only, never the marker" "writes nothing" "$(cat "$SU_SKILL" 2>/dev/null)"
check_absent "skill: never marks" "standup mark" "$(cat "$SU_SKILL" 2>/dev/null)"

echo "== standup: who writes what, in the docs =="
for r in implementer fast-implementer hotfix-implementer atomic-implementer; do
    t="$(cat "$PLUGIN/roles/$r.md")"
    check "$r: records main once, in words" "--type main" "$t"
    check "$r: a review entry names the human reviewer" "--reviewer" "$t"
    check "$r: a bot or agent reviewer gets no review entry" "is not a human reviewer" "$t"
    check "$r: the In progress line" "standup progress" "$t"
    check_absent "$r: never the marker" "standup mark" "$t"
done
check "orchestrate: scope beside note --goal" "standup add --type scope --by orchestrator" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "README: the standup skill" "/herdr-graph-engineering:standup" "$(cat "$PLUGIN/README.md")"
check "README: OpenCode's name for it" "herdr-graph-engineering-standup" "$(cat "$PLUGIN/README.md")"
check "panel README: tab 6 and its click" "lane.sh standup mark --lane L --id E" "$(cat "$PLUGIN/panel/README.md")"

[ -n "$SU_TMP" ] && [ -d "$SU_TMP" ] && rm -rf "${SU_TMP:?}"
unset -f su sul suj supr sugh sunew suauto suv

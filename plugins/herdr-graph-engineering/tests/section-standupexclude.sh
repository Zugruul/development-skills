#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031  # each runner sets PATH for its own subshell only
# section-standupexclude.sh -- sourced by run-tests.sh; do not run standalone.
# lane.sh standup exclude|include: the user leaves an entry out of the standup (the panel's toggle);
# it stays in the lane file, out of A and B, show (unless --all), the skill and the badge. The shared
# marker keeps its meaning. And the standup speaks to humans: no tool words in what the engine writes
# or in what show prints; the blocker meaning in the role text and the skill.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

EX_TMP="$(mktemp -d)"
EX_REPO="$EX_TMP/repo"
git init -q -b main "$EX_REPO" && git -C "$EX_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
EX_DIR="$EX_REPO/.git/herdr-graph"
printf '{}' >"$EX_TMP/state.json"
ex() { (cd "$EX_REPO" && export PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$EX_TMP" HERDR_GRAPH_IN_TICK=1 NO_COLOR=1 && bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$EX_REPO" 2>&1); }
exl() { yq -o=json '.' "$EX_DIR/$1.yaml" | jq -c "$2"; }
# the tool words a standup never says to a human
EX_TOOL='(^|[^a-z])(lanes?|nodes?|gates?|worktrees?|agents?|orchestrators?)([^a-z]|$)'

ex new --lane x --pattern solo --idea "Make the export faster. Then more." --gate true >/dev/null
ex standup add --lane x --type main --text "stream rows instead of buffering" >/dev/null
ex standup add --lane x --type scope --text "also covers the CSV path" --by orchestrator >/dev/null
ex standup add --lane x --type review --text "renamed the flag" --reviewer alice >/dev/null

echo "== exclude: the entry stays, the standup leaves it out =="
out="$(ex standup exclude --lane x --id 2)"
check "exclude: says so" "STANDUP x excluded 2" "$out"
check_eq "the entry stays in the lane file, marked excluded" '[3,true]' "$(exl x '[(.standup.entries | length), .standup.entries[1].excluded]')"
check "one history line" "standup: entry 2 excluded" "$(exl x '.history[-1]')"
out="$(ex standup show --lane x)"
check_absent "show leaves it out" "also covers the CSV path" "$out"
check "show keeps the others" "stream rows instead of buffering" "$out"
out="$(ex standup show --lane x --all)"
check "show --all shows it, marked" "also covers the CSV path (excluded)" "$out"
out="$(ex standup show --repo "$EX_REPO")"
check_absent "show over every lane leaves it out" "also covers the CSV path" "$out"

echo "== exclude: the marker keeps its meaning; B and the count ignore excluded entries =="
ex standup mark --lane x --id 1 >/dev/null
check_eq "the marker is the entry id, as before" "1" "$(exl x '.standup.shared')"
out="$(ex standup show --lane x)"
check "B: the entries after the marker" "renamed the flag" "$out"
check_absent "B: an excluded entry after the marker is left out" "also covers the CSV path" "$out"
(cd "$EX_REPO" && export PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$EX_TMP" && bash "$PLUGIN/scripts/engine.sh" tick --repo "$EX_REPO" --no-gh >/dev/null 2>&1)
check_eq "view.json: unshared counts the entries after the marker that are not excluded" "1" \
    "$(jq -c '.[] | select(.lane == "x") | .standup.unshared' "$EX_DIR/view.json")"
check_eq "view.json: the excluded entry is there, marked" "true" "$(jq -c '.[] | select(.lane == "x") | .standup.entries[1].excluded' "$EX_DIR/view.json")"
ex standup unmark --lane x >/dev/null

echo "== include: the round trip =="
out="$(ex standup include --lane x --id 2)"
check "include: says so" "STANDUP x included 2" "$out"
check_eq "the mark is gone" "null" "$(exl x '.standup.entries[1].excluded')"
check "show has it again" "also covers the CSV path" "$(ex standup show --lane x)"

echo "== exclude: what is refused =="
ex standup exclude --lane x --id 99 >/dev/null; check_rc "an unknown id" 6 $?
ex standup exclude --lane x >/dev/null; check_rc "no --id" 2 $?
ex standup include --lane x --id nope >/dev/null; check_rc "an id that is no number" 2 $?

echo "== wording: show speaks to humans =="
out="$(ex standup show --lane x)"
check "the change by its own words when it has no PR" "== Make the export faster." "$out"
check "never shared" "Not shared yet" "$out"
check "a human label for each type" "Approach: stream rows instead of buffering" "$out"
check "a review names its reviewer" "Review (alice): renamed the flag" "$out"
check_eq "no tool word in what show prints" "" "$(grep -iE "$EX_TOOL" <<<"$out")"
ex standup mark --lane x --id 3 >/dev/null
check "after a share" "New since the last share" "$(ex standup show --lane x)"

echo "== wording: engine entries say no tool word =="
ex new --lane old --pattern pair --idea "rate limit" --gate true --branch feat/old >/dev/null
jq -cn '{state: "merged", history: [
    "2026-11-01T09:00:00Z lane created from pattern pair (plugin)",
    "2026-11-01T11:00:00Z impl blocked - waits for the api key",
    "2026-11-01T11:30:00Z review blocked",
    "2026-11-01T13:00:00Z paused: main is red (until fix-main merges)",
    "2026-11-02T09:00:00Z state working -> reviewing: current node review",
    "2026-11-04T09:00:01Z state landable -> merged: PR #5 merged"],
  questions: [{id: 1, node: "impl", title: "which name", text: "which name?", at: "2026-11-01T12:00:00Z", answer: "x"}],
  facts: {pr: {number: 5, url: "https://github.com/o/r/pull/5", title: "rate limit", state: "MERGED"}}}' >"$EX_TMP/old.json"
yq -i ". *= load(\"$EX_TMP/old.json\")" "$EX_DIR/old.yaml"
ex standup backfill --lane old >/dev/null
check_eq "no engine entry names a tool word" "" "$(exl old '.standup.entries[].text' | grep -iE "$EX_TOOL")"
check "blocker: what it waits for, in words" "blocked: waits for the api key" "$(exl old '.standup.entries[1].text')"
check "blocker: a question" "blocked: which name" "$(exl old '[.standup.entries[] | select(.text | test("which name"))][0].text')"
check "blocker: on hold until another change merges" "on hold until fix-main merges: main is red" "$(exl old '[.standup.entries[] | select(.text | test("on hold"))][0].text')"
out="$(ex standup show --lane old)"
check "a PR's header is the PR" "== PR #5: rate limit" "$out"
check_eq "no tool word in show" "" "$(grep -iE "$EX_TOOL" <<<"$out")"

echo "== copy: the note to paste into Slack, grouped by ticket =="
cpnew() { ex new --lane "$1" --pattern pair --idea "$2" --gate true --branch "${4:-feat/$1}" >/dev/null
    printf '%s' "$3" >"$EX_TMP/$1.json"; yq -i ". *= load(\"$EX_TMP/$1.json\")" "$EX_DIR/$1.yaml"; }
cppr() { printf '{"state": "%s", "facts": {"pr": {"number": %s, "url": "https://github.com/o/r/pull/%s", "title": "%s", "state": "%s"}}}' "$1" "$2" "$2" "$3" "$4"; }
CP_REPO2="$EX_TMP/repo2"
git init -q -b main "$CP_REPO2" && git -C "$CP_REPO2" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
EX_REPO_SAVE="$EX_REPO" EX_DIR_SAVE="$EX_DIR"; EX_REPO="$CP_REPO2" EX_DIR="$CP_REPO2/.git/herdr-graph"
# blocked now: an agent blocker is the newest update
cpnew c1 "rate limit" "$(cppr reviewing 3083 "PAY-12 Rate limit the API" OPEN)"
ex standup add --lane c1 --type main --text "token bucket per client" >/dev/null
ex standup add --lane c1 --type review --text "renamed the flag" --reviewer alice >/dev/null
ex standup add --lane c1 --type in_review --text "in review: waiting on CI or human review" --by engine >/dev/null
ex standup add --lane c1 --type blocker --text "waits for the security review" >/dev/null
ex standup progress --lane c1 --text "writing the retry test" >/dev/null
# done: merged, listed with no summary; an excluded entry never shows
cpnew c2 "export" "$(cppr merged 3090 "Fix the export" MERGED)"
ex standup add --lane c2 --type main --text "stream rows" >/dev/null
ex standup add --lane c2 --type scope --text "an old idea, left out" >/dev/null
ex standup exclude --lane c2 --id 2 >/dev/null
ex standup add --lane c2 --type "done" --text "PR #3090 merged" --by engine >/dev/null
# no PR, no ticket: Next
cpnew c3 "Tidy the docs. Then more." '{"state": "working"}'
ex standup progress --lane c3 --text "drafting the outline" >/dev/null
# one ticket, two changes: once, both PRs
cpnew c4a "wire it" "$(cppr working 3100 "PAY-20 Wire the API" OPEN)"
ex standup progress --lane c4a --text "wiring the API" >/dev/null
cpnew c4b "wire it too" "$(cppr reviewing 3101 "PAY-20: Wire the API client" OPEN)"
ex standup add --lane c4b --type in_review --text "in review: waiting on CI or human review" --by engine >/dev/null
# a blocker that was resolved: Fixed; the ticket from the branch
cpnew c5 "search" "$(cppr working 3110 "Speed up search" OPEN)" "feat/PAY-30-search"
ex standup add --lane c5 --type blocker --text "waits on the infra team" >/dev/null
ex standup add --lane c5 --type main --text "index by prefix" >/dev/null
ex standup progress --lane c5 --text "tuning the cache" >/dev/null
out="$(ex standup copy)"
want="$(printf '%s\n' "**Standup, $(date '+%b %-d')**" "" \
    "1 change finished. 4 changes still going: 1 blocked and 3 in progress. Blocked: Rate limit the API: waits for the security review." "" \
    "**Still going**" \
    "_${EX_REPO##*/}_" \
    "- **Rate limit the API** (PAY-12): [#3083](https://github.com/o/r/pull/3083)" \
    "  - **Blocked:** waits for the security review" \
    "  - Review changes: renamed the flag (from alice)" \
    "  - Approach: token bucket per client" \
    "- **Wire the API** (PAY-20): [#3100](https://github.com/o/r/pull/3100), [#3101](https://github.com/o/r/pull/3101)" \
    "  - **In progress:** wiring the API" \
    "- **Speed up search** (PAY-30): [#3110](https://github.com/o/r/pull/3110)" \
    "  - **In progress:** tuning the cache" \
    "  - Fixed: waits on the infra team" \
    "  - Approach: index by prefix" "" \
    "**Today · $(date '+%a %b %-d')**" \
    "_${EX_REPO##*/}_" \
    "- **Fix the export**: [#3090](https://github.com/o/r/pull/3090)" "" \
    "**Next**" \
    "_${EX_REPO##*/}_" \
    "- Tidy the docs")"
check_eq "copy: the user's final layout, day first, under its repository, grouped by ticket" "$want" "$out"
check_absent "copy: an excluded entry is left out" "an old idea" "$out"
check_eq "copy: each ticket once" "1" "$(grep -c 'PAY-20' <<<"$out")"
check_eq "copy: every line is a title or heading, the summary, a block heading, a project, an item, a sub-line or a blank" "" "$(grep -vE '^([A-Z0-9][^*]*[.]|\*\*[^*].*\*\*|_[^_ ]([^_]*[^_ ])?_|- .+|  - .+|)$' <<<"$out")"
check_eq "copy: one bold status line per Working item" "3" "$(grep -cE '^  - \*\*(In progress|In review|Blocked):\*\* ' <<<"$out")"
out="$(ex standup copy --lane c2)"
check_absent "copy: an empty section is left out" "**Still going**" "$out"
cp "$EX_DIR/c1.yaml" "$EX_TMP/c1.before"
ex standup copy --lane c1 >/dev/null
check_eq "copy writes nothing" "same" "$(cmp -s "$EX_DIR/c1.yaml" "$EX_TMP/c1.before" && echo same || echo changed)"
EX_REPO="$EX_REPO_SAVE" EX_DIR="$EX_DIR_SAVE"
check "skill: prints the copy block" "lane.sh\" standup copy" "$(cat "$PLUGIN/skills/standup/SKILL.md")"
check "README: the copy format" "standup copy" "$(cat "$PLUGIN/README.md")"
check "skill: the final layout, day first, Still going with one bold status line" "**Still going**" "$(cat "$PLUGIN/skills/standup/SKILL.md")"

echo "== the blocker meaning, in the role text and the skill =="
for f in roles/implementer.md roles/fast-implementer.md roles/hotfix-implementer.md roles/atomic-implementer.md skills/standup/SKILL.md; do
    t="$(cat "$PLUGIN/$f")"
    check "$f: a blocker needs someone or something outside your control" "outside your control" "$t"
    check "$f: a local hiccup you can fix is no blocker" "is not a blocker" "$t"
done
check "skill: exclude is the user's, in the panel" "exclude" "$(cat "$PLUGIN/skills/standup/SKILL.md")"
check_absent "skill: never excludes itself" "standup exclude" "$(cat "$PLUGIN/skills/standup/SKILL.md")"
check "README: exclude and include" "standup exclude" "$(cat "$PLUGIN/README.md")"

[ -n "$EX_TMP" ] && [ -d "$EX_TMP" ] && rm -rf "${EX_TMP:?}"
unset -f ex exl cpnew cppr

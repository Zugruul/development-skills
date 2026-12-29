#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031  # each runner sets PATH for its own subshell only
# section-standupgroup.sh -- sourced by run-tests.sh; do not run standalone.
# The standup grouped by repository (src/standup.sh su_group, su_bygroup): each item carries its
# repository (the name of the lane's repository) and its project (the conventional-commit scope of its
# pull request title, else the one plugin or package folder its branch changes, else none). The
# summary (view-standup.json groups), its text and note, the copy note and the archive show one heading
# per repository under each block, no project heading; the items under it are ordered by project, an
# item with no project last; the layout is day first: Still going, then the days, newest first, each with
# its repositories under it
# (lane.sh standup summary --day, standup copy --day: one day only).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SG_TMP="$(mktemp -d)"
SG_REPO="$SG_TMP/repo"
git init -q -b main "$SG_REPO" && git -C "$SG_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
# a branch that changes one plugin folder only: its project is that folder (no scope in any title)
git -C "$SG_REPO" checkout -q -b feat/gamma
mkdir -p "$SG_REPO/plugins/gamma/scripts" && echo x >"$SG_REPO/plugins/gamma/scripts/a.sh" && echo y >"$SG_REPO/plugins/gamma/README.md"
git -C "$SG_REPO" add -A && git -C "$SG_REPO" -c user.name=t -c user.email=t@t commit -q -m "gamma work"
# a branch that changes two plugin folders: no single project
git -C "$SG_REPO" checkout -q main && git -C "$SG_REPO" checkout -q -b feat/both
mkdir -p "$SG_REPO/plugins/one" "$SG_REPO/plugins/two" && echo 1 >"$SG_REPO/plugins/one/a" && echo 2 >"$SG_REPO/plugins/two/a"
git -C "$SG_REPO" add -A && git -C "$SG_REPO" -c user.name=t -c user.email=t@t commit -q -m "both"
git -C "$SG_REPO" checkout -q main
SG_DIR="$SG_REPO/.git/herdr-graph"
sg() { (cd "$SG_REPO" && export PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SG_TMP" HERDR_GRAPH_IN_TICK=1 NO_COLOR=1 TZ=UTC && bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$SG_REPO" 2>&1); }
SG_NOW="2026-12-09T15:00:00Z"
# sgnew LANE WHERE PATCH: a lane file, then its record set (open or closed folder)
sgnew() {
    # --reuse-branch: the gamma and both lanes take the branch the fixture made for them
    sg new --lane "$1" --pattern solo --idea "make the thing" --gate true --branch "feat/$1" --reuse-branch >/dev/null
    jq -c '.' <<<"$3" >"$SG_TMP/$1.patch.json"
    yq -i -o=yaml ". *= load(\"$SG_TMP/$1.patch.json\")" "$SG_DIR/$1.yaml"
    case "$2" in closed) mkdir -p "$SG_DIR/closed"; mv "$SG_DIR/$1.yaml" "$SG_DIR/closed/$1.yaml" ;; esac
}
pr() { # number state title [mergedAt] [createdAt] [repo]
    jq -cn --argjson n "$1" --arg s "$2" --arg t "$3" --arg m "${4:-}" --arg c "${5:-}" --arg r "${6:-mono}" \
        '{number: $n, url: "https://github.com/o/\($r)/pull/\($n)", title: $t, state: $s} + (if $m != "" then {mergedAt: $m} else {} end) + (if $c != "" then {createdAt: $c} else {} end)'; }
ent() { # id type at text [ref]
    jq -cn --argjson i "$1" --arg ty "$2" --arg at "$3" --arg t "$4" --arg r "${5:-}" '{id: $i, type: $ty, at: $at, text: $t, by: "engine"} + (if $r != "" then {ref: $r} else {} end)'; }

echo "== standup group: su_scope, the scope of a pull request title =="
# shellcheck source=/dev/null
. "$PLUGIN/scripts/src/standup.sh"
sc() { jq -rn --arg t "$1" "$STANDUP_JQ"' $t | su_scope // "-"'; }
check_eq "feat(x): y gives x" "herdr-graph-engineering" "$(sc "feat(herdr-graph-engineering): standup timeline")"
check_eq "fix(x)!: y gives x" "panel" "$(sc "fix(panel)!: break it")"
check_eq "no scope gives none" "-" "$(sc "feat: plain")"
check_eq "no prefix gives none" "-" "$(sc "Plain words (not a scope): here")"

echo "== standup group: the lanes =="
# monorepo "mono", project alpha (scope of the merged PR title): done today, and still going
sgnew a1 closed "$(jq -cn --argjson p "$(pr 1 MERGED 'feat(alpha): ship the parser' 2026-12-09T10:00:00Z 2026-12-08T09:00:00Z)" \
    --argjson e1 "$(ent 1 started 2026-12-08T09:00:00Z x)" --argjson e2 "$(ent 2 'done' 2026-12-09T10:00:00Z 'PR #1 merged' https://github.com/o/mono/pull/1)" \
    '{repo: "/w/mono", state: "closed", created: "2026-12-08T08:00:00Z", history: ["2026-12-09T11:00:00Z lane closed"], facts: {pr: {state: "UNKNOWN"}, own_prs: [$p]}, standup: {entries: [$e1, $e2]}}')"
sgnew a2 open "$(jq -cn --argjson p "$(pr 2 OPEN 'feat(alpha): the cache' '' 2026-12-08T12:00:00Z)" --argjson e1 "$(ent 1 started 2026-12-08T12:00:00Z x)" \
    '{repo: "/w/mono", state: "working", created: "2026-12-08T11:00:00Z", facts: {pr: $p, own_prs: [$p]}, standup: {entries: [$e1], in_progress: {at: "2026-12-09T10:00:00Z", text: "writing the cache"}}}')"
# monorepo "mono", project beta: still going, and done yesterday
sgnew b1 open "$(jq -cn --argjson p "$(pr 3 OPEN 'fix(beta): retries' '' 2026-12-07T12:00:00Z)" --argjson e1 "$(ent 1 started 2026-12-07T12:00:00Z x)" \
    '{repo: "/w/mono", state: "working", created: "2026-12-07T11:00:00Z", facts: {pr: $p, own_prs: [$p]}, standup: {entries: [$e1], in_progress: {at: "2026-12-09T10:00:00Z", text: "adding retries"}}}')"
sgnew b2 closed "$(jq -cn --argjson p "$(pr 4 MERGED 'chore(beta): logs' 2026-12-08T16:00:00Z 2026-12-08T09:00:00Z)" --argjson e1 "$(ent 1 started 2026-12-08T09:00:00Z x)" \
    '{repo: "/w/mono", state: "closed", created: "2026-12-08T08:00:00Z", history: ["2026-12-08T17:00:00Z lane closed"], facts: {pr: {state: "UNKNOWN"}, own_prs: [$p]}, standup: {entries: [$e1]}}')"
# monorepo "mono", no scope and no branch of its own: the repository alone
sgnew n1 open "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-09T08:00:00Z x)" \
    '{repo: "/w/mono", state: "working", created: "2026-12-09T07:00:00Z", idea: "Plan the release.", standup: {entries: [$e1]}}')"
# this repository ("repo"): no scope, the branch changes plugins/gamma only: project gamma
sgnew gamma open "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-09T09:00:00Z x)" \
    '{state: "working", created: "2026-12-09T08:00:00Z", idea: "Gamma work.", standup: {entries: [$e1]}}')"
# this repository: the branch changes two plugin folders: no project
sgnew both open "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-09T09:30:00Z x)" \
    '{state: "working", created: "2026-12-09T08:30:00Z", idea: "Both folders.", standup: {entries: [$e1]}}')"
# a second repository "single", one project: no scope anywhere
sgnew s1 open "$(jq -cn --argjson p "$(pr 5 OPEN 'feat: single thing' '' 2026-12-08T10:00:00Z single)" --argjson e1 "$(ent 1 started 2026-12-08T10:00:00Z x)" \
    '{repo: "/w/single", state: "working", created: "2026-12-08T09:00:00Z", facts: {pr: $p, own_prs: [$p]}, standup: {entries: [$e1]}}')"
sgnew s2 closed "$(jq -cn --argjson p "$(pr 6 MERGED 'fix: single fix' 2026-12-09T09:00:00Z 2026-12-08T09:00:00Z single)" --argjson e1 "$(ent 1 started 2026-12-08T09:00:00Z x)" \
    '{repo: "/w/single", state: "closed", created: "2026-12-08T08:00:00Z", history: ["2026-12-09T09:30:00Z lane closed"], facts: {pr: {state: "UNKNOWN"}, own_prs: [$p]}, standup: {entries: [$e1]}}')"

check_eq "every fixture lane has its lane file" "a1 a2 b1 b2 both gamma n1 s1 s2" \
    "$(for f in "$SG_DIR"/*.yaml "$SG_DIR"/closed/*.yaml; do basename "$f" .yaml; done | sort | xargs)"

echo "== standup group: the summary object =="
out="$(sg standup summary --json --now "$SG_NOW")"
check_eq "the groups, one per repository" '["mono","repo","single"]' "$(jq -c '[.groups[].label]' <<<"$out")"
check_eq "a group names its repository only" '{"repo":"mono","project":null,"label":"mono"}' "$(jq -c '.groups[0]' <<<"$out")"
check_eq "still going: each item's repository and project" \
    '[["a2","mono","alpha"],["b1","mono","beta"],["both","repo",null],["gamma","repo","gamma"],["n1","mono",null],["s1","single",null]]' \
    "$(jq -c '[.still_going[] | [.lanes[0].lane, .repo, .project]] | sort' <<<"$out")"
check_eq "done lines: each item's repository and project" '[[1,"mono","alpha"],[4,"mono","beta"],[6,"single",null]]' \
    "$(jq -c '[.days[].done[] | [.pr.n, .repo, .project]] | sort' <<<"$out")"
check_eq "the summary matches the contract" "" \
    "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def standupSummary -f "$PLUGIN/tests/view-schema.jq" <<<"$out" 2>&1)"

echo "== standup group: the text, day first =="
out="$(sg standup summary --now "$SG_NOW")"
# the lines of one top block (Still going or a day): from its heading to the next blank line
block() { awk -v h="$1" '$0 == h { on = 1; next } on && $0 == "" { exit } on { print }' <<<"$2"; }
check_eq "text: the top blocks, Still going first, then the days, newest first" \
    "Still going (started earlier, not finished)|Today · Wed Dec 9|Yesterday · Tue Dec 8" "$(grep -E '^[A-Z]' <<<"$out" | grep -vE '^(Standup since|[0-9]+ change|Nothing)' | paste -sd '|' -)"
g="$(block "Still going (started earlier, not finished)" "$out")"
check_eq "text: Still going holds one heading per repository, in order" "mono|repo|single" \
    "$(grep -E '^  [^ ]' <<<"$g" | sed 's/^  //' | paste -sd '|' -)"
check_eq "text: Still going: a repository's items by project, no project last" "The cache|Retries|Plan the release|Gamma work|Both folders|Single thing" \
    "$(grep -E '^   [^ ]' <<<"$g" | sed -E 's/^   . //; s/  [0-9]+ days?$//; s/  today$//' | paste -sd '|' -)"
check "text: Still going: alpha's going item first under mono" "$(printf '  mono\n   ◐ The cache  1 day\n     writing the cache  #2')" "$g"
t="$(block "Today · Wed Dec 9" "$out")"
check_eq "text: a day holds several repositories, in order, each with its items" \
    "$(printf '  mono\n   ✓ Ship the parser  #1\n  single\n   ✓ Single fix  #6')" "$t"
y="$(block "Yesterday · Tue Dec 8" "$out")"
check_eq "text: yesterday holds beta only" "$(printf '  mono\n   ✓ Logs  #4')" "$y"
check_absent "text: a repository with nothing finished shows under no day" "  repo" "$t$y"
check_absent "text: no project heading" "(alpha)" "$out"

echo "== standup group: the note, day first =="
out="$(sg standup summary --note --now "$SG_NOW")"
check "note: Still going first, one italic heading per repository, its items by project" "$(printf '**Still going**\n_mono_\n- **The cache**: [#2](https://github.com/o/mono/pull/2)\n  - **In progress:** writing the cache\n- **Retries**: [#3](https://github.com/o/mono/pull/3)\n  - **In progress:** adding retries\n- **Plan the release**\n  - **In progress:** started\n_repo_')" "$out"
check "note: today, its repositories in order" "$(printf '**Today · Wed Dec 9**\n_mono_\n- **Ship the parser**: [#1](https://github.com/o/mono/pull/1)\n_single_\n- **Single fix**: [#6](https://github.com/o/single/pull/6)')" "$out"
check "note: yesterday after today" "$(printf '\n\n**Yesterday · Tue Dec 8**\n_mono_\n- **Logs**: [#4](https://github.com/o/mono/pull/4)')" "$out"
check_eq "note: the block order" "**Still going**|**Today · Wed Dec 9**|**Yesterday · Tue Dec 8**" "$(grep -E '^\*\*(Still|Today|Yesterday)' <<<"$out" | paste -sd '|' -)"

echo "== standup group: the copy note, day first =="
out="$(sg standup copy)"
check "copy: alpha's working item first under mono, in Still going" "$(printf '**Still going**\n_mono_\n- **feat(alpha): the cache**: [#2](https://github.com/o/mono/pull/2)\n  - **In progress:** writing the cache')" "$out"
check "copy: a no-ticket, no-PR item is Next in its group" "$(printf '**Next**\n_mono_\n- Plan the release')" "$out"
check_eq "copy: Still going before Next" "**Still going**|**Next**" "$(grep -E '^\*\*(Still|Next|Today|Yesterday)' <<<"$out" | paste -sd '|' -)"

echo "== standup group: one day (--day) =="
out="$(sg standup copy --day 2026-12-09 --now "$SG_NOW")"
check_eq "copy --day: the title, the line of that day, the day block" \
    "$(printf '**Standup, Wed Dec 9**\n\n2 changes finished on Wed Dec 9, in 2 projects.\n\n**Today · Wed Dec 9**\n_mono_\n- **Ship the parser**: [#1](https://github.com/o/mono/pull/1)\n_single_\n- **Single fix**: [#6](https://github.com/o/single/pull/6)')" "$out"
check_eq "summary --day --note is the same note" "$out" "$(sg standup summary --day 2026-12-09 --note --now "$SG_NOW")"
dj="$(sg standup summary --day 2026-12-08 --json --now "$SG_NOW")"
check_eq "summary --day --json: that day only, no Still going" '[["2026-12-08"],0,["mono"]]' "$(jq -c '[[.days[].day], (.still_going | length), [.groups[].label]]' <<<"$dj")"
check "summary --day: the text of that day" "$(printf 'Yesterday · Tue Dec 8\n  mono\n   ✓ Logs  #4')" "$(sg standup summary --day 2026-12-08 --now "$SG_NOW")"
check "copy --day: a day with nothing finished" "Nothing finished on Mon Dec 7." "$(sg standup copy --day 2026-12-07 --now "$SG_NOW")"
check "summary --day: a bad day is refused" "--day must be a day" "$(sg standup summary --day yesterday)"

echo "== standup group: the archive =="
sg standup archive --run --now 2026-12-30T15:00:00Z >/dev/null
aj="$(sg standup archive --json)"
check_eq "archive: the groups" '["mono","single"]' "$(jq -c '[.groups[].label]' <<<"$aj")"
check_eq "archive: an entry carries its group" '"alpha"' "$(jq -c '[.days[].entries[] | select(.lane == "a1")][0].project' <<<"$aj")"
check_eq "archive: matches the contract" "" \
    "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def standupArchive -f "$PLUGIN/tests/view-schema.jq" <<<"$aj" 2>&1)"
out="$(sg standup archive)"
for g in "mono" "single"; do
    check_eq "archive text: heading '$g' once" "1" "$(grep -cxF -- "$g" <<<"$out")"
done
check "archive text: a done line under its group" "$(printf 'mono\n  Tue Dec 8\n   ✓ Logs')" "$out"
# an archive record from before the groups: the repository of the lane folder, no project
printf '%s\n' '{"kind":"day","day":"2026-11-01","archived_at":"2026-11-20T00:00:00Z","done":[{"key":"k","name":"Old thing","name_from":"pr","pr":null,"lanes":[],"at":"2026-11-01T10:00:00Z"}]}' >>"$SG_DIR/standup-archive.jsonl"
check "archive text: an old record goes under this repository" "$(printf 'repo\n  Sun Nov 1\n   ✓ Old thing')" "$(sg standup archive)"

rm -rf "${SG_TMP:?}"

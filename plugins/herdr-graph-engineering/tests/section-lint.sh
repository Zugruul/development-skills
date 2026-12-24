#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal skill and role text
# section-lint.sh -- sourced by run-tests.sh; do not run standalone.
# Static contracts: frontmatter, no Python, every referenced script exists, every shipped
# pattern and role is valid, the plugin stands on herdr alone, and the skills keep the rules.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== lint: frontmatter / scripts / patterns / roles / standalone =="

for skill in orchestrate display concurrency feedback-loop afk auto-merge auto-done auto-close auto-open-plans auto-open-files force-close-lane auto-update auto-compact ignore-ci-gates settings definition-of-lane-done gate-policy session-monitor preferred-agents ingest note servers data-rules standup regenerate-standup epic lifecycle artifact-proofs auto-resolve-conflicts; do
    f="$PLUGIN/skills/$skill/SKILL.md"
    head="$(sed -n '2,/^---$/p' "$f" 2>/dev/null)"
    check "$skill: frontmatter name matches its directory" "name: $skill" "$head"
    desc="$(grep '^description: ' <<<"$head")"
    check "$skill: has a description" "description: " "$desc"
    check_absent "$skill: description has no angle brackets (Codex rejects them)" "<" "$desc"
    check_absent "$skill: description has no closing angle brackets" ">" "$desc"
done
# macOS kills a copy of an Apple program at its start and scans the file; a copy deleted during that scan
# left syspolicyd in an endless loop, and then no new script on the host could start. Link to it instead.
check "no test copies a system program to run it" "none" "$(grep -nE '(^|[^[:alnum:]_-])cp (-[[:alpha:]]+ )*"?([$][(](command -v|which|type -P)|(/usr)?/s?bin/)' "$PLUGIN"/tests/*.sh | cut -c1-200 | grep . || echo none)"
check_rc "every skill directory is covered above" 29 "$(find "$PLUGIN/skills" -name SKILL.md | wc -l | tr -d ' ')"
ig="$(cat "$PLUGIN/skills/ingest/SKILL.md" 2>/dev/null)"
check "ingest: starts a lane through ingest.sh new" 'bash "../../scripts/ingest.sh" new' "$ig"
check "ingest: renders a preset of monitors-extended when it is installed" "preset.sh ingest-render" "$ig"
check "ingest: asks once to confirm before it starts a lane" "Ask once to confirm" "$ig"
check "ingest: the gate is the user's approved command" "approved gate" "$ig"
check "ingest: credentials only from the environment or a connector" "never in a file" "$ig"
check "ingest: writeback stays off" "writeback" "$ig"
check "ingest: mode propose by default" "mode propose" "$ig"
check "ingest: the panel's INGESTION section" "INGESTION" "$ig"
rs="$(cat "$PLUGIN/skills/regenerate-standup/SKILL.md" 2>/dev/null)"
check "regenerate-standup: runs the summary since the start or a day" 'standup summary --repo <repository> --since <start|YYYY-MM-DD>' "$rs"
check "regenerate-standup: a project is left out only on the user's word" "ask the user before you leave it out" "$rs"
check "regenerate-standup: never deletes a lane file or an archive line" "never deletes or edits a lane file" "$rs"
check "regenerate-standup: says how to see it in the panel" "standup settings --repo <repository> --since start" "$rs"
check "orchestrate: checks it is inside Herdr first" 'bash "../../scripts/check.sh"' "$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"

py="$(find "$PLUGIN" -name '*.py' -not -path '*/node_modules/*' | sed "s#^$PLUGIN/##")"  # panel/node_modules is never committed (the bundle is); a package there may carry Python
check_rc "no Python files in the plugin" 0 "${#py}"
# ShellCheck cannot parse a file with a directive before one branch of a case (SC1124): put it before the case
bad="$(awk 'FNR == 1 { d = 0 } d && !/^[[:space:]]*(case|for) / && /^[[:space:]]*[^()#]+\)([[:space:]]|$)/ { print FILENAME ":" FNR } { d = /^[[:space:]]*# shellcheck / }' \
    "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh "$PLUGIN"/tests/*.sh)"
check_eq "no shellcheck directive stands before a case branch" "" "$bad"
while IFS= read -r ref; do
    ok=0; [[ -f "$PLUGIN/scripts/$ref" ]] || ok=1
    check_rc "skills name an existing script: $ref" 0 "$ok"
done < <(grep -rhoE '(\.\./\.\./scripts/|`)[a-z-]+\.sh' "$PLUGIN/skills" | sed -E 's#^(\.\./\.\./scripts/|`)##' | sort -u)
for p in "$PLUGIN"/patterns/*.yaml; do
    check "shipped pattern is valid: $(basename "$p")" "PATTERN OK" "$(XDG_CONFIG_HOME=/nonexistent bash "$PLUGIN/scripts/check-pattern.sh" "$p" 2>&1)"
done
for r in "$PLUGIN"/roles/*.md; do
    front="$(awk 'NR==1 && /^---$/ {f=1; next} f && /^---$/ {exit} f' "$r" | yq -o=json '.' 2>/dev/null)"
    name="$(basename "$r" .md)"
    check "role $name: frontmatter name matches the file" "$name" "$(jq -r '.name // ""' <<<"$front")"
    check "role $name: access is read or write" "ok" "$(jq -r 'if (.access | IN("read", "write")) then "ok" else "bad" end' <<<"$front")"
    for s in "## Objective" "## Boundaries" "## Output" "## Ask" "## End" "NODE {node} RESULT:"; do
        check "role $name: has '$s'" "$s" "$(cat "$r")"
    done
done

orch="$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"
for dep in worktree agent prompt listen; do
    check "orchestrate: uses the herdr $dep skill" "herdr:$dep" "$orch"
done
check "orchestrate: lane files are written only by lane.sh" "written **only** by \`lane.sh\`" "$orch"
check "orchestrate: never trusts done" "Never trust \"done\" from an agent" "$orch"
check "orchestrate: retries only through lane.sh" "Retry only through \`lane.sh retry\`" "$orch"
check "orchestrate: asks before anything outside the lane" "**Ask before** marking a pull request ready" "$orch"
check "orchestrate: never merges" "**Never** merge" "$orch"
check "orchestrate: read-only nodes are checked" "Any change fails the node" "$orch"
check "orchestrate: asks which installed kind runs an agent node" "--list" "$orch"
check "orchestrate: offers a standing kind choice per role" "--remember" "$orch"
check "orchestrate: offers the other installed kinds after a failure" "--without" "$orch"
check "orchestrate: expects startup dialogs and relays them exactly" "Startup dialogs" "$orch"
check "orchestrate: offers standing answers to startup dialogs" "standing answer" "$orch"
check "readme: documents listing the installed kinds" "--list" "$(plugin_docs)"
check "display: only reads" "This skill only reads" "$(cat "$PLUGIN/skills/display/SKILL.md")"
dsp="$(cat "$PLUGIN/skills/display/SKILL.md")"
check "display: toggles the Herdr panel" "herdr plugin action invoke herdr-graph-engineering.graph.toggle" "$dsp"
check "display: falls back to text" 'bash "../../scripts/status.sh" --text' "$dsp"
check "display: never edits the user's Herdr config" "never edit the user's Herdr config yourself" "$dsp"
check "orchestrate: offers the panel install and asks first" "run it only if the user says yes" "$orch"
check "orchestrate: keeps the sidebar tokens current" 'status.sh" --tokens' "$orch"
check "orchestrate: panel answers count as chat answers" "Answer for lane <lane>" "$orch"
check "orchestrate: lane.sh answer only for a recorded question (review round 4)" 'A `recorded question <id>`: record it (`lane.sh answer --id <id>`)' "$orch"
check "orchestrate: a live ask or a legacy item is never lane.sh answer" 'A `live ask` or a `legacy item` is no recorded question: never `lane.sh answer`' "$orch"

echo "== lint: no git worktree prune outside a test's own scratch repository =="
# `git -C "" worktree prune` acts on the current folder's repository: from a lane worktree, the
# user's real one. Prune deletes record folders that hold another tool's data. Scripts never prune;
# a section prunes only through scratch_prune, which refuses any repository outside the temp folder.
# prune_calls: the lines of stdin that run git worktree prune, in any form (with or without -C or -c,
# after cd or &&): every `worktree prune` but in a comment line and in the warning "never run git worktree prune"
prune_calls() { grep -vE '^[[:space:]]*#' | sed -E 's/[Nn]ever run git worktree prune//g' | grep -E 'worktree prune'; }
check_absent "no script runs git worktree prune" "worktree prune" "$(cat "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh | prune_calls)"
# every section but this one, whose own lines only name the command
check_absent "no section prunes but through scratch_prune" "worktree prune" "$(for f in "$PLUGIN"/tests/section-*.sh; do [ "${f##*/}" = section-lint.sh ] || cat "$f"; done | prune_calls)"
check "lint: finds a bare prune (the current folder's repository)" "git worktree prune" "$(printf '    git worktree prune\n' | prune_calls)"
check "lint: finds a prune after cd" "git worktree prune" "$(printf 'cd "$X" && git worktree prune\n' | prune_calls)"
check "lint: finds a prune with -c" "worktree prune" "$(printf 'git -c k=v worktree prune\n' | prune_calls)"
check "lint: finds a prune with -C" "worktree prune" "$(printf '  git -C "$A" worktree prune\n' | prune_calls)"
check_absent "lint: a comment line is no prune" "prune" "$(printf '  # never `git worktree prune` here\n' | prune_calls)"
check_absent "lint: the warning text is no prune" "prune" "$(printf 'msg="... never run git worktree prune (it deletes them)"\n' | prune_calls)"
LP_TMP="$(mktemp -d)"
git init -q -b main "$LP_TMP/r" && git -C "$LP_TMP/r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m i
git -C "$LP_TMP/r" worktree add -q "$LP_TMP/w" -b w && rm -rf "${LP_TMP:?}/w"
check_rc "scratch_prune refuses an empty repository (it would be the current folder's)" 1 "$( (cd "$LP_TMP/r" && scratch_prune "") >/dev/null 2>&1; echo $?)"
check "and pruned nothing" "w" "$(ls "$LP_TMP/r/.git/worktrees" 2>/dev/null)"
check_rc "scratch_prune refuses a repository outside the temp folder" 1 "$(scratch_prune "$PLUGIN" >/dev/null 2>&1; echo $?)"
check_rc "scratch_prune prunes a scratch repository in the temp folder" 0 "$(scratch_prune "$LP_TMP/r" >/dev/null 2>&1; echo $?)"
check_eq "whose stale record goes" "" "$(ls "$LP_TMP/r/.git/worktrees" 2>/dev/null)"
rm -rf "${LP_TMP:?}"

echo "== lint: the worktree path follows the target repository =="
rt="$(cat "$PLUGIN/references/router.md")"
check "router: the target repository is the git toplevel of the checkout being changed" "git -C <target> rev-parse --show-toplevel" "$rt"
check "router: only the target's own instructions set the location" "only from that repository's own instructions" "$rt"
check "router: an enclosing repository's rule never applies to a nested clone" "never applies to a nested standalone clone" "$rt"
check "router: not inside another repository's working tree" "inside another repository's working tree" "$rt"

echo "== lint: every brief follows the brief format =="
bf="$(cat "$PLUGIN/references/brief-format.md" 2>/dev/null)"
check "brief format: shipped as a reference" "# Brief format" "$bf"
check "brief format: a recommended template, not a strict schema" "not a strict schema" "$bf"
check "brief format: the role body comes first" "the role file's body" "$bf"
check "brief format: a Brief section follows" "## Brief" "$bf"
check "brief format: a numbered list of asks" "numbered list" "$bf"
check "brief format: a false premise means stop and ask" "stop and ask" "$bf"
check "brief format: the exact gate command" "exact gate command" "$bf"
check "brief format: sections may be added or skipped" "Out of scope" "$bf"
check "brief format: role-specific parts keep their own reference" "review-brief.md" "$bf"
check "orchestrate: briefs follow the brief format" "../../references/brief-format.md" "$orch"
check "readme: names the brief format" "references/brief-format.md" "$(plugin_docs)"

echo "== lint: reviews keep the grouped format =="
rb="$(cat "$PLUGIN/references/review-brief.md")"
rs="$(cat "$PLUGIN/references/review-summary.md")"
check "orchestrate: one COMMENT review per pull request" "**one \`COMMENT\` review** holding every new inline finding" "$orch"
check "orchestrate: the summary is the review body" "whose **body is the summary**" "$orch"
check "orchestrate: a finding found twice is posted once" "**a finding two reviewers found is posted once**" "$orch"
check "orchestrate: the body is put in with a PUT" "gh api -X PUT repos/<owner>/<repo>/pulls/<n>/reviews/<review id>" "$orch"
check "orchestrate: the posted review is verified" "its state is still \`COMMENTED\`" "$orch"
check "summary: the count line, blocking split from non-blocking" "**<N> findings (<B> blocking, <M> non-blocking):**" "$rs"
check "summary: the numbered findings table" "| # | Severity | Finding | Where |" "$rs"
check "summary: worth a look" "Worth a look (not confirmed, not posted inline)" "$rs"
check "summary: checked and found correct" "Checked and found correct" "$rs"
check "summary: all fix prompts in one block" "Prompt for AI Agents (all findings)" "$rs"
check "brief: the proof standard" "## Proof standard" "$rb"
check "brief: the draft format" "## Draft format" "$rb"
check "brief: the comment format" "## Comment format" "$rb"
check "brief: never approve or merge" "Never mark a pull request ready, approve it, request changes, merge it or push to its branch" "$rb"
check "poster: one COMMENT review with the placeholder body" "with the body \`Review summary to follow.\`" "$(cat "$PLUGIN/roles/poster.md")"

leak="$(grep -rnoiE 'herdr-simple-orchestrate|orchestrate-code-reviews|spec-workflow|herdr-development-skills|\.neural-network|board\.sh|herdr_ctl\.py' "$PLUGIN" --include='*.md' --include='*.sh' --include='*.yaml' --include='*.json' --exclude-dir=tests || true)"
check_rc "the plugin stands on herdr alone" 0 "${#leak}"
[[ -n "$leak" ]] && echo "     $leak"
v1="$(jq -r .version "$PLUGIN/.claude-plugin/plugin.json")"
v2="$(jq -r .version "$PLUGIN/.codex-plugin/plugin.json")"
check "claude and codex manifests carry the same version" "$v1" "$v2"
check "the claude manifest requires herdr only" '["herdr"]' "$(jq -c .dependencies "$PLUGIN/.claude-plugin/plugin.json")"

echo "== lint: bash 3.2 (the macOS default) =="
# case change, @ operators, associative arrays, namerefs, mapfile, coproc, |& &>> ;& ;;&
BASH4_RE='\$\{!?[A-Za-z_0-9]+(\[[^]]*\])?(\^|,|@[A-Za-z])|(^|[;&|({[:space:]])((declare|local|typeset|readonly)[[:space:]]+-[A-Za-z]*[Ang]|(mapfile|readarray|coproc)([[:space:]]|$)|shopt[[:space:]]+-s[[:space:]]+globstar)|(^|[^|\\])\|&([^&]|$)|&>>|;;?&[[:space:]]*(#.*)?$'
bash4() { grep -nE "$BASH4_RE" "$@" | grep -vE '^([^:]*:)?[0-9]+:[[:space:]]*#'; }
# shellcheck disable=SC2016  # literal shell text
for s in 'echo "${cmd^^}"' 'echo "${t,,}"' 'echo "${t^}"' 'echo "${a[0],,}"' 'echo "${x@Q}"' 'declare -A m' '  local -n ref=x' \
    'mapfile -t a <f' 'x | readarray a' 'coproc cat' 'shopt -s globstar' 'a |& b' 'a &>>log' '  x) y ;&' '  x) y ;;&'; do
    check_rc "the bash 4 check refuses: $s" 0 "$(bash4 <<<"$s" >/dev/null; echo $?)"
done
# shellcheck disable=SC2016
for s in 'echo "${a[@]}" "${x:-,}" "${x#,}" "${x//,/ }" "${!a[@]}"' 'declare -a a; local x=1' 'a 2>&1 || b &>/dev/null' "RE='!=|&&|\\|\\|'" '  x) y ;;' '# never ${x^^}'; do
    check_rc "the bash 4 check allows: $s" 1 "$(bash4 <<<"$s" >/dev/null; echo $?)"
done
found="$(find "$PLUGIN/scripts" "$PLUGIN/tests/fixtures/stub-herdr" -type f \( -name '*.sh' -o -name herdr \) -print0 | while IFS= read -r -d '' f; do bash4 /dev/null "$f"; done)"
check_rc "no bash-4-only syntax in the scripts" 0 "${#found}"
[[ -n "$found" ]] && echo "     $found"
# F14: under set -u, bash 3.2 stops at "${a[@]}" of an empty array (unbound variable). Every array
# expansion in the scripts is written ${a[@]+"${a[@]}"}, the same text on bash 4 and later.
unguarded() { grep -nE '(^|[^+])"\$\{[A-Za-z_][A-Za-z0-9_]*\[@\]\}"' "$@" | grep -vE '^([^:]*:)?[0-9]+:[[:space:]]*#'; }
# shellcheck disable=SC2016
for s in 'cmd "${args[@]}"' 'for f in "${fs[@]}"; do'; do
    check_rc "the array check refuses: $s" 0 "$(unguarded <<<"$s" >/dev/null; echo $?)"
done
# shellcheck disable=SC2016
for s in 'cmd ${args[@]+"${args[@]}"}' 'echo "${#a[@]}" "${!a[@]}" "$@"' '# "${a[@]}"'; do
    check_rc "the array check allows: $s" 1 "$(unguarded <<<"$s" >/dev/null; echo $?)"
done
found="$(find "$PLUGIN/scripts" -type f -name '*.sh' -print0 | while IFS= read -r -d '' f; do unguarded /dev/null "$f"; done)"
check_eq "no unguarded array expansion in the scripts (bash 3.2 with set -u)" "" "$found"
# bash 3.2 matches the parentheses of $( ... ) before it parses the inside: a case pattern without
# a leading ( closes it early (a syntax error at run time that bash -n never sees); so does a
# parenthesis or quote in a here-document inside one, and an open quote (an apostrophe) in a comment
# inside one. tests/bash32-scan.sh finds all three.
scan32() { bash "$HERE/bash32-scan.sh" "$@" 2>&1; }
LINT32="$(mktemp -d)"
# shellcheck disable=SC2016
for s in 'x="$(case "$a" in b) echo 1 ;; esac)"' 'x=$(for n in a; do case $n in *[!a-z]*) continue ;; esac; done)' \
    'cat <(case a in a) echo x ;; esac)' $'x="$(cat <<E\nit (is)\nE\n)"' 'x="$(echo "$(case a in a) :;; esac)")"' \
    $'x="$(\n# the lane\'s name\necho a)"' $'cat <(\necho a # a) b\n)'; do
    printf '%s\n' "$s" >"$LINT32/bad.sh"
    check_rc "the bash 3.2 scan refuses: $s" 1 "$(scan32 "$LINT32/bad.sh" >/dev/null; echo $?)"
done
# shellcheck disable=SC2016
for s in 'x="$(case "$a" in (b) echo 1 ;; (*) echo 2 ;; esac)"' 'case $a in b) x="$(echo ")")" ;; esac' \
    $'x=$(cat <<E\nplain\nE\n)' $'cat <<E\nit (is) fine\nE' 'x="$(echo "${a//)/}" $((1 + (2))) "#)" )" # it is a case a) b' \
    $'x="$(\n# a (b) "c"\necho a)" # it\'s a comment outside' \
    'x="$(jq -r '"'"'.a | if . then "x)" else "y" end'"'"' <<<"$j")"'; do
    printf '%s\n' "$s" >"$LINT32/good.sh"
    check_rc "the bash 3.2 scan allows: $s" 0 "$(scan32 "$LINT32/good.sh" >/dev/null; echo $?)"
done
rm -rf "${LINT32:?}"
found="$(find "$PLUGIN/scripts" "$PLUGIN/tests" -type f \( -name '*.sh' -o -name herdr \) -not -path '*/node_modules/*' -print0 | xargs -0 bash "$HERE/bash32-scan.sh" 2>&1)"
check_eq "no case pattern or here-document that bash 3.2 cuts inside a command substitution" "" "$found"
# the panel's node test checks the same limit (review-r4.test.tsx); this one runs without node
orch_bytes="$(wc -c <"$PLUGIN/skills/orchestrate/SKILL.md" | tr -d ' ')"
check_rc "orchestrate SKILL.md is under 25000 bytes (it is $orch_bytes)" 0 "$([ "$orch_bytes" -lt 25000 ] && echo 0 || echo 1)"
# F15: bash 3.2 has no BASHPID; self_pid (src/lockid.sh) gives a subshell's own pid there too
# shellcheck disable=SC2016
check_eq "BASHPID is read only by self_pid" "" "$(grep -rn 'BASHPID' "$PLUGIN/scripts" | grep -v '^[^:]*src/lockid.sh:' | grep -vE ':[0-9]+:[[:space:]]*#')"
# shellcheck disable=SC2016
LINT_SP="$(mktemp)"
sp="$(bash -c 'unset BASHPID; . "$1/scripts/src/common.sh"; ( self_pid; sh -c "echo \$PPID" >"$2"; echo "$SELF_PID $$" )' _ "$PLUGIN" "$LINT_SP")"
check_eq "without BASHPID, self_pid in a subshell is that subshell's pid" "$(cat "$LINT_SP" 2>/dev/null)" "${sp%% *}"
check "and not the top shell's" "differs" "$([ -n "${sp%% *}" ] && [ "${sp%% *}" != "${sp##* }" ] && echo differs || echo "same: $sp")"
rm -f "$LINT_SP"
# bash 3.2 matches a range in a glob (a case pattern, [[ == ]], ${x//...}) by the locale's
# collation: under en_US.UTF-8, [a-z] is "a A b B ... z" and takes upper case too, [a-f] takes
# A to E. A glob class meant for lower case or hex spells its letters out; a regex (=~, grep, sed,
# jq) is not affected.
globrange() { grep -noE '(\*\[!|\$\{[A-Za-z_][A-Za-z0-9_]*//?\[[!^]?)[^]]*\]' "$@" | awk '{ m = $0; sub(/^([^:]*:)?[0-9]+:/, "", m) } m ~ /[a-z]-[a-z]/ && m !~ /A-Z|A-F/ { print; f = 1 } END { exit !f }'; }
# shellcheck disable=SC2016
for s in 'case "$s" in *[!a-z0-9-]*) x ;; esac' 'k="${k//[!0-9a-f]/}"' 'for p in ${lower//[^a-z0-9]/ }; do' '[[ $s == *[!a-z]* ]]'; do
    check_rc "the glob range check refuses: $s" 0 "$(globrange <<<"$s" >/dev/null; echo $?)"
done
# shellcheck disable=SC2016
for s in 'case "$s" in *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) x ;; esac' 'k="${k//[^A-Za-z0-9._-]/_}"' "sed -E 's/[^a-z]+//'" '[[ $s =~ ^[a-z]+$ ]]'; do
    check_rc "the glob range check allows: $s" 1 "$(globrange <<<"$s" >/dev/null; echo $?)"
done
found="$(find "$PLUGIN/scripts" -type f -name '*.sh' -print0 | while IFS= read -r -d '' f; do globrange /dev/null "$f"; done)"
check_eq "no lower-case or hex range in a bash glob (bash 3.2 collates it with upper case)" "" "$found"
LINT_GR="$(bash -c 'case Bad in *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) echo refused ;; *) echo accepted ;; esac')"
check_eq "a spelled-out lower-case class refuses upper case on this bash" "refused" "$LINT_GR"
# jq 1.7 (the macOS /usr/bin/jq) has no trim, ltrim or rtrim builtin (jq 1.7.1 and later do): a
# program that calls one defines it
found="$(grep -rlE '(\||\(|;|map\() *(trim|ltrim|rtrim)' "$PLUGIN/scripts" | while IFS= read -r f; do
    for w in trim ltrim rtrim; do
        ! grep -qE "(\\||\\(|;|map\\() *$w([^a-z_]|\$)" "$f" || grep -qE "def $w:" "$f" || echo "$f: $w"
    done
done)"
check_eq "a jq program that calls trim, ltrim or rtrim defines it (jq 1.7 has none)" "" "$found"
# jq 1.7 reads "reduce ... (...) as \$v" as a syntax error (jq 1.8 allows it): written
# "(reduce ... (...)) as \$v", the same program works on both
jqreduceas() { perl -0777 -ne 'while (/\b(reduce|foreach)\b(?:[^()]|(\((?:[^()]++|(?2))*\)))*?\bas\s+\$\w+\s*(\((?:[^()]++|(?3))*\))\s*as\s+[\$\[\{]/g) { print "$ARGV:", (substr($_, 0, $-[0]) =~ tr/\n//) + 1, "\n" }' "$@"; }
# shellcheck disable=SC2016
check_eq "the jq reduce check finds a bare reduce bound with as" "-:1" "$(printf '%s\n' 'reduce .[] as $x (0; . + $x) as $n | $n' | jqreduceas -)"
# shellcheck disable=SC2016
check_eq "the jq reduce check allows a parenthesized one" "" "$(printf '%s\n' '(reduce .[] as $x (0; . + $x)) as $n | $n' | jqreduceas -)"
found="$(find "$PLUGIN/scripts" -type f -name '*.sh' -print0 | while IFS= read -r -d '' f; do jqreduceas "$f"; done)"
check_eq "no jq reduce or foreach bound with as without parentheses (jq 1.7)" "" "$found"
# bash 3.2 brace-expands a double-quoted "{a, b}" inside a "$( ... )" that is a command's argument
# (check x "$(f "{\"a\": 1, \"b\": 2}")" passes f two words, "a": 1 and "b": 2); in an assignment
# (x="$( ... )") it does not, so the text goes into a variable first
braceinsub() { perl -0777 -ne 'my $t = $_; $t =~ s/^[ \t]*#[^\n]*$//mg; while ($t =~ /"\$\(((?:[^()]|\((?1)\))*)\)"/g) { my $in = $1; my $pre = substr($t, 0, $-[0]); $in =~ s/\$(\((?:[^()]++|(?1))*\))/X/g; next if $pre =~ /(?:^|[\s;(])[A-Za-z_][A-Za-z0-9_]*(?:\[[^]]*\])?\+?=$/ || $pre =~ /\n[ \t]*#[^\n]*$/; while ($in =~ /"((?:[^"\\]|\\.)*)"/g) { if ($1 =~ /(?<!\\)\{[^{}]*,[^{}]*(?<!\\)\}/) { print "$ARGV:", ($pre =~ tr/\n//) + 1, "\n"; last } } }' "$@"; }
# shellcheck disable=SC2016
check_eq "the brace check finds a brace list in a \$( ) command argument" "-:1" "$(printf '%s\n' 'check x "$(f "{\"a\": 1, \"b\": $y}")"' | braceinsub -)"
# shellcheck disable=SC2016
check_eq "the brace check allows an assignment and single quotes" "" "$(printf '%s\n' 'x="$(f "{\"a\": 1, \"b\": 2}")"' 'check x "$(f '"'"'{"a": 1, "b": 2}'"'"')"' | braceinsub -)"
# a double-quoted brace list inside a single-quoted program is expanded too; a nested $( ) is not
# shellcheck disable=SC2016
LINT_BR='check x "$(jq '\''test("^[a-z]{0,63}$")'\'' <<<"$s")"'
check_eq "the brace check finds a double-quoted brace list inside a single-quoted program" "-:1" "$(braceinsub - <<<"$LINT_BR")"
# shellcheck disable=SC2016
LINT_BR='sw "$(jq --argjson l "$(jq -c '\''{a, b}'\'' <<<"$x")" .)"'
check_eq "the brace check allows a single-quoted program in a nested \$( )" "" "$(braceinsub - <<<"$LINT_BR")"
found="$(find "$PLUGIN/scripts" "$PLUGIN/tests" -type f -name '*.sh' -not -name section-lint.sh -not -path '*/node_modules/*' -print0 | while IFS= read -r -d '' f; do braceinsub "$f"; done)"
check_eq "no brace list in a double-quoted string of a \$( ) command argument (bash 3.2)" "" "$found"

echo "== lint: the fast pattern =="
fast="$PLUGIN/patterns/fast.yaml"
check "fast: shipped and valid" "PATTERN OK" "$(XDG_CONFIG_HOME=/nonexistent bash "$PLUGIN/scripts/check-pattern.sh" "$fast" 2>&1)"
fjson="$(yq -o=json '.' "$fast" 2>/dev/null)"
check "fast: the lean role implements" "fast-implementer" "$(jq -r '.nodes.impl.agent // ""' <<<"$fjson")"
check "fast: the draft pull request opens right after impl" "draft impl" "$(jq -r '[.nodes.pr.pr, (.nodes.pr.needs // [] | join(","))] | join(" ")' <<<"$fjson")"
check "fast: the gate runs after the pull request is open" "pr" "$(jq -r '.nodes.tests.needs // [] | join(",")' <<<"$fjson")"
check "fast: a failing gate goes back to the implementer" "impl fail" "$(jq -r '[.nodes.tests.retry.to, .nodes.tests.retry.on] | join(" ")' <<<"$fjson")"
check "fast: done is the gate and the draft pull request" '[{"gate":"tests"},"draft-pr"]' "$(jq -c '.done' <<<"$fjson")"
fr="$(cat "$PLUGIN/roles/fast-implementer.md" 2>/dev/null)"
check "fast role: the smallest fix" "smallest fix" "$fr"
check "fast role: a focused test or assertion" "focused test or assertion" "$fr"
check "fast role: no refactors or long exploration" "No refactors" "$fr"
check "fast role: pushes only as the pull request section says" "Without that section, do not push" "$fr"
router="$(cat "$PLUGIN/references/router.md")"
check "router: routes urgent work to fast" "| \`fast\` |" "$router"
check "router: names the fast triggers" "hotfix" "$router"
check "router: never picks fast by default" "Never pick \`fast\` by default" "$router"
check "router: fast has a feat branch" "Changing patterns (\`solo\`, \`pair\`, \`fast\`" "$router"
check "README: lists fast" "| \`fast\` |" "$(plugin_docs)"
check "README: lists the pr node" "\`pr\`" "$(plugin_docs)"
check "orchestrate: runs a pr node" "**pr node**" "$orch"
check "orchestrate: a pr node only checks and records" "check and record it, write nothing" "$orch"

echo "== lint: concurrency is a skill, not a limit =="
check_absent "orchestrate: states no lane limit" "at most 5 open lanes" "$orch"
check_absent "orchestrate: states no running-agent limit" "3 running agents" "$orch"
check_absent "orchestrate: keeps no default queue" "wait in a queue" "$orch"
check "orchestrate: no lane or agent limit by default" "no lane or agent limit by default" "$orch"
check "orchestrate: points to the concurrency skill" "herdr-graph-engineering:concurrency" "$orch"
conc="$(cat "$PLUGIN/skills/concurrency/SKILL.md" "$PLUGIN/references/concurrency.md" 2>/dev/null)"
check "concurrency: no limit by default" "no limit by default" "$conc"
check "concurrency: a cap only on the user's request" "keep at most N agents" "$conc"
check "concurrency: merges origin/main with a merge commit, never a rebase" "never rebase" "$conc"
check "concurrency: one writer per checkout" "One writer per checkout" "$conc"
check_absent "concurrency: pure guidance, no scripts" ".sh\"" "$conc"
check_rc "concurrency: SKILL.md is the only file in its directory" 1 "$(find "$PLUGIN/skills/concurrency" -type f 2>/dev/null | wc -l | tr -d ' ')"
check_absent "README: no lane limit" "at most 5 open lanes" "$(plugin_docs)"
check "README: lists the concurrency skill" "| \`concurrency\` |" "$(plugin_docs)"

echo "== lint: the preview pattern and the lane type choice =="
preview="$PLUGIN/patterns/preview.yaml"
check "preview: shipped and valid" "PATTERN OK" "$(XDG_CONFIG_HOME=/nonexistent bash "$PLUGIN/scripts/check-pattern.sh" "$preview" 2>&1)"
vjson="$(yq -o=json '.' "$preview" 2>/dev/null)"
check "preview: the graph, in order" "plan:investigator: review:reviewer:plan approve:human:review impl:implementer:approve impl-review:reviewer:impl impl-review-post:poster:impl-review tests:gate:impl-review" "$(jq -r '[.nodes | to_entries[] | "\(.key):\(.value | .agent // (if has("human") then "human" else "gate" end)):\(.value.needs // [] | join(","))"] | join(" ")' <<<"$vjson")"
check "preview: review changes go back to the plan, a failing gate to impl, no limit" "plan changes impl fail" "$(jq -r '[.nodes.review.retry, .nodes.tests.retry | .to, .on] | join(" ")' <<<"$vjson")"
check "preview: the user approves before implementation" "pass pass" "$(jq -r '"\(.nodes.approve.when) \(.nodes.impl.when)"' <<<"$vjson")"
check "preview: done is the gate and the draft pull request" '[{"gate":"tests"},"draft-pr"]' "$(jq -c '.done' <<<"$vjson")"
check "router: routes see-it-first UI work to preview" "| \`preview\` |" "$router"
check "router: preview and atomic have a feat branch" "Changing patterns (\`solo\`, \`pair\`, \`fast\`, \`preview\`, \`atomic\`)" "$router"
check "README: lists preview" "| \`preview\` |" "$(plugin_docs)"
check "orchestrate: always asks for the lane type" "always ask the user to choose the lane type" "$orch"
check "orchestrate: each option previews its graph" "its graph as the option's \`preview\` (nodes, \`needs\`, retries)" "$orch"
check "orchestrate: the recommended one is first, with its reason" "the recommended one first with its reason" "$orch"
check "orchestrate: a hand-written graph is the custom option" "one more option labelled \`custom\`" "$orch"
check "orchestrate: no hand-written graph without the choice" "Never start a hand-written graph without that choice" "$orch"
check "orchestrate: a standing approval does not skip the lane type" "A standing approval never skips the lane type question" "$orch"

echo "== lint: the atomic lane type =="
# has NAME TEXT WANTED...: each wanted string is in the text
has() {
    local name="$1" text="$2" want
    shift 2
    for want in "$@"; do check "$name: $want" "$want" "$text"; done
}
has "router: the atomic row and its limits" "$router" \
    "| asks for an atomic **lane**, **atomic commits** or **commit-by-commit review**, or a draft pull request from the start that grows | \`atomic\` |" \
    '"Atomic" as a property of the code does **not** match' "make the file write atomic" \
    "recommend \`atomic\` only for a change with several separate steps that a person will review commit by commit" \
    "Urgent stays \`fast\`" "\"Plan first\" stays \`preview\`" "If \`pair\` and \`atomic\` both fit, ask" \
    "propose the quick command and the base ref" "clean checkout"
has "router: the push remote" "$router" \
    "Do not use \`branch.<lane branch>.remote\`" "git rev-parse --symbolic-full-name <base>" \
    "If the push remote is different from the remote of \`base\`, ask the user" "Remove any user name or token from the URL" \
    "\`<owner>:<branch>\` as the head"
has "orchestrate: the order of the lane type options" "$orch" \
    "When \`atomic\` fits and is not recommended, it is second. When it is recommended, it is only first." \
    "\`atomic\` is **never** offered for \`improve\`, \`adopt\`, \`investigate\`, \`plan\`, \`review\` or a review stack." \
    "\`custom\` takes a place only when you propose a hand-written graph, and it is last."
has "orchestrate: the atomic offer" "$orch" \
    "in the lane type question for **each** \`atomic\` lane" \
    "> This lane makes an empty commit, pushes it and opens a draft pull request before any work. The body contains your idea words. Then the agent pushes after each commit, **before** the gate and the review. CI and all readers of the repository can see that code. Merge method: rebase." \
    "Per-commit checks are only the agent's claim." \
    "An \`atomic\` lane starts only from the user's answer to the lane type question." \
    "A standing approval or AFK never selects it" "git remote get-url --push <remote>" \
    "cannot confirm that the default branch is protected" "does not permit rebase" \
    "--input quick=\"<approved command>\" --input base=<ref> --input remote=<push remote>"
has "orchestrate: the pr node" "$orch" \
    "Only for a \`pr\` node with **no agent node before it** in its \`needs\` chain" "git commit --allow-empty" "Never make a second one" \
    "a branch with no commit beyond the base is a **failure**" "update its body" \
    'git ls-remote "$(git remote get-url --push <remote>)" refs/heads/<lane branch>' \
    "**A failure is a question.**" "lane.sh ask --lane L --node N --kind human" "Never use \`--no-verify\`" "Never open a pull request that is not a draft"
has "orchestrate: a node with no retry edge" "$orch" \
    "With \`RETRY LIMIT\`, the question is in the lane file. With \`NO RETRY\`, the next tick records one; to ask with your own words, run \`lane.sh ask --lane L --node N" \
    "Run the gate again" "The quick command is wrong" "Accept the broken commit" "Stop the lane" "never rewrites history"
check_absent "orchestrate: no retry edge no longer claims a question" "or no retry edge: the lane needs the user; the question is already in the lane file" "$orch"
has "orchestrate: the implementer's commands" "$orch" \
    "bash <scripts>/commit-check.sh --lane <lane> --repo <repo> --commit HEAD" \
    'bash <scripts>/findings-check.sh --commit HEAD --open "<open ids>"' \
    'bash <scripts>/findings-check.sh --commit HEAD --open "<open ids>" --gate-fix' \
    'lane.sh set --lane L --key quick --value "<command>"' \
    'findings-check.sh" --lane L --repo R --require "<ids>"' "matched the commit to a failed gate log" \
    "accept-broken <sha>: <the user's words>" "accept-trailer <sha>: <the user's words>"
has "orchestrate: review rounds and finding classes" "$orch" \
    "kind.sh --role reviewer --not <the implementer's kind>" "same-model" "round 1" "<lane>-review-r<n>.md" \
    "the waived ids, the duplicate map, the accepted commits and the last reviewed head" \
    "waive <id>: <the user's words>" "duplicate R1-F3=R1-F1" "History notes" "gets a **new** id" \
    "the \"new commits\" check does not apply"
has "orchestrate: the merge line" "$orch" \
    '**Merge with "Rebase and merge". "Squash and merge" loses the atomic commits.**' \
    "This branch has merge commits." "fails alone. 'Rebase and merge' and 'Create a merge commit' put it on main."
has "orchestrate: main merged after the nodes passed, and a stopped lane" "$orch" \
    "A DONE lane takes no new work" "Record \`publish\`, \`commits\`, \`tests\` and \`review\` as \`waiting\`" \
    "run \`merge.sh check\`" "Ask before you close its pull request. Never delete the branch."
am="$(cat "$PLUGIN/skills/settings/SKILL.md")"
has "auto-merge: atomic lanes" "$am" "an \`atomic\` lane the default is \`rebase\`" "never changes the method by itself" \
    "pass \`--method\` for an \`atomic\` lane only after the user's answer" "For every lane but an \`atomic\` one, pick \`--method\` as the repository's history does"
has "concurrency: the atomic exception" "$conc" "Exception: an \`atomic\` lane" "GitHub reports a conflict" \
    "branch protection requires a current branch" "the change needs the new main" "the user asks"
ar="$(cat "$PLUGIN/roles/atomic-implementer.md")"
has "atomic role" "$ar" 'The only push command is `git push <remote> HEAD:refs/heads/<lane branch>`' \
    "No push when the current branch is not the lane branch, or when the target is the default branch of the push remote." \
    "Never: force, a \`+\` refspec, \`--delete\`, a tag push, \`--no-verify\`, rebase, or a change to a pushed commit." \
    "a follow-up that tells you to merge \`<base>\`" "Never print a secret" "If a secret was pushed, stop" "With doubt, ask. Do not push." \
    "This is permitted only while the commit is not pushed."
rme="$(plugin_docs)"
has "README: atomic" "$rme" "| \`atomic\` |" "commit-check.sh" "findings-check.sh" "the agent pushes" "Rebase and merge"
has "README: atomic per client" "$(sed -n '/^## Clients/,/^## Requirements/p' "$PLUGIN/docs/clients.md")" "\`atomic\`" "not run"
unset -f has

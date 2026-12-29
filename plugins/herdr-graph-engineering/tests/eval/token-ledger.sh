#!/usr/bin/env bash
# tests/eval/token-ledger.sh -- what a loaded skill actually costs in context, per skill and in total.
#
#   token-ledger.sh [PLUGIN-DIR] > ledger.csv          measure one tree
#   token-ledger.sh --diff BEFORE.csv AFTER.csv       print the change per row
#
# Rows (one per skill, then totals):
#   skill              the skill directory name
#   desc_chars         its description: always in context, every session, whether used or not
#   body_bytes         SKILL.md itself
#   ref_bytes          bytes of the documents its own pointers name -- what reading them costs
#   ref_files          how many documents that is
#   closure_bytes      those documents plus the ones inside them (transitive, three hops): hidden cost
#   closure_files      how many documents that set holds
#   load_bytes         desc_chars + body_bytes + ref_bytes -- the bill for one use of the skill
# then REFERENCE rows for every references/**.md, so a monolith and its section files are visible.
#
# Then target lines against the brief's numbers: descriptions at most 5 KB in total, orchestrate
# SKILL.md at most 15 KB, and the hot-path reference bytes (sum of ref_bytes over skills).
# Run it on origin/main and again on the branch; --diff shows the direction. Read-only, bash 3.2 safe.
set -eu
PLUGIN="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT

if [ "${1:-}" = "--diff" ]; then
    before="${2:?usage: token-ledger.sh --diff BEFORE.csv AFTER.csv}"
    after="${3:?usage: token-ledger.sh --diff BEFORE.csv AFTER.csv}"
    printf '%-34s %9s %9s %9s %7s  %8s %8s  %6s %6s\n' \
        "row" "load_bef" "load_aft" "delta" "pct" "ref_bef" "ref_aft" "desc_b" "desc_a"
    # biggest drop first; the TOTAL row last, so the totals are always readable
    ledger_rows() {
        awk -F ',' -v only="$1" '
            function isrow(k) { return k ~ /^skill:/ || k ~ /^reference:/ || k == "TOTAL" }
            NR == FNR { if (isrow($1)) { l[$1] = $8; r[$1] = $4; d[$1] = $2 } next }
            isrow($1) && (($1 == "TOTAL") == (only == "total")) {
                dl = $8 - (l[$1] + 0)
                pc = (l[$1] + 0) > 0 ? sprintf("%+.0f%%", dl * 100 / (l[$1] + 0)) : "new"
                printf "%-34s %9d %9d %+9d %7s  %8d %8d  %6d %6d\n", \
                    $1, l[$1] + 0, $8, dl, pc, r[$1] + 0, $4, d[$1] + 0, $2
            }' "$before" "$after"
    }
    ledger_rows rows | sort -k4 -n
    ledger_rows total
    exit 0
fi

# the documents one file points at, plugin-relative, one per line (references only: that is the read cost)
refs_of() {
    f="$1"
    [ -f "$f" ] || return 0
    awk '{
        rest = $0
        while (match(rest, /[A-Za-z0-9._\/-]+\.md/)) {
            t = substr(rest, RSTART, RLENGTH)
            rest = substr(rest, RSTART + RLENGTH)
            print t
        }
    }' "$f" | while IFS= read -r t; do
        t="${t#/}"
        while [ "${t#../}" != "$t" ]; do t="${t#../}"; done
        if [ -f "$PLUGIN/$t" ]; then printf '%s\n' "$t"
        elif [ -f "$PLUGIN/references/$t" ]; then printf 'references/%s\n' "$t"
        fi
    done | sort -u
}

# transitive closure over references: seeds on stdin, the whole set of documents out again.
# Bounded at three hops -- a pointer graph this plugin has never needed more than two.
closure() {
    sort -u | grep -v '^$' >"$TMP/acc" || true
    cp "$TMP/acc" "$TMP/frontier"
    hop=0
    while [ -s "$TMP/frontier" ] && [ "$hop" -lt 3 ]; do
        : >"$TMP/next"
        while IFS= read -r r; do
            [ -f "$PLUGIN/$r" ] || continue
            refs_of "$PLUGIN/$r" >"$TMP/r"
            while IFS= read -r n; do
                [ -n "$n" ] || continue
                grep -qxF -- "$n" "$TMP/acc" && continue
                printf '%s\n' "$n" >>"$TMP/acc"
                printf '%s\n' "$n" >>"$TMP/next"
            done <"$TMP/r"
        done <"$TMP/frontier"
        cp "$TMP/next" "$TMP/frontier"
        hop=$((hop + 1))
    done
    sort -u "$TMP/acc"
}

bytes_of() { # bytes of a newline list of plugin-relative files
    total=0
    while IFS= read -r r; do
        [ -n "$r" ] && [ -f "$PLUGIN/$r" ] || continue
        total=$((total + $(wc -c <"$PLUGIN/$r")))
    done
    printf '%s\n' "$total"
}

desc_of() {
    awk '
        NR == 1 && /^---[ \t]*$/ { infm = 1; next }
        infm && /^---[ \t]*$/ { exit }
        infm && /^description:/ { want = 1; sub(/^description:[ \t]*/, ""); print; next }
        infm && want && /^[a-zA-Z0-9_-]+:/ { exit }
        infm && want { print }
    ' "$1" | sed -e '/^[>|][-+]?[ \t]*$/d' | tr -d '\n' | wc -c | tr -d ' '
}

printf 'row,desc_chars,body_bytes,ref_bytes,ref_files,closure_bytes,closure_files,load_bytes\n'
desc_total=0
body_total=0
hot_total=0
closure_total=0
while IFS= read -r skill; do
    name="$(basename "$(dirname "$skill")")"
    desc="$(desc_of "$skill")"
    body="$(wc -c <"$skill" | tr -d ' ')"
    direct="$(refs_of "$skill")"
    rb="$(printf '%s\n' "$direct" | bytes_of)"
    nf="$(printf '%s\n' "$direct" | grep -c . || true)"
    all="$(printf '%s\n' "$direct" | closure)"
    cb="$(printf '%s\n' "$all" | bytes_of)"
    cf="$(printf '%s\n' "$all" | grep -c . || true)"
    printf 'skill:%s,%s,%s,%s,%s,%s,%s,%s\n' \
        "$name" "$desc" "$body" "$rb" "$nf" "$cb" "$cf" "$((desc + body + rb))"
    desc_total=$((desc_total + desc))
    body_total=$((body_total + body))
    hot_total=$((hot_total + rb))
    closure_total=$((closure_total + cb))
done < <(find "$PLUGIN/skills" -name SKILL.md | sort)

ref_total=0
ref_count=0
while IFS= read -r ref; do
    b="$(wc -c <"$ref" | tr -d ' ')"
    printf 'reference:%s,0,%s,0,0,%s,1,%s\n' "${ref#"$PLUGIN"/references/}" "$b" "$b" "$b"
    ref_total=$((ref_total + b))
    ref_count=$((ref_count + 1))
done < <(find "$PLUGIN/references" -name '*.md' | sort)

printf 'TOTAL,%s,%s,%s,,%s,,%s\n' \
    "$desc_total" "$body_total" "$hot_total" "$closure_total" "$((desc_total + body_total + hot_total))"

orch="$(wc -c <"$PLUGIN/skills/orchestrate/SKILL.md" | tr -d ' ')"
printf '\n# hot-path reference bytes (sum of ref_bytes over skills): %s\n' "$hot_total"
printf '#   target: 60%% or more below origin/main -- a slice file is read, not the monolith\n'
skill_count="$(find "$PLUGIN/skills" -name SKILL.md | wc -l | tr -d ' ')"
[ "$skill_count" -gt 0 ] || skill_count=1
printf '# transitive closure over those reads: %s bytes (%s per skill on average)\n' \
    "$closure_total" "$((closure_total / skill_count))"
printf '# references on disk: %s files, %s bytes (splitting moves bytes, it must not add them)\n' \
    "$ref_count" "$ref_total"
printf '# description characters total: %s  (target 5120 or less)\n' "$desc_total"
[ "$desc_total" -le 5120 ] && printf '#   ok\n' || printf '#   OVER by %s\n' "$((desc_total - 5120))"
printf '# orchestrate SKILL.md bytes: %s  (target 15360 or less)\n' "$orch"
[ "$orch" -le 15360 ] && printf '#   ok\n' || printf '#   OVER by %s\n' "$((orch - 15360))"

#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: the text of a stub program
# section-guardcases.sh -- sourced by run-tests.sh; do not run standalone.
# The decisions of the tool guard, one by one (tests/_guardcases.sh): every refusal rule, the permitted
# forms, the ways around a rule, errors and very long input. A faster guard decides the same. Then the cost
# of a harmless call, as a number of programs.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source-path=SCRIPTDIR source=_guardcases.sh
. "$PLUGIN/tests/_guardcases.sh"

echo "== guardcases: the decision of every case =="
GCS_TMP="$(cd "$(mktemp -d)" && pwd -P)"
gc_setup "$GCS_TMP"
gc_cases
gc_run "$PLUGIN/scripts" "$GCS_TMP/out"
for ((gci = 1; gci <= GC_N; gci++)); do
    { read -r gcs; read -r gce; read -r _; IFS= read -r gcl; } <"$GCS_TMP/in/$gci.meta"
    case "$(head -1 "$GCS_TMP/out/$gci" 2>/dev/null)" in rc=0) gcg=allow ;; rc=2) gcg=deny ;; *) gcg="$(head -2 "$GCS_TMP/out/$gci" 2>&1)" ;; esac
    check_eq "$gcs: $gcl" "$gce" "$gcg"
done

echo "== guardcases: a harmless call starts few programs, a long one as many as a short one =="
# each program that the guard starts writes a line first; the test counts lines, never the time
mkdir -p "$GCS_TMP/countbin"
for gct in jq yq git cat tr sed grep dirname readlink ls cut sha256sum shasum sort paste head timeout gtimeout; do
    gcp="$(type -P "$gct")" || continue
    case "$gcp" in /*) ;; *) continue ;; esac
    printf '#!/bin/sh\necho %s >>"$GC_COUNT"\nexec "%s" "$@"\n' "$gct" "$gcp" >"$GCS_TMP/countbin/$gct"
    chmod +x "$GCS_TMP/countbin/$gct"
done
gcprograms() { # state, command -> the number of programs the guard starts, and its exit code
    : >"$GCS_TMP/count"
    gcase "$1" - "$2"
    PATH="$GCS_TMP/countbin:$PATH" GC_COUNT="$GCS_TMP/count" gc_one "$PLUGIN/scripts" "$GC_N" "$GCS_TMP/one"
    echo "$(grep -c . "$GCS_TMP/count") $(head -1 "$GCS_TMP/one")"
}
gclong=""
for ((gci = 0; gci < 150; gci++)); do gclong+="git status --short src/file$gci.txt && echo 'step $gci' | head -5; "; done
for gcs in prot repo; do
    for gce in "git status" "$gclong"; do
        gcg="$(gcprograms "$gcs" "$gce")"
        check_eq "$gcs: a harmless call of ${#gce} characters passes" "rc=0" "${gcg#* }"
        check_eq "$gcs: and starts at most 5 programs (it started ${gcg% *})" yes "$([ "${gcg% *}" -le 5 ] && echo yes)"
    done
done
gcg="$(gcprograms prot "acmelog tail")"
check_eq "a refused call runs the complete check" "yes rc=2" "$([ "${gcg% *}" -gt 5 ] && echo yes) ${gcg#* }"

echo "== guardcases: a call with very many parts is refused in time, never cut off by the hook limit =="
# 3000 parts that name no search program, then a marked command: no process for each part
printf -v gce '%*s' 3000 ''
gct=$SECONDS
gcg="$(gcprograms repo "${gce// /a;}acmelog tail")"
check_eq "3000 parts before a marked command are refused" "rc=2" "${gcg#* }"
check_eq "in less than 5 s" yes "$([ $((SECONDS - gct)) -lt 5 ] && echo yes || echo "no ($((SECONDS - gct)) s)")"
# a copy of the scripts whose time is over at once: a part that needs a process is refused
mkdir -p "$GCS_TMP/late" && cp -R "$PLUGIN/scripts" "$PLUGIN/.claude-plugin" "$GCS_TMP/late/"
sed 's/^DR_GUARD_LIMIT=.*/DR_GUARD_LIMIT=0/' "$PLUGIN/scripts/data-rules.sh" >"$GCS_TMP/late/scripts/data-rules.sh"
for gce in "rg x src" "herdr pane read w1:p8" "cat .git/herdr-graph/protected/questions/plain-1.md"; do
    gcase repo - "$gce"
    gc_one "$PLUGIN/scripts" "$GC_N" "$GCS_TMP/one"
    check_eq "in time, '$gce' passes" "rc=0" "$(head -1 "$GCS_TMP/one")"
    gc_one "$GCS_TMP/late/scripts" "$GC_N" "$GCS_TMP/one"
    check "late, '$gce' is refused" "could not read this call in time" "$(cat "$GCS_TMP/one")"
    check "late, with exit 2" "rc=2" "$(cat "$GCS_TMP/one")"
done

rm -rf "${GCS_TMP:?}"
unset gci gcs gce gcl gcg gct gcp gclong
unset -f gcprograms

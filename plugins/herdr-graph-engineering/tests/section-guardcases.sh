#!/usr/bin/env bash
# section-guardcases.sh -- sourced by run-tests.sh; do not run standalone.
# The decisions of the tool guard, one by one (tests/_guardcases.sh): every refusal rule, the permitted
# forms, the ways around a rule, errors and very long input. A faster guard decides the same.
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

rm -rf "${GCS_TMP:?}"
unset gci gcs gce gcl gcg

#!/usr/bin/env bash
# section-kindguard.sh -- sourced by run-tests.sh; do not run standalone.
# kind.sh --session takes only the plain kinds file: the session YAML file is refused and not
# touched. session.sh never starts a fresh session file over one that does not parse.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

K_TMP="$(mktemp -d)"
KSC="$PLUGIN/scripts"
KBIN="$K_TMP/bin"; mkdir -p "$KBIN"
printf '#!/bin/sh\n' >"$KBIN/claude"; chmod +x "$KBIN/claude"
ln -s "$(command -v jq)" "$KBIN/jq"; ln -s "$(command -v yq)" "$KBIN/yq"
KHB="$K_TMP/herdr-bin"; mkdir -p "$KHB"; ln -s "$FIX/stub-herdr/herdr" "$KHB/herdr"
kg() { PATH="$KBIN:$KHB:/usr/bin:/bin" HERDR_STUB_DIR="$K_TMP" bash "$KSC/kind.sh" "$@"; }
ks() { (cd "$K_TMP" && XDG_STATE_HOME="$K_TMP/state" bash "$KSC/session.sh" "$@"); }

echo "== kind guard: kind.sh --session refuses the session YAML file =="
ks set --key scratch --value "$K_TMP/scratch" >/dev/null
ks add --list standing --text "an answer to keep" >/dev/null
YML="$(ks path)"
cp "$YML" "$K_TMP/before.yaml"
out="$(kg --role implementer --session "$YML" --remember claude 2>&1)"; rc=$?
check_rc "--remember with the session YAML file is refused" 2 "$rc"
check "it says the file is not a kinds file" "NOT A KINDS FILE" "$out"
check "it names the right file, as resume.sh prints it" "STANDING KINDS (role kind, from <file>)" "$out"
cmp -s "$YML" "$K_TMP/before.yaml"
check_rc "the session YAML file is byte-identical" 0 $?
out="$(kg --role implementer --session "$YML" 2>&1)"; rc=$?
check_rc "a plain read of --session with the YAML file is refused too" 2 "$rc"
check "the session still parses with its standing answer" "an answer to keep" "$(ks show --json | jq -r '.standing[0].text')"

KF="$K_TMP/scratch/graph-kinds"
out="$(kg --role implementer --session "$KF" --remember claude)"; rc=$?
check_rc "--remember with the kinds file works" 0 "$rc"
check "it records the standing kind" "STANDING implementer claude" "$out"
printf '# a comment\n\nreviewer claude\n' >>"$KF"
check "a kinds file with a comment and a blank line is read" "KIND claude" "$(kg --role implementer --session "$KF")"
check "the kinds file holds the standing lines" "implementer claude" "$(cat "$KF")"

echo "== kind guard: session.sh keeps a session file that does not parse =="
printf 'session: graph\nstanding:\n  - id: 1\n    text: kept\nimplementer claude\n' >"$YML"
cp "$YML" "$K_TMP/broken.yaml"
out="$(ks add --list standing --text "new" 2>&1)"; rc=$?
check_rc "session.sh add on a broken session file is refused" 1 "$rc"
check "it says the file does not parse" "SESSION FILE DOES NOT PARSE" "$out"
cmp -s "$YML" "$K_TMP/broken.yaml"
check_rc "the broken session file is byte-identical (no fresh file over it)" 0 $?
check_absent "the lock is released" "lock" "$(ls -a "$(dirname "$YML")")"

rm -rf "${K_TMP:?}"

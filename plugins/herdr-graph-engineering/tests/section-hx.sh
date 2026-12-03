#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal code and patterns
# section-hx.sh -- sourced by run-tests.sh; do not run standalone.
# The Herdr adapter (multi-server plan, phase P1): every Herdr call goes through hx in
# scripts/src/herdr.sh, pinned to one endpoint, with every other server selector removed from its
# environment and a selector argument refused. A lint fails on a new bare herdr call.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== hx: one adapter for every Herdr call =="

HX_T="$(mktemp -d "${TMPDIR:-/tmp}/hx-test.XXXXXX")"
# A fake herdr that prints the selectors it sees and its arguments, one per line.
mkdir -p "$HX_T/bin"
cat >"$HX_T/bin/herdr" <<'EOF'
#!/usr/bin/env bash
printf 'HERDR_SOCKET_PATH=%s\n' "${HERDR_SOCKET_PATH-<unset>}"
printf 'HERDR_SESSION=%s\n' "${HERDR_SESSION-<unset>}"
printf 'HC_SOCKET=%s\n' "${HC_SOCKET-<unset>}"
printf 'HC_SESSION=%s\n' "${HC_SESSION-<unset>}"
printf 'HX_TEST_EXTRA=%s\n' "${HX_TEST_EXTRA-<unset>}"
printf 'HX_TEST_SET=%s\n' "${HX_TEST_SET-<unset>}"
for a in "$@"; do printf 'ARG %s\n' "$a"; done
[ "${1:-}" != fail ] || { echo "stub error" >&2; exit 3; }
exit 0
EOF
chmod +x "$HX_T/bin/herdr"
hx_run() { # env assignments... -- hx arguments...: runs hx in a clean shell with the fake herdr
    local envs=()
    while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done
    shift
    env -i PATH="$HX_T/bin:/usr/bin:/bin" HOME="$HX_T" XDG_STATE_HOME="$HX_T/state" ${envs[@]+"${envs[@]}"} \
        bash -c '. "$1/scripts/src/herdr.sh"; shift; hx "$@"' hx "$PLUGIN" "$@" 2>&1
}

out="$(hx_run -- agent list)"; rc=$?
check_rc "hx: a plain call runs herdr" 0 "$rc"
check "hx: passes the arguments" "ARG agent" "$out"
check "hx: no selector stays no selector (the default socket, as today)" "HERDR_SOCKET_PATH=<unset>" "$out"

out="$(hx_run HERDR_SOCKET_PATH=/run/a.sock HERDR_SESSION=work HC_SOCKET=/run/c.sock HC_SESSION=x -- agent list)"
check "hx: keeps the pane's socket" "HERDR_SOCKET_PATH=/run/a.sock" "$out"
check "hx: removes HERDR_SESSION beside a socket" "HERDR_SESSION=<unset>" "$out"
check "hx: removes HC_SOCKET (herdr-core)" "HC_SOCKET=<unset>" "$out"
check "hx: removes HC_SESSION (herdr-core)" "HC_SESSION=<unset>" "$out"

out="$(hx_run HERDR_SESSION=work -- agent list)"
check "hx: a session alone stays the selector" "HERDR_SESSION=work" "$out"

out="$(hx_run HERDR_GRAPH_SOCKET=/run/pin.sock HERDR_SOCKET_PATH=/run/a.sock HERDR_SESSION=work -- agent list)"
check "hx: the pinned endpoint wins over the pane's socket" "HERDR_SOCKET_PATH=/run/pin.sock" "$out"
check "hx: the pinned endpoint removes HERDR_SESSION" "HERDR_SESSION=<unset>" "$out"

out="$(hx_run HERDR_GRAPH_SOCKET=relative.sock -- agent list)"; rc=$?
check_rc "hx: refuses a pinned endpoint that is not an absolute path" 2 "$rc"
check "hx: says why" "HX REFUSED: endpoint" "$out"
check_absent "hx: runs nothing on a refused endpoint" "ARG agent" "$out"

# herdr 0.9.5 reads --session and --remote (and their = forms) anywhere in its arguments, also in a
# text position: "herdr agent prompt T --session=foo" goes to session foo. So hx refuses them in every
# position before a "--", prompt and pane text too: a text that is only a selector would reach another
# server. It reads --machine only before the verb ("herdr --machine M CMD"); later it is plain text.
for sel in --session --session=work --remote --remote=me; do
    out="$(hx_run -- agent list "$sel" x)"; rc=$?
    check_rc "hx: refuses the selector argument $sel" 2 "$rc"
    check "hx: names the refused selector $sel" "HX REFUSED: selector argument $sel" "$out"
    check_absent "hx: runs nothing for $sel" "ARG agent" "$out"
    out="$(hx_run -- agent prompt graph "$sel")"; rc=$?
    check_rc "hx: refuses the prompt text $sel (herdr would take it as its selector)" 2 "$rc"
    out="$(hx_run -- pane send-text w1:p1 "$sel")"; rc=$?
    check_rc "hx: refuses the pane text $sel (herdr would take it as its selector)" 2 "$rc"
done
for sel in --machine --machine=m; do
    out="$(hx_run -- "$sel" m agent list)"; rc=$?
    check_rc "hx: refuses the selector option $sel before the verb" 2 "$rc"
    check "hx: names the refused selector $sel before the verb" "HX REFUSED: selector argument $sel" "$out"
    check_absent "hx: runs nothing for $sel before the verb" "ARG agent" "$out"
    out="$(hx_run -- agent prompt graph "$sel")"; rc=$?
    check_rc "hx: the prompt text $sel is text (herdr reads --machine only before the verb)" 0 "$rc"
    check "hx: passes the prompt text $sel" "ARG $sel" "$out"
    out="$(hx_run -- pane send-text w1:p1 "$sel")"; rc=$?
    check_rc "hx: the pane text $sel is text" 0 "$rc"
done
for txt in "hello --session" "use --remote later" "session" "-u" "HERDR_SESSION=x"; do
    out="$(hx_run -- agent prompt graph "$txt")"; rc=$?
    check_rc "hx: the prompt text '$txt' is text" 0 "$rc"
    check "hx: passes the prompt text '$txt'" "ARG $txt" "$out"
done
out="$(hx_run -- agent start a --kind claude -- claude --session x)"; rc=$?
check_rc "hx: an argument after -- belongs to the agent's command" 0 "$rc"
check "hx: passes the agent's own --session" "ARG --session" "$out"

out="$(hx_run HX_TEST_EXTRA=1 -- -u HX_TEST_EXTRA HX_TEST_SET=yes agent list)"; rc=$?
check_rc "hx: takes env-style -u and NAME=VALUE before the verb" 0 "$rc"
check "hx: -u removes a variable" "HX_TEST_EXTRA=<unset>" "$out"
check "hx: NAME=VALUE sets a variable" "HX_TEST_SET=yes" "$out"
check_absent "hx: the env options are not herdr arguments" "ARG -u" "$out"
for sel in HERDR_SOCKET_PATH HERDR_SESSION HC_SOCKET HC_SESSION; do
    out="$(hx_run -- "$sel=/x" agent list)"; rc=$?
    check_rc "hx: refuses a selector variable $sel=" 2 "$rc"
    check "hx: names the selector variable $sel" "HX REFUSED: selector variable $sel" "$out"
    out="$(hx_run -- -u "$sel" agent list)"; rc=$?
    check_rc "hx: refuses -u $sel" 2 "$rc"
done

out="$(hx_run -- fail now)"; rc=$?
check_rc "hx: returns herdr's exit code" 3 "$rc"
check "hx: passes herdr's stderr" "stub error" "$out"

# The adapter is in every script's reach: src/common.sh loads it.
out="$(env -i PATH="$HX_T/bin:/usr/bin:/bin" HOME="$HX_T" XDG_STATE_HOME="$HX_T/state" bash -c '. "$1/scripts/src/common.sh"; hx agent list' hx "$PLUGIN" 2>&1)"
check "hx: src/common.sh loads the adapter" "ARG list" "$out"

# The lint: a bare herdr call outside src/herdr.sh fails. A call position is the start of a
# command: line start, after ;, &&, ||, {, $( or a backquote, after a shell keyword, after env
# (with -u NAME / NAME=VALUE) or after NAME=VALUE assignments. `command -v herdr` only asks
# whether the binary exists. Text that names a herdr command in a message is not a call.
HX_LINT='(^|;|&&|\|\||\{|\$\(|`|(^|[[:space:]])(if|then|else|elif|do|while|until|time|exec|command|nohup|xargs|!)[[:space:]]|(^|[[:space:]]|\$\()env([[:space:]]+-u[[:space:]]+[A-Za-z_][A-Za-z0-9_]*|[[:space:]]+[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*)*[[:space:]]|(^|[[:space:]]|\$\()[A-Za-z_][A-Za-z0-9_]*=("[^"]*"|[^[:space:]"]*)[[:space:]]+)[[:space:]]*"?herdr"?([[:space:]]|$)'
hx_lint() { # files...: file:line of each bare herdr call
    local f
    for f in "$@"; do
        grep -nE "$HX_LINT" "$f" | grep -vE '^[0-9]+:[[:space:]]*#' | sed "s#^#${f#"$PLUGIN"/}:#"
    done
}
cat >"$HX_T/bad.sh" <<'EOF'
list="$(herdr agent list 2>/dev/null)"
herdr pane close "$p"
x || herdr tab close "$t"
env -u A herdr agent start a
B=1 herdr config check
x="$(env -u A herdr agent start a 2>&1)"
if ! c="$(C="$D" herdr config check 2>&1)"; then :; fi
die "NOT DONE: herdr agent list failed (herdr pane read p)"
command -v herdr >/dev/null || exit 0
# herdr agent list in a comment
y="$(hx agent list)"
command -v herdr >/dev/null && z="$(herdr agent list)"
EOF
bad="$(hx_lint "$HX_T/bad.sh")"
check_rc "hx lint: finds every bare call of the fixture" 8 "$(grep -c . <<<"$bad")"
check_absent "hx lint: a message that names a command is not a call" ":10:" "$bad"
check_absent "hx lint: command -v is not a call" ":9:" "$bad"
check_absent "hx lint: a comment is not a call" ":8:" "$bad"
hx_files=("$PLUGIN"/scripts/*.sh)
for f in "$PLUGIN"/scripts/src/*.sh; do [ "${f##*/}" = herdr.sh ] || hx_files+=("$f"); done
bare="$(hx_lint "${hx_files[@]}")"
check_eq "hx lint: no bare herdr call in scripts/ (use hx from src/herdr.sh)" "" "$bare"

# The panel (TypeScript) runs every Herdr call through scripts/hx.sh (epoch fence, then hx), never
# herdr itself: no spawn or run of herdr in panel/src (review of #762, finding 1).
pbare="$(grep -rnE "(run|spawn|execFile|execFileSync|spawnSync)\\(('|\")herdr('|\")" "$PLUGIN/panel/src" | sed -E "s#^$PLUGIN/##")"
check_eq "hx lint: the panel runs no bare herdr (it uses scripts/hx.sh)" "" "$pbare"
check "hx lint: the panel's Herdr calls go through hx.sh" "script('hx.sh'" "$(cat "$PLUGIN/panel/src/source/effects.ts")"

# scripts/hx.sh: the command form of hx for the panel. The fence first, then hx.
out="$(env -i PATH="$HX_T/bin:/usr/bin:/bin" HOME="$HX_T" XDG_STATE_HOME="$HX_T/state" HERDR_GRAPH_SOCKET=/run/pin.sock bash "$PLUGIN/scripts/hx.sh" agent focus a 2>&1)"; rc=$?
check_rc "hx.sh: runs herdr in epoch 1" 0 "$rc"
check "hx.sh: uses the pinned endpoint" "HERDR_SOCKET_PATH=/run/pin.sock" "$out"
check "hx.sh: passes the arguments" "ARG focus" "$out"
mkdir -p "$HX_T/state/herdr-graph" && printf '2\n' >"$HX_T/state/herdr-graph/epoch"
out="$(env -i PATH="$HX_T/bin:/usr/bin:/bin" HOME="$HX_T" XDG_STATE_HOME="$HX_T/state" bash "$PLUGIN/scripts/hx.sh" agent focus a 2>&1)"; rc=$?
check_rc "hx.sh: epoch 2 stops it" 9 "$rc"
check "hx.sh: epoch 2 says why" "PLUGIN TOO OLD" "$out"
check_absent "hx.sh: epoch 2 runs no herdr" "ARG focus" "$out"
rm -f "$HX_T/state/herdr-graph/epoch"

rm -rf "${HX_T:?}"

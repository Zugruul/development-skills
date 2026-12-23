#!/usr/bin/env bash
# shellcheck disable=SC2016  # the checks match literal shell text
# section-tickcoalesce.sh -- sourced by run-tests.sh; do not run standalone.
# Queued engine ticks coalesce (src/tickgate.sh, src/ticklock.sh): a tick request that finds a
# running or starting tick leaves its flag and exits at once (COALESCED), before the engine loads;
# a holder runs one extra round at most; a second --wait reader waits for a run that started after
# its request; and the change behind a folded request is still read.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

C_TMP="$(mktemp -d)"
# a copy of the scripts: its path tells this section's processes from any other
mkdir -p "$C_TMP/p" && for x in "$PLUGIN"/*; do [ "${x##*/}" = tests ] || cp -R "$x" "$C_TMP/p/"; done
C_SCR="$C_TMP/p/scripts"
# engine.sh is a wrapper here: a tick past its gate (HERDR_GRAPH_TICK_LIMITED: the child that loads the
# engine) runs as engine-run.sh, so ps tells it from a request that only starts, looks and folds. On a
# small host all 10 requests are in that first step at once, and none of them is a tick that runs
mv "$C_SCR/engine.sh" "$C_SCR/engine-gate.sh"
cp "$C_SCR/engine-gate.sh" "$C_SCR/engine-run.sh"
printf '#!/usr/bin/env bash\nr=gate; [ -z "${HERDR_GRAPH_TICK_LIMITED:-}" ] || r=run\nexec bash "%s/engine-$r.sh" "$@"\n' "$C_SCR" >"$C_SCR/engine.sh"
# a slow herdr: every call takes 0.3 s (slow/delay), so a tick takes seconds
mkdir -p "$C_TMP/slow"
printf '#!/usr/bin/env bash\nsleep "$(cat "%s" 2>/dev/null || echo 0.3)"\nexec "%s" "$@"\n' "$C_TMP/slow/delay" "$FIX/stub-herdr/herdr" >"$C_TMP/slow/herdr"
chmod +x "$C_TMP/slow/herdr"
C_REPO="$C_TMP/repo"
git init -q -b main "$C_REPO" && git -C "$C_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
C_STATE="$C_TMP/state"
cx() { local s="$1"; shift; (cd "$C_TMP" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT XDG_STATE_HOME="$C_STATE" PATH="$C_TMP/slow:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$C_TMP" GH_STUB_DIR="$C_TMP" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_PUSH_GRACE=0 HERDR_GRAPH_TICK_WAIT=60 HERDR_GRAPH_TICK_SKIP_MAX=0 bash "$C_SCR/$s.sh" "$@"); }
# a signal tick, as notify.sh and tick_hand start it
csig() { (cd "$C_TMP" && env -u HERDR_GRAPH_IN_TICK HERDR_GRAPH_EVENT=1 XDG_STATE_HOME="$C_STATE" PATH="$C_TMP/slow:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$C_TMP" GH_STUB_DIR="$C_TMP" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_TICK_SKIP_MAX=0 bash "$C_SCR/engine.sh" tick --repo "$C_REPO" --no-gh); }
jq -cn '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working", state_change_seq: 1},
    a: {name: "claude-a", pane_id: "w2:p1", agent: "claude", agent_status: "working", state_change_seq: 1}}}' >"$C_TMP/state.json"
cx session set --key pane --value w1:p1 >/dev/null 2>&1
cx session set --key orchestrator --value graph >/dev/null 2>&1
cx lane new --repo "$C_REPO" --lane a --pattern investigate --idea x --owner graph >/dev/null 2>&1
cx lane node --repo "$C_REPO" --lane a --node investigate --status running --agent claude-a >/dev/null 2>&1
C_DIR="$C_REPO/.git/herdr-graph"
# calive [NAME]: every tick of this section alive now, as engine-NAME.sh (run: past the gate; gate, the
# default: every request); a subshell of a tick carries the same command line as its parent, so it is
# not counted
calive() {
    ps -ax -o pid=,ppid=,command= 2>/dev/null | awk -v want="bash $C_SCR/engine-${1:-gate}.sh tick" '
        { pid = $1; ppid = $2; $1 = ""; $2 = ""; sub(/^  /, ""); cmd[pid] = $0; par[pid] = ppid }
        END { n = 0; for (p in cmd) if (index(cmd[p], want) == 1 && index(cmd[par[p]], want) != 1) n++; print n }'
}
cwait_idle() { local i=0; while [ "$i" -lt 600 ] && [ "$(calive)" != 0 ]; do sleep 0.2; i=$((i + 1)); done; }
cwait_lock() { local i=0; while [ "$i" -lt 300 ] && [ ! -s "$C_DIR/.tick/pid" ]; do sleep 0.1; i=$((i + 1)); done; }
# the peak of calive run while a command runs, sampled every 0.05 s into the file $1
csample() { local f="$1" n p=0; : >"$f.on"; while [ -e "$f.on" ]; do n="$(calive run)"; [ "$n" -le "$p" ] || { p="$n"; echo "$p" >"$f"; }; sleep 0.05; done; }
# a first tick builds the view, so the later ones are plain rounds
cx engine tick --repo "$C_REPO" --no-gh >/dev/null 2>&1

echo "== tick coalesce: 10 signal ticks at once, while a tick runs =="
echo 0 >"$C_TMP/peak1"
csample "$C_TMP/peak1" &
yq -i '.question = "the folded change"' "$C_DIR/a.yaml"
(cx engine tick --repo "$C_REPO" --no-gh >/dev/null 2>&1 &)
cwait_lock
for i in $(seq 1 10); do (csig >"$C_TMP/sig.$i" 2>&1 &); done
sleep 1
cwait_idle
rm -f "$C_TMP/peak1.on"; wait
check "10 signal ticks at once keep at most 2 ticks alive ($(cat "$C_TMP/peak1"))" "yes" "$([ "$(cat "$C_TMP/peak1")" -le 2 ] && echo yes || echo "no ($(cat "$C_TMP/peak1"))")"
check "each one folded into the running tick: COALESCED" "10" "$(cat "$C_TMP"/sig.* | grep -c '^COALESCED')"
check "no event lost: the folded request's change is read" "the folded change" "$(jq -r '.[] | select(.lane == "a") | .question // ""' "$C_DIR/view.json")"
check "no request is left behind" "none" "$([ -e "$C_DIR/.tick-again" ] || [ -e "$C_DIR/.tick-again-all" ] && echo left || echo none)"
check "no start slot is left behind" "none" "$([ -e "$C_DIR/.tick-start" ] && echo left || echo none)"

echo "== tick coalesce: 10 signal ticks at once, with no tick running =="
echo 0 >"$C_TMP/peak2"
csample "$C_TMP/peak2" &
yq -i '.question = "the burst change"' "$C_DIR/a.yaml"
for i in $(seq 1 10); do (csig >"$C_TMP/sig2.$i" 2>&1 &); done
sleep 1
cwait_idle
rm -f "$C_TMP/peak2.on"; wait
check "at most 2 ticks alive ($(cat "$C_TMP/peak2"))" "yes" "$([ "$(cat "$C_TMP/peak2")" -le 2 ] && echo yes || echo "no ($(cat "$C_TMP/peak2"))")"
check "one ran, the others folded into it (COALESCED)" "yes" "$(n="$(cat "$C_TMP"/sig2.* | grep -c '^COALESCED')"; [ "$n" -ge 8 ] && echo yes || echo "no ($n)")"
check "the burst's change is read" "the burst change" "$(jq -r '.[] | select(.lane == "a") | .question // ""' "$C_DIR/view.json")"

echo "== tick coalesce: a holder runs one extra round at most =="
g0="$(cat "$C_DIR/.tick-gen")"
# requests keep coming during the whole run (the flag, as a folded request leaves it)
: >"$C_TMP/flag.on"
(while [ -e "$C_TMP/flag.on" ]; do : >"$C_DIR/.tick-again"; sleep 0.2; done) &
start=$SECONDS
HERDR_GRAPH_TICK_BUDGET=600 cx engine tick --repo "$C_REPO" --no-gh >/dev/null 2>&1
g1="$(cat "$C_DIR/.tick-gen")"
rm -f "$C_TMP/flag.on"; wait
check "the holder ran its own round and one extra, then let go" "2" "$((g1 - g0))"
check "well within the budget" "yes" "$([ $((SECONDS - start)) -lt 120 ] && echo yes || echo no)"
cwait_idle
check "the requests left went to one detached tick: none is left behind" "none" "$([ -e "$C_DIR/.tick-again" ] && echo left || echo none)"
check "and that tick ran" "yes" "$([ "$(cat "$C_DIR/.tick-gen")" -gt "$g1" ] && echo yes || echo no)"

echo "== tick coalesce: a second --wait reader still gets a fresh view =="
# a holder that holds the lock until the test lets go: both readers come while it holds it
sleep 120 &
fake=$!
mkdir "$C_DIR/.tick" && echo "$fake" >"$C_DIR/.tick/pid"
(cx engine tick --repo "$C_REPO" --no-gh --wait >"$C_TMP/w1" 2>&1 &)
i=0; while [ "$i" -lt 100 ] && [ ! -d "$C_DIR/.tick-wait" ]; do sleep 0.1; i=$((i + 1)); done
g2="$(cat "$C_DIR/.tick-gen")"
yq -i '.question = "the reader change"' "$C_DIR/a.yaml"
rm -f "$C_DIR/.tick-again"
# a busy host, made certain: the second reader takes 4 s from its flag to its wait (its first read of
# the lock's pid is slow), and the holder ends in that time
mkdir -p "$C_TMP/slowcat"
cat >"$C_TMP/slowcat/cat" <<SLOW
#!/usr/bin/env bash
case "\${1:-}" in */.tick/pid) mkdir "$C_TMP/slowcat/once" 2>/dev/null && sleep 4 ;; esac
exec "$(command -v cat)" "\$@"
SLOW
chmod +x "$C_TMP/slowcat/cat"
(PATH="$C_TMP/slowcat:$PATH" cx engine tick --repo "$C_REPO" --no-gh --wait >"$C_TMP/w2" 2>&1; echo "done" >"$C_TMP/w2.end") &
# the second reader has asked (its flag), then the holder ends
i=0; while [ "$i" -lt 300 ] && [ ! -e "$C_DIR/.tick-again" ]; do sleep 0.1; i=$((i + 1)); done
came="$([ -d "$C_DIR/.tick-wait" ] && [ -e "$C_DIR/.tick-again" ] && echo yes || echo no)"
kill "$fake" 2>/dev/null
i=0; while [ "$i" -lt 600 ] && [ ! -e "$C_TMP/w2.end" ]; do sleep 0.1; i=$((i + 1)); done
wait
read -r d2 _ <"$C_DIR/.tick-done"
check "it asked while the first reader waited for the holder" "yes" "$came"
check "the second reader ran no tick of its own: COALESCED" "1" "$(grep -c '^COALESCED' "$C_TMP/w2")"
check "it returned after a run that started after its request" "yes" "$([ "$d2" -gt "$g2" ] && echo yes || echo "no ($d2 <= $g2)")"
check "and it sees its change" "the reader change" "$(jq -r '.[] | select(.lane == "a") | .question // ""' "$C_DIR/view.json")"
cwait_idle
rm -rf "${C_TMP:?}"

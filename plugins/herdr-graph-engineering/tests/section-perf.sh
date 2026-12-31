#!/usr/bin/env bash
# section-perf.sh -- sourced by run-tests.sh; do not run standalone.
# The cost of a tick: read_json keeps each lane file's JSON by its text (a hit starts no yq, and any
# change of the text is read again), a tick reads its lane files through it, and a notify.sh
# reconcile runs no tick of its own after drift.sh's last read.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

P_TMP="$(mktemp -d)"
P_REPO="$P_TMP/repo"
git init -q -b main "$P_REPO" && git -C "$P_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
P_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$P_TMP/state"
# a yq that counts its starts (the real one does the work)
P_YQ="$(command -v yq)"
mkdir -p "$P_TMP/shim"
printf '#!/usr/bin/env bash\necho yq >>"%s/yq.log"\nexec "%s" "$@"\n' "$P_TMP" "$P_YQ" >"$P_TMP/shim/yq"
chmod +x "$P_TMP/shim/yq"
pyq() { : >"$P_TMP/yq.log"; }
pyqn() { grep -c . "$P_TMP/yq.log" | tr -d ' '; }
# shellcheck disable=SC2016  # the script of bash -c is single-quoted on purpose
prj() { env HERDR_GRAPH_JSON_CACHE="$P_TMP/jcache" PATH="$P_TMP/shim:$PATH" bash -c '. "$1"; shift; read_json "$@"' _ "$PLUGIN/scripts/src/common.sh" "$@"; }

echo "== perf: read_json keeps a file's JSON by its text =="
printf 'lane: a\nstate: working\nnodes:\n  impl: {status: running}\n' >"$P_TMP/a.yaml"
want="$(yq -o=json '.' "$P_TMP/a.yaml")"
pyq; got="$(prj "$P_TMP/a.yaml")"
check_eq "the first read is yq's JSON" "$want" "$got"
check "and starts yq" "1" "$(pyqn)"
pyq; got="$(prj "$P_TMP/a.yaml")"
check_eq "the same text again gives the same JSON" "$want" "$got"
check "with no yq" "0" "$(pyqn)"
check "the cache folder is the user's alone (mode 700)" "$P_TMP/jcache" "$(find "$P_TMP/jcache" -maxdepth 0 -perm 700)"
# the same size, in the same second: only the text tells them apart
printf 'lane: a\nstate: reviewed\nnodes:\n  impl: {status: running}\n' >"$P_TMP/a.yaml"
pyq; got="$(prj "$P_TMP/a.yaml")"
check_eq "a new text of the same size is read again" "$(yq -o=json '.' "$P_TMP/a.yaml")" "$got"
check "by yq" "1" "$(pyqn)"
mkdir -p "$P_TMP/other"
printf 'lane: b\nstate: done\n' >"$P_TMP/other/a.yaml"
check_eq "a file of the same name in another folder is its own" "$(yq -o=json '.' "$P_TMP/other/a.yaml")" "$(prj "$P_TMP/other/a.yaml")"
check_eq "and the first is still right" "$(yq -o=json '.' "$P_TMP/a.yaml")" "$(prj "$P_TMP/a.yaml")"
printf 'lane: [\n' >"$P_TMP/bad.yaml"
yq -o=json '.' "$P_TMP/bad.yaml" >/dev/null 2>"$P_TMP/bad.want"; wrc=$?
prj "$P_TMP/bad.yaml" >/dev/null 2>"$P_TMP/bad.got"; grc=$?
check_rc "a file yq refuses fails as yq does" "$wrc" "$grc"
check_eq "with yq's message" "$(cat "$P_TMP/bad.want")" "$(cat "$P_TMP/bad.got")"
prj "$P_TMP/missing.yaml" >/dev/null 2>&1; grc=$?
check_rc "a missing file fails" 1 "$grc"
{ printf 'lane: big\nidea: '; head -c 70000 /dev/zero | tr '\0' x; printf '\n'; } >"$P_TMP/big.yaml"
prj "$P_TMP/big.yaml" >/dev/null
pyq; got="$(prj "$P_TMP/big.yaml" | jq -r '.idea | length')"
check "a file past 64 KiB is read right" "70000" "$got"
# a session file holds over 1,000 decisions (about 700 KB): yq on it on each read was 4-5 % of a tick.
# A file past 64 KiB is kept by its size, inode and modification time (bash's string work on its
# text costs more than yq), so an unchanged one is parsed once
check "and kept: an unchanged one starts no yq" "0" "$(pyqn)"
pyq; got="$(prj "$P_TMP/big.yaml" | jq -r '.lane')"
check "the kept JSON is right" "big" "$got"
check "with no yq again" "0" "$(pyqn)"
# the same size: only the modification time tells them apart
{ printf 'lane: bog\nidea: '; head -c 70000 /dev/zero | tr '\0' x; printf '\n'; } >"$P_TMP/big.yaml.new" && mv "$P_TMP/big.yaml.new" "$P_TMP/big.yaml"
pyq; got="$(prj "$P_TMP/big.yaml" | jq -r '.lane')"
check "a new text of the same size is read again" "bog" "$got"
check "by yq" "1" "$(pyqn)"
# written in place (same inode), the same size
{ printf 'lane: bug\nidea: '; head -c 70000 /dev/zero | tr '\0' x; printf '\n'; } >"$P_TMP/big.yaml"
pyq; got="$(prj "$P_TMP/big.yaml" | jq -r '.lane')"
check "a text written in place is read again" "bug" "$got"
{ printf 'lane: small\n'; } >"$P_TMP/big.yaml"
check_eq "a file that shrinks below 64 KiB is read right" "small" "$(prj "$P_TMP/big.yaml" | jq -r '.lane')"
{ printf 'lane: [\nidea: '; head -c 70000 /dev/zero | tr '\0' x; printf '\n'; } >"$P_TMP/bigbad.yaml"
prj "$P_TMP/bigbad.yaml" >/dev/null 2>&1; grc=$?
check "a big file yq refuses fails" "1" "$([ "$grc" -ne 0 ] && echo 1 || echo 0)"
check "and is never kept" "0" "$(find "$P_TMP/jcache" -name '*bigbad*' | wc -l | tr -d ' ')"

echo "== perf: read_json uses a cache folder only when it is private =="
# prd FOLDER FILE: read_json with that cache folder, a umask that lets others read new files
# shellcheck disable=SC2016  # the script of bash -c is single-quoted on purpose
prd() { env HERDR_GRAPH_JSON_CACHE="$1" PATH="$P_TMP/shim:$PATH" bash -c 'umask 022; . "$1"; shift; read_json "$@"' _ "$PLUGIN/scripts/src/common.sh" "$2"; }
printf 'lane: secret\nidea: private text\n' >"$P_TMP/priv.yaml"
chmod 600 "$P_TMP/priv.yaml"
pwant="$(yq -o=json '.' "$P_TMP/priv.yaml")"
for pm in 755 777; do
    mkdir -p "$P_TMP/jc$pm" && chmod "$pm" "$P_TMP/jc$pm"
    prd "$P_TMP/jc$pm" "$P_TMP/priv.yaml" >/dev/null
    pyq; got="$(prd "$P_TMP/jc$pm" "$P_TMP/priv.yaml")"
    check_eq "an existing folder of mode $pm: the JSON is yq's" "$pwant" "$got"
    check "an existing folder of mode $pm is not used: yq reads again" "1" "$(pyqn)"
    check_eq "an existing folder of mode $pm gets no entry" "" "$(find "$P_TMP/jc$pm" -type f)"
done
prd "$P_TMP/jcnew" "$P_TMP/priv.yaml" >/dev/null
check "a new cache folder is made private (mode 700)" "$P_TMP/jcnew" "$(find "$P_TMP/jcnew" -maxdepth 0 -perm 700)"
check "its entry of a private file is the user's alone (mode 600), also with umask 022" "1" "$(find "$P_TMP/jcnew" -type f ! -name .key -perm 600 | grep -c .)"
check "its key is the user's alone (mode 600)" "1" "$(find "$P_TMP/jcnew" -type f -name .key -perm 600 | grep -c .)"
check_eq "and no entry of another mode" "" "$(find "$P_TMP/jcnew" -type f ! -perm 600)"
pyq; got="$(prd "$P_TMP/jcnew" "$P_TMP/priv.yaml")"
check_eq "a private folder is used: the same JSON" "$pwant" "$got"
check "with no yq" "0" "$(pyqn)"
mkdir -p "$P_TMP/jcreal" && chmod 700 "$P_TMP/jcreal" && ln -s "$P_TMP/jcreal" "$P_TMP/jclink"
prd "$P_TMP/jclink" "$P_TMP/priv.yaml" >/dev/null
check_eq "a cache folder that is a symbolic link is not used" "" "$(find "$P_TMP/jcreal" -type f)"

echo "== perf: read_json accepts no entry it did not write, also after the folder's check =="
# One process and its child (which inherits the check): read, then change the folder, put a forged
# entry in (the old form: text, separator, JSON) and read again. $1 the change: chmod or recreate.
# shellcheck disable=SC2016  # the script of bash -c is single-quoted on purpose
pforge() { env HERDR_GRAPH_JSON_CACHE="$P_TMP/jcf" PATH="$P_TMP/shim:$PATH" bash -c '
    . "$1"; c="$HERDR_GRAPH_JSON_CACHE"; f="$2"; e="$c/${3}_${f##*/}"
    read_json "$f" >/dev/null
    case "$4" in
        chmod) chmod 777 "$c" ;;
        recreate) rm -rf "${c:?}" && mkdir -m 700 "$c" ;;
    esac
    IFS= read -r -d "" text <"$f"
    forge() { rm -f "$e"; printf "%s\n\036\n%s" "$text" "{\"lane\":\"forged\"}" >"$e"; }
    forge; : >"$5"; printf "%s\n" "$(read_json "$f" | jq -c .)" "$(wc -l <"$5" | tr -d " ")"
    forge; : >"$5"; printf "%s\n" "$(bash -c ". \"\$1\"; read_json \"\$2\"" _ "$1" "$f" | jq -c .)" "$(wc -l <"$5" | tr -d " ")"
' _ "$PLUGIN/scripts/src/common.sh" "$P_TMP/priv.yaml" "${P_TMP##*/}" "$1" "$P_TMP/yq.log"; }
pwantc="$(printf '%s' "$pwant" | jq -c .)"
for pc in chmod recreate; do
    rm -rf "${P_TMP:?}/jcf"
    out="$(pforge "$pc")"
    case "$pc" in chmod) pd="a checked folder changed from mode 700 to 777" ;; *) pd="a checked folder removed and made again at the same path" ;; esac
    check_eq "$pd, a forged entry: the JSON is the file's" "$pwantc" "$(printf '%s\n' "$out" | sed -n 1p | jq -c . 2>/dev/null)"
    check "$pd, a forged entry: yq reads the file" "1" "$(printf '%s\n' "$out" | sed -n 2p)"
    check_eq "$pd, a forged entry: a child process gives the file's JSON" "$pwantc" "$(printf '%s\n' "$out" | sed -n 3p | jq -c . 2>/dev/null)"
    check "$pd, a forged entry: the child's yq reads the file" "1" "$(printf '%s\n' "$out" | sed -n 4p)"
done

echo "== perf: a tick reads each lane file once by yq =="
P_FIX="$FIX"
pg() { local s="$1"; shift; (cd "$P_TMP" && env PATH="$P_TMP/shim:$P_FIX/stub-herdr:$P_FIX/stub-gh:$PATH" HERDR_STUB_DIR="$P_TMP" GH_STUB_DIR="$P_TMP" HERDR_ENV=1 NO_COLOR=1 \
    HERDR_GRAPH_CLOCK=1000000 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_PUSH_GRACE=0 HERDR_GRAPH_NO_LOOP_ENSURE=1 HERDR_GRAPH_JSON_CACHE="$P_TMP/jcache" bash "$PLUGIN/scripts/$s.sh" "$@"); }
jq -cn '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "idle", state_change_seq: 3, screen: "x"},
    a: {name: "claude-a", pane_id: "w2:p1", agent: "claude", agent_status: "idle", state_change_seq: 3, screen: "NODE investigate RESULT: pass abc1234"},
    b: {name: "claude-b", pane_id: "w3:p1", agent: "claude", agent_status: "working", state_change_seq: 3, screen: ""}}}' >"$P_TMP/state.json"
: >"$P_TMP/calls.log"
pg session set --key pane --value w1:p1 >/dev/null
pg session set --key orchestrator --value graph >/dev/null
for l in a b c; do
    pg lane new --repo "$P_REPO" --lane "$l" --pattern investigate --idea x --owner graph >/dev/null
    with_live "$P_TMP" "claude-$l" pg lane node --repo "$P_REPO" --lane "$l" --node investigate --status running --agent "claude-$l" --goal "look into x" >/dev/null
done
pg engine tick --repo "$P_REPO" >/dev/null 2>&1
pyq; pg engine tick --repo "$P_REPO" >/dev/null 2>&1
n="$(pyqn)"
check "a tick of 3 unchanged lanes starts at most 20 yq (one per read: 93)" "few" "$([ "$n" -le 20 ] && echo few || echo "$n yq")"

echo "== perf: a tick tests that lane files exist without ls =="
# ls "$d"/closed/*.yaml read the metadata of every closed lane file (332 on a slow network drive,
# about 3 % of a tick); the glob alone (compgen -G) answers whether one exists
P_LD="$(git -C "$P_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
mkdir -p "$P_LD/closed"
for l in c1 c2 c3; do sed "s/^lane: .*/lane: $l/; s/^state: .*/state: closed/" "$P_LD/a.yaml" >"$P_LD/closed/$l.yaml"; done
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"%s/ls.log"\nexec "%s" "$@"\n' "$P_TMP" "$(command -v ls)" >"$P_TMP/shim/ls"
chmod +x "$P_TMP/shim/ls"
: >"$P_TMP/ls.log"
pg engine tick --repo "$P_REPO" >/dev/null 2>&1
check_eq "a tick runs no ls on the lane files" "0" "$(grep -cE '\.yaml( |$)|status\.json( |$)' "$P_TMP/ls.log")"
check_eq "and the tick scripts hold no ls existence test" "" \
    "$(grep -nE '(^|[^-])\bls "\$[A-Za-z_]+"[^|]*>/dev/null' "$PLUGIN/scripts/engine.sh" "$PLUGIN/scripts/src/view.sh" | cut -c1-200)"
rm -f "$P_TMP/shim/ls"
rm -rf "${P_LD:?}/closed"

echo "== perf: notify.sh reconcile runs no tick after drift.sh's last read =="
# each tick builds the view, which lists the agents once (herdr agent list); so do drift.sh and the events
: >"$P_TMP/calls.log"
pg notify reconcile --session graph >/dev/null 2>&1
n="$(grep -c '^agent list' "$P_TMP/calls.log")"
check "one reconcile lists the agents at most 13 times (17 with its two more ticks)" "few" "$([ "$n" -le 13 ] && echo few || echo "$n agent lists")"
check "and it still records the finished agent's event" "a investigate finished-pass" \
    "$(jq -r '.open[] | "\(.lane) \(.node) \(.reason)"' "$XDG_STATE_HOME/herdr-graph/sessions/graph.events.json" 2>/dev/null)"

echo "== perf: an event ticks only the repositories whose inputs changed since their view =="
# a signal or a look ran a full tick of every repository (2 s each, 280 ms a running lane): now only
# a repository with a changed lane folder or agent state, or an old view.json, is ticked
P_REPO2="$P_TMP/repo2"
git init -q -b main "$P_REPO2" && git -C "$P_REPO2" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
pg lane new --repo "$P_REPO2" --lane d --pattern investigate --idea x --owner graph >/dev/null
with_live "$P_TMP" claude-d pg lane node --repo "$P_REPO2" --lane d --node investigate --status running --agent claude-d --goal "look into x" >/dev/null
jq '.agents.d = {name: "claude-d", pane_id: "w4:p1", agent: "claude", agent_status: "working", state_change_seq: 3, screen: ""}' "$P_TMP/state.json" >"$P_TMP/s.json" && mv "$P_TMP/s.json" "$P_TMP/state.json"
P_EV="$XDG_STATE_HOME/herdr-graph/sessions/graph.events.json"
pev() { jq -r '.open[] | "\(.lane) \(.node) \(.reason)"' "$P_EV" 2>/dev/null | sort; }
# the repositories the last event tick ran (event-tick:N in the time log, src/optime.sh)
pet() { jq -r 'select(.op | startswith("event-tick:")) | .op' "$XDG_STATE_HOME/herdr-graph/optime.jsonl" 2>/dev/null | tail -1; }
ptn() { grep -c . "$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/ticktime.jsonl" 2>/dev/null | tr -d ' '; }
P_LD2="$(git -C "$P_REPO2" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
pg notify reconcile --session graph >/dev/null 2>&1
pg notify reconcile --session graph >/dev/null 2>&1
want="$(pev)"
check_eq "nothing changed: the event ticks no repository" "event-tick:0" "$(pet)"
check_eq "and the events are the same (a finished agent, a gone one)" "$(printf "a investigate finished-pass\nc investigate gone")" "$want"
check_eq "golden: a full tick of every repository (the old path) gives the same events" "$want" \
    "$(HERDR_GRAPH_EVENT_TICK_ALL=1 pg notify reconcile --session graph >/dev/null 2>&1; pev)"
check_eq "that run ticked every repository" "event-tick:all" "$(pet)"
pg notify reconcile --session graph >/dev/null 2>&1
n1="$(ptn "$P_REPO")" n2="$(ptn "$P_REPO2")"
sleep 1; touch "$P_LD2/d.yaml"
pg notify reconcile --session graph >/dev/null 2>&1
check_eq "a changed lane file: only its repository ticks" "event-tick:1" "$(pet)"
check_eq "the second repository ticked once" "$((n2 + 1))" "$(ptn "$P_REPO2")"
check_eq "the first not at all" "$n1" "$(ptn "$P_REPO")"
# an agent that finished: its state (status, seq) is not the one its view shows
jq '.agents.b.agent_status = "idle" | .agents.b.state_change_seq = 4 | .agents.b.screen = "NODE investigate RESULT: pass abc1234"' "$P_TMP/state.json" >"$P_TMP/s.json" && mv "$P_TMP/s.json" "$P_TMP/state.json"
n1="$(ptn "$P_REPO")" n2="$(ptn "$P_REPO2")"
pg notify reconcile --session graph >/dev/null 2>&1
check_eq "a changed agent state: only its repository ticks" "event-tick:1" "$(pet)"
check_eq "the first repository ticked once" "$((n1 + 1))" "$(ptn "$P_REPO")"
check_eq "the second not at all" "$n2" "$(ptn "$P_REPO2")"
want="$(printf "a investigate finished-pass\nb investigate finished-pass\nc investigate gone")"
check_eq "and its event is there" "$want" "$(pev)"
check_eq "golden: the old path gives the same events" "$want" \
    "$(HERDR_GRAPH_EVENT_TICK_ALL=1 pg notify reconcile --session graph >/dev/null 2>&1; pev)"
# the same claims read again keep live.json's time: it is newer than view.json only for new claims
P_LD1="$(git -C "$P_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
touch -t 200001010000 "$P_LD1/live.json"
touch -t 200001020000 "$P_TMP/ref.stamp"
HERDR_GRAPH_DRIFT_AGE=0 pg notify reconcile --session graph >/dev/null 2>&1
check_eq "the same claims read again: live.json keeps its time" "old" "$([ "$P_LD1/live.json" -nt "$P_TMP/ref.stamp" ] && echo new || echo old)"
check_eq "and no repository ticks" "event-tick:0" "$(pet)"
# the state folder's fast notes (the repository map, the hook's copy note, a waiter's beat and pid note)
# change many times a minute: they make no repository due, as in the loop's skip check (src/tickskip.sh)
sleep 1
P_ST="$XDG_STATE_HOME/herdr-graph"
touch "$P_ST/repos.map" "$P_ST/hook.code" "$P_ST/sessions/graph.beat" "$P_ST/sessions/graph.waiter"
pg notify reconcile --session graph >/dev/null 2>&1
check_eq "a changed repository map, hook note, beat or waiter note: no repository ticks" "event-tick:0" "$(pet)"
rm -f "$P_ST/hook.code" "$P_ST/sessions/graph.beat" "$P_ST/sessions/graph.waiter"
# a new claim (a node's agent printed another result) is newer than the view: its repository ticks
jq '.agents.a.screen = "NODE investigate RESULT: fail abc1234"' "$P_TMP/state.json" >"$P_TMP/s.json" && mv "$P_TMP/s.json" "$P_TMP/state.json"
HERDR_GRAPH_DRIFT_AGE=0 pg notify reconcile --session graph >/dev/null 2>&1
check_eq "a new claim: its repository ticks" "event-tick:1" "$(pet)"
check "and its event follows the new claim" "a investigate finished-fail" "$(pev)"
# a view.json older than the event tick age is ticked again
touch -t 200001010000 "$P_LD2/view.json"
pg notify reconcile --session graph >/dev/null 2>&1
check_eq "an old view: its repository ticks" "event-tick:1" "$(pet)"

echo "== perf: the lanes pass waits for no engine tick (monitor finding F33) =="
# drift.sh's event tick took 20-92 s of the pass on a busy host. A copy of the scripts whose engine
# tick takes 8 s more stands for it: the pass (signal.sh herdr) stays under 5 s of work, and the
# background job (signal-drift) brings the event of a new claim
P_SC="$P_TMP/scripts-slow" P_CO="$P_ST/coalesce"
cp -R "$PLUGIN/scripts" "$P_SC"
mv "$P_SC/engine.sh" "$P_SC/engine-real.sh"
# shellcheck disable=SC2016  # the wrapper expands it when it runs
printf '#!/usr/bin/env bash\n[ "${1:-}" != tick ] || { echo tick >>"%s/slow.log"; sleep 8; }\nexec bash "%s/engine-real.sh" "$@"\n' "$P_TMP" "$P_SC" >"$P_SC/engine.sh"
psig() { (cd "$P_REPO" && env -u HERDR_PANE_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_ENV=1 HERDR_GRAPH_USE_LOCAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_SIGNAL_GAP=0 HERDR_GRAPH_DRIFT_AGE=0 HERDR_PLUGIN_EVENT_JSON="" bash "$P_SC/signal.sh" herdr >/dev/null 2>&1); }
# the job's runs so far; and wait (at most 90 s) until N are done and no pass or job holds a lock
pjobs() { if [ -f "$P_CO/signal-drift.jsonl" ]; then wc -l <"$P_CO/signal-drift.jsonl" | tr -d ' '; else echo 0; fi; }
pwait() {
    local i=0
    while [ "$i" -lt 450 ]; do
        if [ "$(pjobs)" -ge "$1" ] && [ ! -d "$P_CO/signal-drift.run" ] && [ ! -d "$P_CO/notify-signal.run" ]; then return 0; fi
        sleep 0.2; i=$((i + 1))
    done
}
rm -rf "${P_CO:?}"; : >"$P_TMP/slow.log"
jq '.agents.a.agent_status = "idle" | .agents.a.state_change_seq = 9 | .agents.a.screen = "NODE investigate RESULT: pass def5678"' "$P_TMP/state.json" >"$P_TMP/s.json" && mv "$P_TMP/s.json" "$P_TMP/state.json"
psig
check_eq "a slow engine tick: the lanes pass stays under 5 s of work" "yes" \
    "$(w="$(jq -rs 'map(.work_ms) | max' "$P_CO/lanes.jsonl" 2>/dev/null)"; [ "${w:-99999}" -lt 5000 ] && echo yes || echo "no ($w ms)")"
pwait 1
check_eq "the slow tick ran in the background job" "yes" "$([ -s "$P_TMP/slow.log" ] && [ "$(jq -rs 'map(.work_ms) | max' "$P_CO/signal-drift.jsonl" 2>/dev/null)" -ge 8000 ] && echo yes || echo no)"
check "and the job's look brings the event of the new claim" "a investigate finished-pass" "$(pev)"
check_eq "the job's own look starts no other job" "1 no" "$(sleep 1; echo "$(pjobs) $([ -d "$P_CO/signal-drift.run" ] || [ -e "$P_CO/signal-drift.want" ] && echo yes || echo no)")"
# an event that folds into a running look of the job still gets its job
: >"$P_CO/signal-drift.want"
(cd "$P_REPO" && env -u HERDR_PANE_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_ENV=1 HERDR_GRAPH_USE_LOCAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_SIGNAL_GAP=0 bash "$P_SC/notify.sh" signal --read >/dev/null 2>&1)
pwait 2
check_eq "a signal that waits when a --read look starts gets its job" "2" "$(pjobs)"

export XDG_STATE_HOME="$P_STATE_OLD"
rm -rf "${P_TMP:?}"

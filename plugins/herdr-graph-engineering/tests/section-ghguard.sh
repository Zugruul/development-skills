#!/usr/bin/env bash
# section-ghguard.sh -- sourced by run-tests.sh; do not run standalone.
# The gh guard (src/gh.sh): no gh call from a Herdr event, the panel, a hook or any other reader of
# the lanes, with 8 lanes that each have a pull request, a bot and a mentioned pull request; gh_call
# refuses on those paths and logs it; no gh call outside src/gh.sh.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

G_TMP="$(mktemp -d)"
# a copy of the scripts: its path tells this section's processes from any other
mkdir -p "$G_TMP/p" && for x in "$PLUGIN"/*; do [ "${x##*/}" = tests ] || cp -R "$x" "$G_TMP/p/"; done
G_SCR="$G_TMP/p/scripts"
G_REPO="$G_TMP/repo"
git init -q -b main "$G_REPO" && git -C "$G_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$G_REPO" remote add origin https://github.com/o/r.git
G_DIR="$G_REPO/.git/herdr-graph"
G_STATE="$G_TMP/state"
G_GH="$G_TMP/gh"
mkdir -p "$G_GH"
gx() { local s="$1"; shift; (cd "$G_REPO" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL -u HERDR_PANE_ID \
    XDG_STATE_HOME="$G_STATE" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$G_TMP" GH_STUB_DIR="$G_GH" \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_PUSH_GRACE=0 HERDR_GRAPH_STOP_HOLD=0 NO_COLOR=1 bash "$G_SCR/$s.sh" "$@"); }
glog() { cat "$G_GH/gh.log" 2>/dev/null; }
grefused() { cat "$G_STATE/herdr-graph/gh-refused.log" 2>/dev/null; }
gclear() { : >"$G_GH/gh.log"; rm -f "$G_STATE/herdr-graph/gh-refused.log"; }
# none of this section's scripts still running (a burst of events runs in the background)
gidle() {
    local i=0
    # a script of this section is one that bash runs from $G_SCR. The folder reaches awk through the
    # environment: a grep for it would find its own command line, and every wait ran its full 60 s
    while [ "$i" -lt 300 ] && ps -ax -o command= 2>/dev/null |
        GW="bash $G_SCR/" awk 'index($0, ENVIRON["GW"]) == 1 && index($0, "engine.sh loop") == 0 { f = 1 } END { exit !f }'; do
        sleep 0.2; i=$((i + 1))
    done
}

# the fixture: an orchestrator, 8 lanes each with its own open pull request, a bot in its definition
# and one mentioned pull request, each lane's agent running in its own pane
agents='{"o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working", "state_change_seq": 1}}'
prs='{}'
printf -- '- pr: merged\n- bot-approved: {bot: rabbit}\n' >"$G_TMP/def.yaml"
gx session set --key pane --value w1:p1 >/dev/null 2>&1
gx session set --key orchestrator --value graph >/dev/null 2>&1
for i in 1 2 3 4 5 6 7 8; do
    gx lane new --repo "$G_REPO" --lane "l$i" --pattern solo --idea "see https://github.com/o/r/pull/99" --gate true \
        --branch "feat/l$i" --owner graph --definition "$G_TMP/def.yaml" >/dev/null 2>&1
    gx lane set --repo "$G_REPO" --lane "l$i" --key pr --value "https://github.com/o/r/pull/$i" >/dev/null 2>&1
    gx lane node --repo "$G_REPO" --lane "l$i" --node impl --status running --agent "claude-l$i" >/dev/null 2>&1
    agents="$(jq -c --arg i "$i" '.["l" + $i] = {name: ("claude-l" + $i), pane_id: ("w2:p" + $i), agent: "claude", agent_status: "working", state_change_seq: 1}' <<<"$agents")"
    prs="$(jq -c --argjson n "$i" '.["https://github.com/o/r/pull/\($n)"] = {number: $n, url: "https://github.com/o/r/pull/\($n)", state: "OPEN", isDraft: false,
        isCrossRepository: false, headRefName: "feat/l\($n)", headRefOid: "abc", baseRefName: "main", createdAt: "2999-01-01T00:00:00Z"}' <<<"$prs")"
    printf '[{"user":{"login":"rabbit[bot]","type":"Bot"},"state":"COMMENTED","commit_id":"abc","submitted_at":"2026-01-01T00:00:00Z"}]' >"$G_GH/reviews-$i.json"
done
mkdir -p "$G_STATE/herdr-graph/panes"
for i in 1 2 3 4 5 6 7 8; do : >"$G_STATE/herdr-graph/panes/w2_p$i.lane"; done
jq -c '.["https://github.com/o/r/pull/99"] = {number: 99, url: "https://github.com/o/r/pull/99", state: "OPEN", isDraft: false, headRefName: "other", headRefOid: "def", baseRefName: "main"}' <<<"$prs" >"$G_GH/gh.json"
jq -cn --argjson a "$agents" '{agents: $a}' >"$G_TMP/state.json"
# the cache, as the timer's fetcher fills it (not an event path)
check "the fixture: the fetcher fills the cache" "FETCHED" "$(gx ghfacts fetch 2>&1)"
check "the fixture: 8 lanes with an open pull request" "8" "$(jq '[.prs[] | select(.state == "OPEN" and .number < 99)] | length' "$G_DIR/gh-facts.json" 2>/dev/null)"
gx engine tick --repo "$G_REPO" >/dev/null 2>&1
check "the fixture: the tick reads the cache" "OPEN" "$(yq -r '.facts.pr.state' "$G_DIR/l1.yaml")"

echo "== gh guard: test 1, Herdr events make no gh call =="
gclear
EV_LANE='{"event":"pane_agent_status_changed","data":{"pane_id":"w2:p1","agent_status":"idle","agent":"claude"}}'
EV_IDLE='{"event":"pane_agent_status_changed","data":{"pane_id":"w1:p1","agent_status":"idle","agent":"claude"}}'
EV_WORK='{"event":"pane_agent_status_changed","data":{"pane_id":"w1:p1","agent_status":"working","agent":"claude"}}'
HERDR_PLUGIN_EVENT_JSON="$EV_LANE" gx signal herdr >/dev/null 2>&1; gidle
check "a lane agent's event: no gh call" "[0]" "[$(glog | grep -c .)]"
HERDR_PLUGIN_EVENT_JSON="$EV_IDLE" gx signal herdr >/dev/null 2>&1; gidle
check "the orchestrator turning idle: no gh call" "[0]" "[$(glog | grep -c .)]"
HERDR_PLUGIN_EVENT_JSON="$EV_WORK" gx signal herdr >/dev/null 2>&1; gidle
check "the orchestrator working: no gh call" "[0]" "[$(glog | grep -c .)]"
for i in $(seq 1 20); do
    case $((i % 3)) in 0) e="$EV_LANE" ;; 1) e="$EV_IDLE" ;; *) e="$EV_WORK" ;; esac
    (HERDR_PLUGIN_EVENT_JSON="$e" gx signal herdr >/dev/null 2>&1 &)
done
gidle
check "a burst of 20 events: gh.log is empty" "[0]" "[$(glog | grep -c .)]"
check "and no gh call was even tried (gh-refused.log)" "[0]" "[$(grefused | grep -c .)]"

echo "== gh guard: test 2, the panel makes no gh call =="
gclear
# the Ink panel's bash side (#689 removed the bash panel): its lane folders and the cached view
check "the Ink panel's sources name the lane folder" "herdr-graph" "$(gx panel-sources 2>&1)"
check "the cached view the panel reads holds the lanes" "l1" "$(gx status --json --cached 2>&1)"
gx notify tick >/dev/null 2>&1; gidle
for a in next-needs-me restore refresh; do gx panel-action "$a" >/dev/null 2>&1; done
gx panel-action worktree-removed >/dev/null 2>&1
out="$(GRAPH_URL="https://github.com/o/r/pull/3" BROWSER=true gx popup viewer </dev/null 2>&1)"
check "the viewer shows the cached pull request" "facts from the cache" "$out"
gidle
check "panel sources and view, notify tick, panel actions and the viewer: gh.log is empty" "[0]" "[$(glog | grep -c .)]"
check "and no gh call was even tried" "[0]" "[$(grefused | grep -c .)]"
check "the refresh key leaves a request for the loop, no call" "yes" "$([ -f "$G_STATE/herdr-graph/gh/refresh.request" ] && echo yes || echo no)"

echo "== gh guard: test 3, the other readers make no gh call =="
gclear
for m in --text --line --json --tokens --cached; do gx status "$m" >/dev/null 2>&1; done
gx status --json --no-gh >/dev/null 2>&1
gx drift --repo "$G_REPO" >/dev/null 2>&1
for p in w2:p1 w1:p1; do
    printf '%s' '{"last_assistant_message":"working on it"}' | HERDR_PANE_ID="$p" gx hook stop >/dev/null 2>&1
    printf '%s' '{"prompt":"go on"}' | HERDR_PANE_ID="$p" gx hook prompt >/dev/null 2>&1
done
gidle
check "status.sh in all modes, drift.sh, hook.sh stop and prompt: gh.log is empty" "[0]" "[$(glog | grep -c .)]"
check "and no gh call was even tried" "[0]" "[$(grefused | grep -c .)]"
jq --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '.fetched_at = $t' "$G_DIR/gh-facts.json" >"$G_TMP/c" && mv "$G_TMP/c" "$G_DIR/gh-facts.json"
check "status --fetch runs the fetcher (its interval holds: no call)" "[0]" "[$(gx status --json --fetch >/dev/null 2>&1; glog | grep -c .)]"

echo "== gh guard: test 4, gh_call refuses on the event and panel paths =="
gclear
# shellcheck disable=SC2016  # the script and its $1 are bash -c's own
gcall() { (cd "$G_REPO" && XDG_STATE_HOME="$G_STATE" GRAPH_GH="$FIX/stub-gh/gh" GH_STUB_DIR="$G_GH" "$@" bash -c '. "$1/src/gh.sh"; gh_call pr view 1 -f token=abc123' _ "$G_SCR" 2>&1); }
out="$(gcall env HERDR_GRAPH_EVENT=1)"; rc=$?
check_rc "HERDR_GRAPH_EVENT=1: exit 75" 75 "$rc"
check "it says so" "gh refused on the event path" "$out"
check "one line in gh-refused.log" "[1]" "[$(grefused | grep -c .)]"
check "with the caller and the arguments" "gh pr view 1" "$(grefused)"
check_absent "a value that looks secret is masked" "abc123" "$(grefused)"
out="$(gcall env HERDR_GRAPH_PANEL=1)"; rc=$?
check_rc "HERDR_GRAPH_PANEL=1: exit 75" 75 "$rc"
check "two lines now" "[2]" "[$(grefused | grep -c .)]"
out="$(gcall env HERDR_GRAPH_GH=fetch HERDR_GRAPH_EVENT=1)"; rc=$?
check_rc "HERDR_GRAPH_GH=fetch does not lift the refusal on the event path" 75 "$rc"
check "no call reached gh" "[0]" "[$(glog | grep -c .)]"
out="$(gcall env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL)"; rc=$?
check "elsewhere gh runs" "pr view 1" "$(glog)"
# lint: no gh call outside src/gh.sh (comments and quoted messages aside)
# shellcheck disable=SC2016  # literal patterns
bad="$(cd "$PLUGIN/scripts" && grep -nE '"\$GH"|\$\{?GRAPH_GH' ./*.sh src/*.sh | grep -v '^src/gh.sh:' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#')"
bad="$bad$(cd "$PLUGIN/scripts" && grep -nE '(^|[;&|(`[:space:]])(command |exec )?gh[[:space:]]+(pr|api|repo|issue|run|auth|release|workflow|search)([[:space:]]|$)' ./*.sh src/*.sh \
    | grep -v '^src/gh.sh:' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' | sed -E 's/"[^"]*"//g; s/'"'"'[^'"'"']*'"'"'//g' \
    | grep -E '(^|[;&|(`[:space:]])(command |exec )?gh[[:space:]]+(pr|api|repo|issue|run|auth|release|workflow|search)([[:space:]]|$)')"
check "lint: no gh call outside src/gh.sh" "[]" "[$bad]"
[ -z "$bad" ] || echo "     $bad"

echo "== gh guard: gh's hint block on stderr never reaches the caller, its error text does =="
# shellcheck disable=SC2016  # the script and its $1 are bash -c's own
gerr() { (cd "$G_REPO" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL HERDR_GRAPH_GH_PER_MIN=0 XDG_STATE_HOME="$G_STATE" GRAPH_GH="$FIX/stub-gh/gh" GH_STUB_DIR="$G_GH" \
    bash -c '. "$1/src/gh.sh"; gh_call pr view https://github.com/o/r/pull/1 2>&1 >/dev/null' _ "$G_SCR"); }
gh_hint >"$G_GH/gh-hint-err"
check_eq "a call that succeeds: stderr is empty" "" "$(gerr)"
printf 'gh: Not Found (HTTP 404)\n  request id 12\nhint: check the name\n  see gh help\n' >"$G_GH/gh-fail"
out="$(gerr)"; rc=$?
check_rc "a call that fails keeps gh's exit code" 1 "$rc"
check_eq "the block before the error is gone, the error is whole, with its own hint line" "$(cat "$G_GH/gh-fail")" "$out"
{ printf 'gh: Not Found (HTTP 404)\n'; gh_hint; printf 'second line\n'; } >"$G_GH/gh-fail"
rm -f "$G_GH/gh-hint-err"
check_eq "the block inside the error text: the lines around it stay" "$(printf 'gh: Not Found (HTTP 404)\n\nsecond line')" "$(gerr)"
printf 'hint: x\nuse gh event listen\n' >"$G_GH/gh-fail"
check_eq "a hint line with no indented gh event listen line is not the block" "$(cat "$G_GH/gh-fail")" "$(gerr)"
rm -f "$G_GH/gh-fail"


echo "== gh guard: test 5, HERDR_GRAPH_EVENT only on notify.sh's event branches =="
# jq, yq and git on PATH record HERDR_GRAPH_EVENT: every notify.sh command calls one of them. An
# empty state folder with one session keeps each run short.
mkdir -p "$G_TMP/envlog" "$G_TMP/estate/herdr-graph/sessions"
printf 'pane: w9:p9\n' >"$G_TMP/estate/herdr-graph/sessions/probe.yaml"
for t in jq yq git; do
    # shellcheck disable=SC2016  # the wrapper expands its own variables
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${HERDR_GRAPH_EVENT:-unset}" >>"%s"\nexec "%s" "$@"\n' "$G_TMP/env.log" "$(command -v "$t")" >"$G_TMP/envlog/$t"
    chmod +x "$G_TMP/envlog/$t"
done
genv() {
    rm -f "$G_TMP/env.log"
    (cd "$G_TMP" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL -u HERDR_PANE_ID XDG_STATE_HOME="$G_TMP/estate" \
        PATH="$G_TMP/envlog:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$G_TMP" GRAPH_GH=/nonexistent HERDR_GRAPH_NO_SIGNAL=1 NO_COLOR=1 \
        timeout 60 bash "$G_SCR/notify.sh" "$@" >/dev/null 2>&1)
    sort -u "$G_TMP/env.log" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'
}
for c in "list --session probe" "ack --session probe --lane nosuch" "answered --repo $G_REPO --lane nosuch --node n" \
    "gate --repo $G_REPO --lane nosuch --node n" "recorded --repo $G_REPO --lane nosuch --node n"; do
    # shellcheck disable=SC2086  # one argument per word
    check_eq "notify.sh ${c%% *}: no HERDR_GRAPH_EVENT, so its children may call gh" "unset" "$(genv $c)"
done
check_eq "notify.sh signal: an event, HERDR_GRAPH_EVENT=1" "1" "$(genv signal)"
check_eq "notify.sh tick: an event, HERDR_GRAPH_EVENT=1" "1" "$(genv tick)"
check_eq "notify.sh reconcile: an event, HERDR_GRAPH_EVENT=1" "1" "$(genv reconcile)"
check_eq "notify.sh sweep (Herdr startup): an event, HERDR_GRAPH_EVENT=1" "1" "$(genv sweep)"
unset -f genv

unset -f gx glog grefused gclear gidle gcall
# every loop this section started, by its path, until none is left (run-tests.sh: LEFTOVER)
stop_loops
rm -rf "$G_TMP"

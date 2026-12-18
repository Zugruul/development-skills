#!/usr/bin/env bash
# section-panelperf.sh -- sourced by run-tests.sh; do not run standalone.
# The cost of the panel's commands, by spawn counts: panel-action.sh refresh asks the loop for a
# tick, the panel's background path (notify.sh tick, drift.sh) runs none and drift.sh reads the
# view once. The counts come from wrappers around jq, status.sh and engine.sh in a scratch copy of
# the plugin.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

PF_TMP="$(mktemp -d)"
PF_PLUGIN="$PF_TMP/plugin"
mkdir -p "$PF_PLUGIN" "$PF_TMP/bin"
cp -R "$PLUGIN/." "$PF_PLUGIN/" && rm -rf "$PF_PLUGIN/tests"
# status.sh and engine.sh log each call (its arguments, one line), then run the real script
for s in status engine; do
    mv "$PF_PLUGIN/scripts/$s.sh" "$PF_PLUGIN/scripts/$s-real.sh"
    cat >"$PF_PLUGIN/scripts/$s.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$PF_TMP/$s.log"
exec bash "\$(dirname "\${BASH_SOURCE[0]}")/$s-real.sh" "\$@"
EOF
done
# jq logs one line per call
cat >"$PF_TMP/bin/jq" <<EOF
#!/usr/bin/env bash
echo x >>"$PF_TMP/jq.log"
exec "$(command -v jq)" "\$@"
EOF
chmod +x "$PF_TMP/bin/jq"
PF_REPO="$PF_TMP/repo"
git init -q -b main "$PF_REPO" && git -C "$PF_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
PF_DIR="$(git -C "$PF_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
printf '{}' >"$PF_TMP/state.json"
pf() { local s="$1"; shift; (cd "$PF_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT PATH="$PF_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$PF_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$PF_TMP/config" bash "$PF_PLUGIN/scripts/$s.sh" "$@"); }
pf_reset() { : >"$PF_TMP/jq.log"; : >"$PF_TMP/status.log"; : >"$PF_TMP/engine.log"; rm -f "$PF_DIR/.tick-again"; }
jqn() { wc -l <"$PF_TMP/jq.log" | tr -d ' '; }

# 8 open lanes and 4 closed ones: more lines than a 14-row pane holds
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
    pf lane new --repo "$PF_REPO" --lane "lane-$i" --pattern solo --idea "idea $i" --gate "npm test" >/dev/null
done
for i in 9 10 11 12; do lane_close_fixture pf "$PF_REPO" "lane-$i" >/dev/null; done

pf status --json --repo "$PF_REPO" >/dev/null # view.json current

echo "== panelperf: panel-action.sh refresh asks the loop for a tick =="
REQ="$XDG_STATE_HOME/herdr-graph/gh/refresh.request"
rm -f "$REQ"
pf_reset
pf panel-action refresh >/dev/null
check "panel-action.sh refresh leaves the loop's refresh request" "present" "$([ -e "$REQ" ] && echo present || echo absent)"
check "panel-action.sh refresh runs no engine.sh" "0" "$(wc -l <"$PF_TMP/engine.log" | tr -d ' ')"
# the loop honours the request at its next 5 s step with a tick
pf_reset
rm -f "$REQ"
(cd "$PF_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT PATH="$PF_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$PF_TMP" HERDR_ENV=1 \
    HERDR_GRAPH_TICK_EVERY=600 XDG_CONFIG_HOME="$PF_TMP/config" bash "$PF_PLUGIN/scripts/engine.sh" loop </dev/null >/dev/null 2>&1 &) >/dev/null 2>&1
# the polls end when the tick shows; their limits leave room for a loaded CI runner
for _ in $(seq 1 300); do [ "$(grep -c '^tick --act' "$PF_TMP/engine.log")" -ge 1 ] && break; sleep 0.1; done
pf ghfacts request >/dev/null
for _ in $(seq 1 600); do [ "$(grep -c '^tick --act' "$PF_TMP/engine.log")" -ge 2 ] && break; sleep 0.1; done
check "the loop runs a tick for the request within its 5 s step" "2" "$(grep -c '^tick --act' "$PF_TMP/engine.log")"
check "and removes the request" "absent" "$([ -e "$REQ" ] && echo present || echo absent)"
lp="$(cat "$XDG_STATE_HOME/herdr-graph/loop.pid" 2>/dev/null)"
{ [ -z "$lp" ] || kill9_tree "$lp"; sleep 0.2; } >/dev/null 2>&1
rm -rf "$PF_DIR/.tick"

echo "== panelperf: the panel's background path runs no tick; drift.sh reads the view once =="
pf_reset
(cd "$PF_REPO" && HERDR_GRAPH_PANEL=1 PATH="$PF_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$PF_TMP" HERDR_ENV=1 NO_COLOR=1 \
    XDG_CONFIG_HOME="$PF_TMP/config" bash "$PF_PLUGIN/scripts/notify.sh" tick >/dev/null 2>&1)
check "notify.sh tick on the panel path runs no engine.sh" "0" "$(wc -l <"$PF_TMP/engine.log" | tr -d ' ')"
check "and requests no tick" "absent" "$([ -e "$PF_DIR/.tick-again" ] && echo present || echo absent)"
check "its status.sh calls are all --cached" "0" "$(grep -vc -- "--cached" "$PF_TMP/status.log")"
pf_reset
(cd "$PF_REPO" && HERDR_GRAPH_PANEL=1 PATH="$PF_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$PF_TMP" HERDR_ENV=1 NO_COLOR=1 \
    XDG_CONFIG_HOME="$PF_TMP/config" bash "$PF_PLUGIN/scripts/drift.sh" --quiet >/dev/null 2>&1)
check "drift.sh --quiet on the panel path reads the view once" "1" "$(wc -l <"$PF_TMP/status.log" | tr -d ' ')"
check "with --cached" "--cached" "$(cat "$PF_TMP/status.log")"
pf_reset
(cd "$PF_REPO" && HERDR_GRAPH_EVENT=1 PATH="$PF_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$PF_TMP" HERDR_ENV=1 NO_COLOR=1 \
    XDG_CONFIG_HOME="$PF_TMP/config" bash "$PF_PLUGIN/scripts/drift.sh" >/dev/null 2>&1)
# the event run reads view.json as it is first (the screens before the tick), then ticks only the
# repositories whose inputs changed since their view (drift.sh event_tick): here none
check_eq "drift.sh for an event (not the panel), nothing changed since the view: no tick" "0" "$(grep -c "^tick" "$PF_TMP/engine.log")"
check_eq "and every view read is --cached" "0" "$(grep -vc -- "--cached" "$PF_TMP/status.log")"
# a lane file written since the view: its repository ticks once, so the events follow it
sleep 1; touch "$PF_DIR/lane-1.yaml"
pf_reset
(cd "$PF_REPO" && HERDR_GRAPH_EVENT=1 PATH="$PF_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$PF_TMP" HERDR_ENV=1 NO_COLOR=1 \
    XDG_CONFIG_HOME="$PF_TMP/config" bash "$PF_PLUGIN/scripts/drift.sh" >/dev/null 2>&1)
# (a tick runs itself once more under its time limit, engine.sh: the same line twice)
check_eq "drift.sh for an event, a lane file changed: one tick" "1" "$(grep "^tick" "$PF_TMP/engine.log" | sort -u | grep -c .)"
check "of its repository" "--repo $PF_REPO" "$(grep "^tick" "$PF_TMP/engine.log")"
pf_reset
pf drift --quiet >/dev/null 2>&1
check_eq "drift.sh --quiet elsewhere, nothing changed and nothing judged: no tick" "0" "$(grep -c "^tick" "$PF_TMP/engine.log")"

# every loop this section started, by its path, until none is left (run-tests.sh: LEFTOVER)
stop_loops
rm -rf "$PF_TMP"

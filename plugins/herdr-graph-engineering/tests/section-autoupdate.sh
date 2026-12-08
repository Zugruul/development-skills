#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal text of the stubs
# section-autoupdate.sh -- sourced by run-tests.sh; do not run standalone.
# auto-update: off by default; when on, a merge in the marketplace's repository fast-forwards a
# clean main checkout and updates each client. claude, codex and herdr are stubs; git is real, on
# throwaway repositories; every client config folder is inside the temporary folder.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== auto-update =="

U_TMP="$(cd "$(mktemp -d)" && pwd -P)"
U_BIN="$U_TMP/bin" U_REPO="$U_TMP/mkt" U_UP="$U_TMP/o/mkt.git" U_DEV="$U_TMP/dev"
mkdir -p "$U_BIN" "$U_TMP/home" "$U_TMP/o"
export XDG_CONFIG_HOME="$U_TMP/config"
ug() { git -C "$1" -c user.name=t -c user.email=t@t "${@:2}"; }
uver() { # checkout, version: the one plugin "demo" and the installer at that version
    mkdir -p "$1/.claude-plugin" "$1/plugins/demo/.claude-plugin" "$1/plugins/demo/.codex-plugin" "$1/plugins/demo/skills/hello"
    printf '{"name":"mk","plugins":[{"name":"demo","source":"./plugins/demo","version":"%s"}]}\n' "$2" >"$1/.claude-plugin/marketplace.json"
    printf '{"name":"demo","version":"%s"}\n' "$2" | tee "$1/plugins/demo/.claude-plugin/plugin.json" >"$1/plugins/demo/.codex-plugin/plugin.json"
    printf 'id = "demo.graph"\nversion = "%s"\n' "$2" >"$1/plugins/demo/herdr-plugin.toml"
    printf -- '---\nname: hello\ndescription: hi\n---\n' >"$1/plugins/demo/skills/hello/SKILL.md"
    cp "$PLUGIN/../../install-skills.sh" "$1/install-skills.sh"
}
git init -q --bare -b main "$U_UP"
git init -q -b main "$U_DEV" && uver "$U_DEV" 1.0.0 && ug "$U_DEV" add -A && ug "$U_DEV" commit -qm one
ug "$U_DEV" remote add origin "$U_UP" && ug "$U_DEV" push -q origin main
git clone -q "$U_UP" "$U_REPO"
urelease() { uver "$U_DEV" "$1"; ug "$U_DEV" commit -qam "v$1"; ug "$U_DEV" push -q origin main; }

# The clients: each keeps its installed version in a file and logs every call.
cat >"$U_BIN/claude" <<'STUB'
#!/usr/bin/env bash
d="$U_STUB"; echo "claude $*" >>"$d/log"
cat_ver() { jq -r '.plugins[0].version' "$U_STUB_MKT/.claude-plugin/marketplace.json"; }
case "$*" in
"plugin marketplace list --json") jq -cn --arg p "$U_STUB_MKT" '[{name: "mk", source: "directory", path: $p, installLocation: $p}]' ;;
"plugin list --json") jq -cn --arg v "$(cat "$d/claude.ver")" '[{id: "demo@mk", version: $v, scope: "user"}, {id: "other@else", version: "1", scope: "user"}]' ;;
"plugin marketplace update mk") ;;
"plugin update demo@mk --scope user") [ ! -f "$d/claude-fail" ] || { echo boom >&2; exit 1; }; cat_ver >"$d/claude.ver" ;;
*) exit 1 ;;
esac
STUB
cat >"$U_BIN/codex" <<'STUB'
#!/usr/bin/env bash
d="$U_STUB"; echo "codex $*" >>"$d/log"
case "$*" in
"plugin marketplace list --json") jq -cn --arg p "$U_STUB_MKT" '{marketplaces: [{name: "mk", root: $p, marketplaceSource: {sourceType: "local", source: $p}}]}' ;;
"plugin list --json") jq -cn --arg v "$(cat "$d/codex.ver")" '{installed: [{pluginId: "demo@mk", name: "demo", marketplaceName: "mk", version: $v}]}' ;;
"plugin add demo@mk") jq -r .version "$U_STUB_MKT/plugins/demo/.codex-plugin/plugin.json" >"$d/codex.ver" ;;
*) exit 1 ;;
esac
STUB
cat >"$U_BIN/herdr" <<'STUB'
#!/usr/bin/env bash
d="$U_STUB"; echo "herdr $*" >>"$d/log"
case "$*" in
"plugin list --json") jq -cn --arg v "$(cat "$d/herdr.ver")" --arg m "$(cat "$d/herdr.managed" 2>/dev/null)" \
    '{result: {plugins: [{plugin_id: "demo.graph", version: $v, source: ({kind: "github", owner: "o", repo: "mkt"} + (if $m != "" then {managed_path: $m} else {} end))}]}}' ;;
"plugin update demo.graph --yes")
    if [ -f "$d/herdr-flaky" ]; then rm "$d/herdr-flaky"; echo "fetch failed" >&2; exit 1; fi
    git -C "$U_STUB_UP" show main:plugins/demo/herdr-plugin.toml | sed -n 's/^version = "\(.*\)"/\1/p' >"$d/herdr.ver" ;;
"plugin action invoke restart --plugin demo.graph") ;;
"notification show"*) echo '{"result":{"shown":true}}' ;;
*) echo '{"result":{}}' ;;
esac
STUB
chmod +x "$U_BIN"/*
for c in claude codex herdr; do echo 1.0.0 >"$U_TMP/$c.ver"; done
u() { # script args...: with every client folder in the temporary folder
    local s="$1"; shift
    (cd "$U_TMP" && export PATH="$U_BIN:$FIX/stub-gh:$PATH" U_STUB="$U_TMP" U_STUB_MKT="$U_REPO" U_STUB_UP="$U_UP" GH_STUB_DIR="$U_TMP" \
        HOME="$U_TMP/home" CLAUDE_CONFIG_DIR="$U_TMP/home/.claude" CODEX_HOME="$U_TMP/home/.codex" OPENCODE_CONFIG_DIR="$U_TMP/home/oc" \
        HERDR_PANE_ID="" NO_COLOR=1 && gh_run "$s" "$@")
}
ulog() { cat "$U_TMP/log" 2>/dev/null; }
HOME="$U_TMP/home" OPENCODE_CONFIG_DIR="$U_TMP/home/oc" bash "$U_REPO/install-skills.sh" opencode --global >/dev/null

check "the skill says which hooks change without a restart" "its hook scripts run from that folder" "$(cat "$PLUGIN/skills/settings/SKILL.md")"

echo "-- the toggle"
check "off by default" "AUTOUPDATE off" "$(u session autoupdate status)"
urelease 1.1.0
: >"$U_TMP/log"
u self-update merged --repo "$U_REPO" --pr https://github.com/o/mkt/pull/1 >/dev/null
check_absent "off: a merge calls no client" "plugin" "$(ulog)"
check "on for one repository" "AUTOUPDATE on for $U_REPO" "$(u session autoupdate on --repo "$U_REPO")"
check "its status" "AUTOUPDATE on (repository)" "$(u session autoupdate status --repo "$U_REPO")"
check "another repository stays off" "AUTOUPDATE off" "$(u session autoupdate status --repo "$U_DEV")"
u session autoupdate off >/dev/null
check "a plain off turns every one off" "AUTOUPDATE off" "$(u session autoupdate status --repo "$U_REPO")"
u session autoupdate on >/dev/null
check "on for the session" "AUTOUPDATE on (session)" "$(u session autoupdate status --repo "$U_REPO")"

echo "-- one run updates every client"
out="$(u self-update run --repo "$U_REPO" 2>&1)"; rc=$?
check_rc "run: exit 0" 0 "$rc"
check "the clean main checkout is fast-forwarded" "UPDATED checkout $U_REPO demo 1.0.0 -> 1.1.0" "$out"
for c in claude codex herdr; do check "$c: reports the version change" "UPDATED $c " "$out"; check "$c: has the new version" "1.1.0" "$(cat "$U_TMP/$c.ver")"; done
check "claude: refreshes the marketplace" "claude plugin marketplace update mk" "$(ulog)"
check_absent "claude: another marketplace's plugin is left alone" "other@else" "$(ulog)"
check_absent "codex: a local marketplace is not upgraded" "marketplace upgrade" "$(ulog)"
check "opencode: its installer ran again" "OK opencode install-skills.sh" "$out"
check "a change asks the engine's loop to restart on the new code" "LOOP restart requested" "$out"
check "the request is left for the loop" "present" "$([ -e "$XDG_STATE_HOME/herdr-graph/loop.restart" ] && echo present || echo absent)"
rm -f "$XDG_STATE_HOME/herdr-graph/loop.restart"
check "the graph panel restarts by one restart action (two toggles raced)" "1" "$(grep -c 'herdr plugin action invoke restart --plugin demo.graph' "$U_TMP/log")"
check_absent "no toggle: a second toggle could close the panel again" "action invoke toggle" "$(ulog)"
check "says a restart is needed" "RESTART:" "$out"
check "says each Claude Code orchestrator is reloaded" "RELOAD: each Claude Code orchestrator gets /reload-plugins" "$out"
check "the reload request is left for notify.sh" "present" "$([ -s "$XDG_STATE_HOME/herdr-graph/sessions/reload.want" ] && echo present || echo absent)"

echo "-- twice is safe"
: >"$U_TMP/log"
out="$(u self-update run --repo "$U_REPO" 2>&1)"
check "nothing changed: says so" "NOTHING TO UPDATE" "$out"
check_absent "no restart" "RESTART:" "$out"
check_absent "no reload" "RELOAD:" "$out"
check_absent "claude is not asked to update" "claude plugin update" "$(ulog)"
check_absent "codex is not asked to add" "codex plugin add" "$(ulog)"
check_absent "no panel restart" "action invoke" "$(ulog)"

echo "-- other work is never touched"
urelease 1.2.0
U_TRACKED="$(git -C "$U_REPO" ls-files | head -1)"
cp "$U_REPO/$U_TRACKED" "$U_TMP/tracked.bak"
echo mine >>"$U_REPO/$U_TRACKED"
cp "$U_REPO/$U_TRACKED" "$U_TMP/tracked.mine"
: >"$U_TMP/log"
head_before="$(git -C "$U_REPO" rev-parse HEAD)"
want_before="$(cat "$XDG_STATE_HOME/herdr-graph/sessions/reload.want")"
out="$(u self-update run --repo "$U_REPO" 2>&1)"
check "a change the update would overwrite: skipped with git's reason" "SKIP checkout $U_REPO: main cannot be fast-forwarded to origin/main: error: Your local changes to the following files would be overwritten" "$out"
check "the changed file is unchanged" "same" "$(cmp -s "$U_TMP/tracked.mine" "$U_REPO/$U_TRACKED" && echo same || echo differs)"
check "the skip gives the command to update it by hand" "git -C $U_REPO merge --ff-only origin/main" "$out"
check "its commit is unchanged" "$head_before" "$(git -C "$U_REPO" rev-parse HEAD)"
check "its change is still there" "mine" "$(tail -1 "$U_REPO/$U_TRACKED")"
check_absent "claude does not install from that folder" "claude plugin update" "$(ulog)"
check_absent "codex does not install from that folder" "codex plugin add" "$(ulog)"
check "herdr installs from GitHub, so it still updates" "UPDATED herdr demo.graph 1.1.0 -> 1.2.0" "$out"
check "only the herdr copy changed: the reload is still asked" "RELOAD: each Claude Code orchestrator gets /reload-plugins" "$out"
check_absent "only the herdr copy changed: a new reload request" "$want_before" "$(cat "$XDG_STATE_HOME/herdr-graph/sessions/reload.want")"
cp "$U_TMP/tracked.bak" "$U_REPO/$U_TRACKED"
ug "$U_REPO" checkout -q -b feat/mine
check "another branch is skipped" "SKIP checkout $U_REPO: it is on feat/mine, not main" "$(u self-update run --repo "$U_REPO" 2>&1)"
ug "$U_REPO" checkout -q main

echo "-- a fetch error in herdr is retried once; a failure is said"
echo 1.1.0 >"$U_TMP/herdr.ver"; touch "$U_TMP/herdr-flaky" "$U_TMP/claude-fail"
out="$(u self-update run --repo "$U_REPO" 2>&1)"; rc=$?
check "herdr: the second try works" "UPDATED herdr demo.graph 1.1.0 -> 1.2.0" "$out"
check "claude: the failure is said" "FAILED claude plugin update demo@mk: boom" "$out"
check_rc "a failure: exit 1" 1 "$rc"
rm "$U_TMP/claude-fail"

echo "-- untracked files that a fast-forward does not touch do not hold it"
echo mine >"$U_REPO/notes.txt"
out="$(u self-update run --repo "$U_REPO" 2>&1)"
check_absent "only untracked files: the checkout is not skipped" "SKIP checkout $U_REPO" "$out"
check "the untracked file is kept" "mine" "$(cat "$U_REPO/notes.txt")"
rm "$U_REPO/notes.txt"

echo "-- an uncommitted change the update does not touch does not hold it"
mkdir -p "$U_DEV/.herdr-graph" && echo 'a: 1' >"$U_DEV/.herdr-graph/settings.yaml"
ug "$U_DEV" add -A && ug "$U_DEV" commit -qm settings && ug "$U_DEV" push -q origin main
u self-update run --repo "$U_REPO" >/dev/null 2>&1
echo 'a: mine' >"$U_REPO/.herdr-graph/settings.yaml"
echo more >"$U_DEV/notes.md" && ug "$U_DEV" add -A && ug "$U_DEV" commit -qm notes && ug "$U_DEV" push -q origin main
: >"$U_TMP/log"; rm -f "$XDG_STATE_HOME/herdr-graph/sessions/reload.want"
out="$(u self-update run --repo "$U_REPO" 2>&1)"
check_absent "an untouched uncommitted file: the checkout is not skipped" "SKIP checkout $U_REPO" "$out"
check "an untouched uncommitted file: the checkout is fast-forwarded" "CHECKOUT $U_REPO fast-forwarded to $(git -C "$U_DEV" rev-parse --short HEAD)" "$out"
check "the uncommitted change is kept" "a: mine" "$(cat "$U_REPO/.herdr-graph/settings.yaml")"
check "the fast-forward asks the reload" "present" "$([ -s "$XDG_STATE_HOME/herdr-graph/sessions/reload.want" ] && echo present || echo absent)"
ug "$U_REPO" checkout -q -- .herdr-graph/settings.yaml

echo "-- only the marketplace's repository counts"
git init -q -b main "$U_TMP/else" && ug "$U_TMP/else" commit -q --allow-empty -m init
: >"$U_TMP/log"
out="$(u self-update run --repo "$U_TMP/else" 2>&1)"; rc=$?
check_rc "run elsewhere: exit 6" 6 "$rc"
mkdir -p "$U_TMP/else/.claude-plugin" && cp "$U_REPO/.claude-plugin/marketplace.json" "$U_TMP/else/.claude-plugin/"
check "the same marketplace name in another repository is not enough" "NOT A MARKETPLACE SOURCE" "$(u self-update run --repo "$U_TMP/else" 2>&1)"
check_absent "nothing is updated" "plugin update" "$(ulog)"

echo "-- the merge hooks"
urelease 1.3.0
git -C "$U_REPO" worktree add -q -b feat/x "$U_TMP/wt-x" main
u lane new --repo "$U_REPO" --lane x --pattern solo --idea x --gate true --branch feat/x --workspace w-x >/dev/null
for n in impl tests; do u lane node --repo "$U_REPO" --lane x --node "$n" --status "done" --result pass >/dev/null; done
u lane set --repo "$U_REPO" --lane x --key pr --value https://github.com/o/mkt/pull/7 >/dev/null
echo '{"nameWithOwner":"o/mkt"}' >"$U_TMP/repo.json"
jq -cn --arg h "$(git -C "$U_TMP/wt-x" rev-parse HEAD)" '{"https://github.com/o/mkt/pull/7": {number: 7, url: "https://github.com/o/mkt/pull/7", state: "MERGED", headRefName: "feat/x", headRefOid: $h, createdAt: "2999-01-01T00:00:00Z"}}' >"$U_TMP/gh.json"
out="$(u engine tick --repo "$U_REPO" --lane x 2>&1)"
check "engine tick, a merge done elsewhere: updates" "UPDATED claude demo@mk" "$out"
: >"$U_TMP/log"
out="$(u engine tick --repo "$U_REPO" --lane x 2>&1)"
check_absent "the same pull request updates only once" "claude plugin" "$(ulog)"
u session set --key pane --value w1:p1 >/dev/null
HERDR_GRAPH_NO_SIGNAL=1 u notify reconcile --session graph >/dev/null 2>&1
check "the watcher has an event for the kept report" "plugins/- self-updated" "$(u notify list --session graph)"
check "the report is kept until it is read" "UPDATED claude demo@mk" "$(u self-update report)"
check_absent "then it is gone" "UPDATED" "$(u self-update report)"
check "merge.sh calls it after a merge" 'self-update.sh" merged --shown' "$(sed -n '/pr merge "\$url"/,$p' "$PLUGIN/scripts/merge.sh")"
u self-update merged --shown --repo "$U_REPO" --pr https://github.com/o/mkt/pull/8 >/dev/null
urelease 1.4.0
out="$(u self-update merged --shown --repo "$U_REPO" --pr https://github.com/o/mkt/pull/9)"
check "merge.sh's call prints the report" "UPDATED claude demo@mk" "$out"
check_absent "and leaves none to read" "UPDATED" "$(u self-update report)"
HERDR_GRAPH_NO_SIGNAL=1 u notify reconcile --session graph >/dev/null 2>&1
check_absent "a read report ends the event" "self-updated" "$(u notify list --session graph)"

echo "-- the sweep uses the toggle of the lane owner's session"
u session autoupdate off >/dev/null
u session set --session two --key orchestrator --value boss >/dev/null
u session autoupdate on --session two >/dev/null
# a merged lane is final, so the second merge is another lane's, owned by boss
git -C "$U_REPO" worktree add -q -b feat/y "$U_TMP/wt-y" main
u lane new --repo "$U_REPO" --lane y --pattern solo --idea y --gate true --branch feat/y --workspace w-y --owner boss >/dev/null
for n in impl tests; do u lane node --repo "$U_REPO" --lane y --node "$n" --status "done" --result pass >/dev/null; done
u lane set --repo "$U_REPO" --lane y --key pr --value https://github.com/o/mkt/pull/10 >/dev/null
jq -c --arg h "$(git -C "$U_TMP/wt-y" rev-parse HEAD)" '{"https://github.com/o/mkt/pull/10": (.[] | .number = 10 | .url = "https://github.com/o/mkt/pull/10" | .headRefName = "feat/y" | .headRefOid = $h)}' "$U_TMP/gh.json" >"$U_TMP/gh.tmp" && mv "$U_TMP/gh.tmp" "$U_TMP/gh.json"
urelease 1.5.0
out="$(u engine tick --repo "$U_REPO" --lane y 2>&1)"
check "on only in the owner's session: updates" "UPDATED claude demo@mk" "$out"
check_absent "no missing function" "command not found" "$out"

echo "-- a pr: draft lane, done with its PR open, updates when that PR merges later"
git -C "$U_REPO" worktree add -q -b feat/z "$U_TMP/wt-z" main
printf -- "- pr: draft\n" >"$U_TMP/draft.yaml"
u lane new --repo "$U_REPO" --lane z --pattern solo --idea z --gate true --branch feat/z --workspace w-z --owner boss --definition "$U_TMP/draft.yaml" >/dev/null
for n in impl tests; do u lane node --repo "$U_REPO" --lane z --node "$n" --status "done" --result pass >/dev/null 2>&1; done
u lane set --repo "$U_REPO" --lane z --key pr --value https://github.com/o/mkt/pull/11 >/dev/null
zpr() { jq -c --arg h "$(git -C "$U_TMP/wt-z" rev-parse HEAD)" --arg s "$1" --argjson d "$2" '{"https://github.com/o/mkt/pull/11": (.[] | .number = 11 | .url = "https://github.com/o/mkt/pull/11" | .headRefName = "feat/z" | .headRefOid = $h | .state = $s | .isDraft = $d)}' "$U_TMP/gh.json" >"$U_TMP/gh.tmp" && mv "$U_TMP/gh.tmp" "$U_TMP/gh.json"; }
zpr OPEN true
u engine tick --repo "$U_REPO" --lane z >/dev/null 2>&1
check "the draft lane is done before the merge" "done" "$(yq -r .state "$U_REPO/.git/herdr-graph/z.yaml")"
urelease 1.6.0
zpr MERGED false
out="$(u engine tick --repo "$U_REPO" --lane z 2>&1)"
check "its PR merged later: updates" "UPDATED claude demo@mk" "$out"
: >"$U_TMP/log"
u engine tick --repo "$U_REPO" --lane z >/dev/null 2>&1
check_absent "once" "claude plugin" "$(ulog)"

check "the skill sets only this toggle" "session.sh\" setting" "$(cat "$PLUGIN/skills/settings/SKILL.md" 2>/dev/null)"

echo "-- old herdr copies are pruned: the live one, the 5 newest others and copies in use stay"
U_BASE="$XDG_CONFIG_HOME/herdr/plugins/github-installations/demo.graph-abc"
ucopies() { # make copies 1-0 .. 10-0, older by number (10-0 newest); the live copy is 3-0
    rm -rf "${U_BASE:?}"
    local i
    for i in 1 2 3 4 5 6 7 8 9 10; do
        mkdir -p "$U_BASE/$i-0/checkout"
        touch -t "2023010112$(printf %02d "$i")" "$U_BASE/$i-0"
    done
    printf '%s\n' "$U_BASE/3-0/checkout" >"$U_TMP/herdr.managed"
}
# shellcheck disable=SC2012  # the names are digits
uleft() { (cd "$U_BASE" && ls -d -- *-0 | sort -n | tr '\n' ' '); }
ucopies
out="$(u self-update prune --plugin demo.graph --dry-run 2>&1)"
check "dry-run: names what it would remove" "WOULD REMOVE $U_BASE/1-0" "$out"
check "dry-run: keeps the live copy" "KEEP $U_BASE/3-0 (live)" "$out"
check "dry-run: removes nothing" "1-0 2-0 3-0 4-0 5-0 6-0 7-0 8-0 9-0 10-0 " "$(uleft)"
out="$(u self-update prune --plugin demo.graph 2>&1)"; rc=$?
check_rc "prune: exit 0" 0 "$rc"
check "10 copies: the live one and the 5 newest stay" "3-0 6-0 7-0 8-0 9-0 10-0 " "$(uleft)"
check "says how many went" "PRUNED demo.graph: 4 old copies removed" "$out"
ucopies
(cd "$U_BASE/2-0/checkout" && exec sleep 300) &
U_PID1=$!
bash -c 'trap "kill \$! 2>/dev/null; exit 0" TERM; sleep 300 & wait' "$U_BASE/1-0/checkout/x" &
U_PID2=$!
u self-update prune --plugin demo.graph >/dev/null 2>&1
check "copies in use (cwd, command line) stay" "1-0 2-0 3-0 6-0 7-0 8-0 9-0 10-0 " "$(uleft)"
kill "$U_PID1" "$U_PID2" 2>/dev/null; wait "$U_PID1" "$U_PID2" 2>/dev/null
ucopies
mkdir -p "$U_TMP/outside/7-0/checkout" "$U_TMP/outside/1-0"
printf '%s\n' "$U_TMP/outside/7-0/checkout" >"$U_TMP/herdr.managed"
out="$(u self-update prune --plugin demo.graph 2>&1)"; rc=$?
check_rc "a live copy outside the plugins folder: refused" 1 "$rc"
check "says why" "PRUNE REFUSED demo.graph" "$out"
check "nothing outside is removed" "present" "$([ -d "$U_TMP/outside/1-0" ] && echo present || echo absent)"
ucopies
echo 1.1.0 >"$U_TMP/herdr.ver"; urelease 1.9.0
out="$(u self-update run --repo "$U_REPO" 2>&1)"
check "a herdr update prunes old copies" "PRUNED demo.graph: 4 old copies removed" "$out"
check "after the update: the live one and the 5 newest stay" "3-0 6-0 7-0 8-0 9-0 10-0 " "$(uleft)"
ucopies
printf '%s\n' "$U_TMP/outside/7-0/checkout" >"$U_TMP/herdr.managed"
echo 1.1.0 >"$U_TMP/herdr.ver"
out="$(u self-update run --repo "$U_REPO" 2>&1)"
check "a failed prune is said" "PRUNE FAILED demo.graph (the update stands)" "$out"
check "a failed prune does not fail the update" "UPDATED herdr demo.graph 1.1.0 -> 1.9.0" "$out"
rm -f "$U_TMP/herdr.managed"

echo "-- a diverged main is never merged: only a fast-forward"
urelease 2.0.0
echo local >"$U_REPO/local.txt" && ug "$U_REPO" add local.txt && ug "$U_REPO" commit -qm local
head_before="$(git -C "$U_REPO" rev-parse HEAD)"
check "a diverged main is skipped" "SKIP checkout $U_REPO: main cannot be fast-forwarded to origin/main" "$(u self-update run --repo "$U_REPO" 2>&1)"
check "its local commit stays" "$head_before" "$(git -C "$U_REPO" rev-parse HEAD)"
rm -rf "$U_TMP"

#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# src/agy.sh -- sourced by the scripts one level up after common.sh; not run by itself.
# The agent kind agy (Google's Antigravity CLI): its sign-in check, the arguments of an access, the
# arguments that bring a conversation back, and the conversation id of a live agent. What is known
# of agy, and from where: docs/agy.md.

agy_app() { printf '%s\n' "$HOME/.gemini/antigravity-cli"; }
# the rules that agy-permissions.sh added for the orchestrator: {allow, deny, had}
agy_perm_record() { printf '%s\n' "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/agy/permissions-added.json"; }
agy_mark() { printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/agy-signed-in"; }

# agy_signed_in: 0 when a login of agy is known. An agy without a login opens the browser on a sign-in
# page, so nothing here starts it to find out. Known: its token file (only its size is read, never the
# text), an API key with the provider that uses it, Application Default Credentials, or the user's own
# mark for a login in the keyring of the system, which no script can see.
agy_signed_in() {
    local app
    app="$(agy_app)"
    [ ! -s "$app/antigravity-oauth-token-unified" ] || return 0
    [ -z "${AGY_ADC_AUTH:-}" ] || return 0
    [ ! -f "$(agy_mark)" ] || return 0
    [ -n "${GEMINI_API_KEY:-}" ] && jq -e '.modelProvider == "gemini"' "$app/settings.json" >/dev/null 2>&1
}
agy_no_login() { # -> the refusal text
    printf 'NOT SIGNED IN: agy has no login that this plugin can see. An agy without a login opens the browser, so it is not started. The user starts agy in a terminal and signs in. When agy is signed in through the keyring of the system, the user says so once: touch %s\n' "$(agy_mark)"
}

# extra_dirs LANE-JSON: the more folders of the lane's agents (input add_dirs, absolute paths with ","
# between them) -> EXTRA_DIRS (array) and EXTRA_WARN (one WARNING line per path that cannot be
# passed). A path with a space is refused: the start splits its arguments on spaces.
extra_dirs() {
    local d why
    EXTRA_DIRS=() EXTRA_WARN=""
    while IFS= read -r d; do
        d="${d#"${d%%[![:space:]]*}"}" d="${d%"${d##*[![:space:]]}"}"
        [ -n "$d" ] || continue
        why=""
        case "$d" in
            *[[:space:]]*) why="holds a space" ;;
            /*) [ -d "$d" ] || why="is no folder" ;;
            *) why="is not an absolute path" ;;
        esac
        if [ -z "$why" ]; then EXTRA_DIRS+=("$d")
        else EXTRA_WARN="$EXTRA_WARN${EXTRA_WARN:+$'\n'}WARNING add_dirs: $d $why; left out"; fi
    done < <(jq -r '.inputs.add_dirs // "" | tostring | split(",")[]' <<<"$1" 2>/dev/null)
}

# lane_checkout LANE-JSON: the checkout the lane's agents work in, empty when none is recorded
lane_checkout() {
    jq -r '[(.owned // [])[] | select(.status == "owned" and (.kind == "worktree" or .kind == "workspace") and (.path // "") != "" and (.extra | not))][-1].path // ""' <<<"$1" 2>/dev/null
}

agy_rule_path() { # PATH -> 0 when it can stand in a rule: absolute, no space, no sign of a pattern
    case "$1" in
        *[[:space:]]* | *'*'* | *'?'* | *'('* | *')'* | *'['* | *']'* | *'{'* | *'}'*) return 1 ;;
        /?*) return 0 ;;
        *) return 1 ;;
    esac
}

# agy_monitor_rules LANE-FOLDER LANE: one allow rule a line for what the role monitor runs and writes as
# routine (roles/monitor.md). agy runs a command that a rule allows outside its sandbox, where its deny
# rules do not hold, so the list is narrow:
#   - a rule is a prefix, so monitor.sh, feeder.sh and lane.sh are named by subcommand. Not here: what the
#     user or the orchestrator decides (monitor.sh allow, finding route and ack, tell, stop, restart, close)
#   - no jq and yq: they read any file (the protected data), and yq -i writes one
#   - pwd, sleep and date are patterns: a pattern matches the whole line, so no redirect, no second command
# The scripts: by the live-scripts link that the brief names, by this copy and by the newest one.
AGY_MONITOR_RUNS="monitor.sh check
monitor.sh sweep
monitor.sh until
monitor.sh targets
monitor.sh probe
monitor.sh guard
monitor.sh mask
monitor.sh push
monitor.sh streams
monitor.sh inbox
monitor.sh status
monitor.sh findings
monitor.sh finding raise
monitor.sh finding clear
feeder.sh list
feeder.sh check
report.sh
wait.sh
pr-ci.sh
lane.sh standup add
lane.sh standup progress"
agy_monitor_rules() {
    local root s
    while IFS= read -r root; do
        agy_rule_path "$root" || continue
        while IFS= read -r s; do printf 'command(bash %s/%s)\n' "$root" "$s"; done <<<"$AGY_MONITOR_RUNS"
    done < <(printf '%s\n' "$1/live-scripts" "$HERE" "$(newest_scripts)" | awk '!seen[$0]++')
    printf 'command(regex:%s)\n' 'pwd' 'sleep [0-9]+' "date( -u)?( ['\"]?\\+[%A-Za-z0-9:_-]+['\"]?)?"
    # its own state (monitor.sh, src/stream.sh, feeder.sh); its report and its findings file are in reports
    [ -n "$2" ] && agy_rule_path "$1/$2" || return 0
    for s in "$2-status.json" "reads/$2" "streams/lanes/$2" "feeders/$2"; do printf 'write_file(%s/%s)\n' "$1" "$s"; done
}

# agy_args ACCESS CHECKOUT LANE-FOLDER MODEL EFFORT ROLE LANE [EXTRA-FOLDER]...: sets AGY_ARGS (one line, words
# split on spaces), AGY_HELD (1: agy itself refuses a write in the checkout) and AGY_GIT (why git does
# not work in its sandbox for read access, empty: it works).
#   model, effort   of the role; options behind the model are kept, and a --mode there wins
#   --mode          the user's saved agentMode when it edits without a question (auto, accept-edits);
#                   none saved: auto, agy's own default; another one: accept-edits
#   --settings      rules of this session only, in a file of the state folder: the report folder may
#                   be written; for read access a deny rule on the checkout and on each extra folder.
#                   The sandbox shows a command only what is allowed, and the Git folder of a worktree
#                   is outside it, so git would fail and agy would stop on a question: read access
#                   allows reading (mounted read-only) the Git folder and the repository, but never
#                   the protected data of the lanes (<lane folder>/protected).
#                   The role monitor also gets its own commands and state paths (agy_monitor_rules).
#                   A deny rule beats every other rule and mode. The rules of --settings replace the
#                   saved ones (a trial), so the user's own are copied in, but not those that
#                   agy-permissions.sh added for the orchestrator. Settings that do not parse: no
#                   file, the brief guards
agy_args() {
    local access="$1" co="$2" ld="$3" model="$4" effort="$5" role="$6" lane="$7" app mode own='{}' d f json dir common="" rec strip=0
    local deny=() allow=()
    shift 7
    AGY_ARGS="" AGY_HELD=0 AGY_GIT="" AGY_OPEN=""
    app="$(agy_app)"
    [ -z "$model" ] || AGY_ARGS="--model $model"
    [ -z "$effort" ] || AGY_ARGS="${AGY_ARGS:+$AGY_ARGS }--effort $effort"
    if [ -s "$app/settings.json" ]; then
        own="$(jq -c 'if type == "object" then . else error("no object") end' "$app/settings.json" 2>/dev/null)" || own=""
        rec="$(jq -c '.allow | arrays' "$(agy_perm_record)" 2>/dev/null)"
        if [ -n "$own" ] && [ -n "$rec" ] && jq -e --argjson r "$rec" 'any(.permissions.allow[]?; . as $a | $r | index($a) != null)' <<<"$own" >/dev/null 2>&1; then
            own="$(jq -c --argjson r "$rec" '.permissions.allow -= $r' <<<"$own")" strip=1
        fi
    fi
    case " $model " in
        *" --mode "* | *" --mode="*) ;;
        *)
            mode=accept-edits
            [ -z "$own" ] || mode="$(jq -r 'if has("agentMode") then .agentMode else "auto" end' <<<"$own" 2>/dev/null)"
            case "$mode" in auto | accept-edits) ;; *) mode=accept-edits ;; esac
            AGY_ARGS="${AGY_ARGS:+$AGY_ARGS }--mode $mode" ;;
    esac
    for d in "$@"; do AGY_ARGS="$AGY_ARGS --add-dir $d"; done
    if [ -z "$own" ]; then AGY_GIT="the settings of agy do not parse" AGY_OPEN="$AGY_GIT"; return 0; fi
    # the protected data of the lanes: no guard of this plugin runs in agy, so each session has the rule
    if agy_rule_path "$ld"; then allow=("write_file($ld/reports)") deny=("read_file($ld/protected)")
        if [ "$role" = monitor ]; then while IFS= read -r d; do allow+=("$d"); done < <(agy_monitor_rules "$ld" "$lane"); fi
    elif [ -n "$ld" ]; then AGY_OPEN="the path of the lane folder holds a space or a pattern sign"; fi
    # a checkout that holds the lane folder (the main checkout) is not denied: the report goes there
    if [ "$access" = read ] && agy_rule_path "$co"; then
        case "$ld/" in
            "$co"/*) ;;
            *)
                AGY_HELD=1 deny+=("write_file($co)")
                for d in "$@"; do if agy_rule_path "$d"; then deny+=("write_file($d)"); fi; done ;;
        esac
    fi
    if [ "$access" = read ]; then
        if [ -z "$co" ]; then AGY_GIT="no checkout of the lane is known"
        elif common="$(git_common_dir "$co" 2>/dev/null)" && [ -n "$common" ]; then
            case "$common/" in
                "$co"/*) ;; # the main checkout: its Git folder is inside the work folder
                *)
                    if agy_rule_path "$common" && agy_rule_path "$ld"; then
                        allow+=("read_file($common)")
                        [ "${common##*/}" != .git ] || allow+=("read_file(${common%/.git})")
                    else AGY_GIT="the path of the Git folder holds a space or a pattern sign"; fi ;;
            esac
        fi
    fi
    [ "${#allow[@]}" -gt 0 ] || [ "$AGY_HELD" = 1 ] || [ "$strip" = 1 ] || return 0
    json="$(jq -c --argjson n "${#allow[@]}" '(.permissions // {}) as $p | $ARGS.positional[:$n] as $a | $ARGS.positional[$n:] as $d
        | {permissions: ($p + (if ($a | length) > 0 then {allow: (($p.allow // []) + $a)} else {} end)
            + (if ($d | length) > 0 then {deny: (($p.deny // []) + $d)} else {} end))}' \
        --args ${allow[@]+"${allow[@]}"} ${deny[@]+"${deny[@]}"} <<<"$own" 2>/dev/null)"
    dir="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/agy"
    f="$dir/$access-$(printf '%s' "$json" | cksum | awk '{print $1 "-" $2}').json"
    case "$f" in *[[:space:]]*) AGY_HELD=0 AGY_GIT="the path of the state folder holds a space" AGY_OPEN="the path of the state folder holds a space"; return 0 ;; esac
    if [ -n "$json" ] && mkdir -p "$dir" 2>/dev/null && (umask 077; printf '%s\n' "$json" >"$f.$$") 2>/dev/null && mv "$f.$$" "$f"; then
        AGY_ARGS="$AGY_ARGS --settings $f"
    else
        # shellcheck disable=SC2034  # AGY_GIT: for kind.sh
        AGY_HELD=0 AGY_GIT="the session settings could not be written" AGY_OPEN="the session settings could not be written"
    fi
}

# agy_warnings ACCESS: after agy_args, one WARNING line for each thing that the session settings do not do
agy_warnings() {
    [ -z "$AGY_OPEN" ] || printf 'WARNING agy can read the protected data of the lanes: no rule against it could be set (%s)\n' "$AGY_OPEN"
    [ "$1" = read ] || return 0
    [ -z "$AGY_GIT" ] || printf 'WARNING agy cannot read the Git folder of the lane in its sandbox (%s): git asks the user there\n' "$AGY_GIT"
}

# agy_resume_args REPO LANE-JSON AGENT SESSION [CHECKOUT]: sets AGY_ARGS (and AGY_WARN, the WARNING
# lines for the caller to print) to what opens the agent's
# conversation again with the rights of its role (the role of its node; no role known: read access).
# CHECKOUT: else the one the lane records
agy_resume_args() {
    local repo="$1" lj="$2" role file front='{}' access=read ld
    role="$(jq -r --arg a "$3" '.graph[(.agents // {})[$a].node // ""].agent // ""' <<<"$lj" 2>/dev/null)"
    if [ -n "$role" ] && file="$(resolve roles "$role" "$repo" 2>/dev/null)"; then
        front="$(awk 'NR==1 && /^---$/ {f=1; next} f && /^---$/ {exit} f' "${file%%	*}" | yq -o=json '.' 2>/dev/null)" || front='{}'
        access="$(jq -r '.access // "write"' <<<"$front")"
    fi
    ld="$(lane_dir "$repo" 2>/dev/null)" || ld=""
    extra_dirs "$lj"
    agy_args "$access" "${5:-$(lane_checkout "$lj")}" "$ld" "$(jq -r '.model // ""' <<<"$front")" \
        "$(jq -r '.effort // ""' <<<"$front")" "$role" "$(jq -r '.lane // ""' <<<"$lj")" ${EXTRA_DIRS[@]+"${EXTRA_DIRS[@]}"}
    AGY_ARGS="--conversation $4 $AGY_ARGS"
    # shellcheck disable=SC2034  # for reopen.sh and restore.sh
    AGY_WARN="$(agy_warnings "$access"
        [ "$access" != read ] || [ "$AGY_HELD" = 1 ] || echo "WARNING agy itself does not refuse a write of $3 in its folder; only its brief does")"
}

# agy_sessions AGENT-LIST-JSON LANE-JSON: the list, with the conversation id of each live agy agent of
# the lane that Herdr gave none (Herdr knows it only with its own agy integration). agy keeps the
# latest conversation of each folder in cache/last_conversations.json. No guess: the agent is the
# only live agy in its folder, no other agent of the lane has that id, and the conversation began
# after the agent started.
agy_sessions() {
    local list="$1" map name sid since first
    case "$list" in *'"agy"'*) ;; *) printf '%s' "$list"; return 0 ;; esac
    map="$(jq -c 'objects' "$(agy_app)/cache/last_conversations.json" 2>/dev/null)"
    [ -n "$map" ] || { printf '%s' "$list"; return 0; }
    while IFS=$'\t' read -r name sid since; do
        [ -n "$name" ] && [ -n "$since" ] || continue
        first="$(head -1 "$(agy_app)/brain/$sid/.system_generated/logs/transcript.jsonl" 2>/dev/null | jq -r '.created_at // ""' 2>/dev/null)"
        [ -n "$first" ] || continue
        [[ "${first%%[.Z]*}" < "${since%%[.Z]*}" ]] && continue
        list="$(jq -c --arg n "$name" --arg s "$sid" '(.result.agents[] | select(.name == $n)).agent_session = {value: $s}' <<<"$list")"
    done < <(jq -r --argjson m "$map" --argjson l "$2" '[.result.agents[]? | select(.agent == "agy")] as $a
        | $a[] | select((.agent_session.value // "") == "" and (.name // "") != "" and (.cwd // "") != "") | . as $x
        | select(([$a[] | select(.cwd == $x.cwd)] | length) == 1)
        | ($m[$x.cwd] // "") as $s | select(($s | type) == "string" and ($s | test("^[A-Za-z0-9-]+$")))
        | select(any(($l.agents // {}) | to_entries[]; .key != $x.name and .value.session == $s) | not)
        | [$x.name, $s, ([($l.owned // [])[] | select(.kind == "agent" and (.id == $x.name or .name == $x.name)) | .at // empty] | last // "")] | @tsv' <<<"$list" 2>/dev/null)
    printf '%s' "$list"
}

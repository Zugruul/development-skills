#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# self-update.sh -- update the installed plugins after a merge in the repository they come from.
# Usage:
#   self-update.sh run    [--repo DIR]                       update every client now
#   self-update.sh merged --pr URL [--repo DIR] [--session S] [--shown]
#                                      (merge.sh and cleanup.sh) only while auto-update is on for the
#                                      repository, once per pull request. The report is printed and,
#                                      without --shown, kept for the watcher's self-updated event
#   self-update.sh report [--session S]                      print the kept report, once
#   self-update.sh prune  [--keep N] [--dry-run] [--plugin ID]
#                                      remove old herdr copies of a plugin installed from GitHub
#                                      (ID: this plugin's herdr id by default)
# Prune: herdr checks out each GitHub update into a new <base>/<n>-0 folder and keeps the old ones.
# After each successful herdr update (run, merged) and on the prune command, these stay: the copy
# herdr serves now (its source.managed_path), the N newest others by folder time (5 by default),
# and every copy a running process uses (its cwd, or a path under the copy in its command line).
# The rest is removed, only when <base> sits directly in
# ${XDG_CONFIG_HOME:-$HOME/.config}/herdr/plugins/github-installations and the folder name is <n>-0.
# Without /proc and without lsof nothing is removed. A failed prune never fails the update: the
# report says it. --dry-run prints KEEP and WOULD REMOVE lines and removes nothing.
# The marketplace is the one named by the repository's marketplace.json, and a client's (or herdr's)
# copy of it counts only when its source is this repository (same git folder, or the same origin
# owner/name). A local checkout a client reads from is fast-forwarded only when it is on main and
# git merge --ff-only accepts it (an uncommitted change the update does not touch stays); else it
# is skipped with git's reason and nothing installs from it. A run that has nothing to do changes
# nothing. A client that is not installed is passed over.
# After a change: reload.want in the session folder names the update; notify.sh types /reload-plugins
# into each idle Claude Code orchestrator once for it (src/events.sh reload_push). A checkout that
# is skipped says why and the git command to update it by hand.
# Exit codes: 0 ok, 1 a step failed, 2 usage, 6 the repository is no installed marketplace's source.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/proc.sh
. "$HERE/src/proc.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="self-update.sh run|merged --pr URL|report|prune [--repo DIR] [--session S] [--shown] [--keep N] [--dry-run] [--plugin ID]"
cmd="${1:-}"
case "$cmd" in run | merged | report | prune) shift ;; *) usage "$USAGE" ;; esac
repo="$(pwd)" session="" pr="" shown=0 keep=5 dry=0 plugin=""
while [ $# -gt 0 ]; do
    case "$1" in
        --keep) need_value "$1" $#; keep="$2"; shift 2 ;;
        --dry-run) dry=1; shift ;;
        --plugin) need_value "$1" $#; plugin="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --pr) need_value "$1" $#; pr="$2"; shift 2 ;;
        --shown) shown=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq git
session="${session:-$(default_session)}"
state_dir="$(session_dir)"
state="$state_dir/$session.selfupdate.json"

state_json() { jq -c 'objects' "$state" 2>/dev/null || echo '{}'; }
state_change() { # jq program, jq args...
    local prog="$1" out def='{}'
    shift
    out="$(state_json)"
    mkdir -p "$state_dir"
    jq -c "$@" "$prog" <<<"${out:-$def}" >"$state.tmp" && mv "$state.tmp" "$state"
}

case "$keep" in '' | *[!0-9]*) usage "$USAGE" ;; esac

# proc_paths: the cwd of every running process this user can read, and each word of its command line
proc_paths() {
    local p
    if [ -d /proc/self ]; then
        for p in /proc/[0-9]*; do
            readlink "$p/cwd" 2>/dev/null
            { tr '\0' '\n' <"$p/cmdline"; } 2>/dev/null
            echo
        done
    elif command -v lsof >/dev/null 2>&1; then
        lsof -a -d cwd -Fn 2>/dev/null | sed -n 's/^n//p'
        ps -axww -o args= 2>/dev/null | tr ' ' '\n'
    else
        return 1
    fi
}
mtime_of() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }
# prune_copies ID KEEP DRY: remove old herdr copies of plugin ID (see the header); prints what it did
prune_copies() {
    local id="$1" n="$2" dry="$3" managed live base root procs d name why kept=0 removed=0 err=0
    managed="$(hx plugin list --json 2>/dev/null | jq -r --arg i "$id" '[.result.plugins[]? | select(.plugin_id == $i)][0].source.managed_path // ""')"
    [ -n "$managed" ] || return 0
    live="$(dirname "$managed")" base="$(dirname "$(dirname "$managed")")"
    root="${XDG_CONFIG_HOME:-$HOME/.config}/herdr/plugins/github-installations"
    case "$base" in */../* | */./* | */.. | */.) echo "PRUNE REFUSED $id: $base is no plain path"; return 1 ;; esac
    [ "$(dirname "$base")" = "$root" ] || { echo "PRUNE REFUSED $id: $base is not in $root"; return 1; }
    printf '%s\n' "${live##*/}" | grep -Eqx '[0-9]+-0' || { echo "PRUNE REFUSED $id: the live copy $live is no <n>-0 folder"; return 1; }
    procs="$(proc_paths)" || { echo "PRUNE REFUSED $id: no /proc and no lsof to see which copies run"; return 1; }
    while IFS= read -r d; do
        [ -n "$d" ] || continue
        name="${d##*/}" why=""
        if [ "$d" = "$live" ]; then why=live
        elif grep -Fxq -- "$d" <<<"$procs" || grep -Fq -- "$d/" <<<"$procs"; then why="in use"
        elif [ "$kept" -lt "$n" ]; then why=newest; kept=$((kept + 1))
        fi
        if [ -n "$why" ]; then
            [ "$dry" -eq 0 ] || echo "KEEP $d ($why)"
            continue
        fi
        if [ "$dry" -eq 1 ]; then echo "WOULD REMOVE $d"; removed=$((removed + 1)); continue; fi
        if rm -rf -- "${base:?}/${name:?}"; then removed=$((removed + 1)); else err=1; echo "PRUNE FAILED $id: could not remove $d"; fi
    done < <(for d in "$base"/*; do
        name="${d##*/}"
        # shellcheck disable=SC2015  # on purpose: continue when any test fails
        [ -d "$d" ] && [ ! -L "$d" ] && printf '%s\n' "$name" | grep -Eqx '[0-9]+-0' || continue
        printf '%s\t%s\n' "$(mtime_of "$d")" "$d"
    done | sort -t"$(printf '\t')" -k1,1nr | cut -f2-)
    [ "$removed" -eq 0 ] || [ "$dry" -eq 1 ] || echo "PRUNED $id: $removed old copies removed"
    return "$err"
}

if [ "$cmd" = prune ]; then
    [ -n "$plugin" ] || plugin="$(sed -n 's/^id *= *"\(.*\)"/\1/p' "$HERE/../herdr-plugin.toml" 2>/dev/null | head -n 1)"
    [ -n "$plugin" ] || die "no plugin id: pass --plugin ID" 2
    prune_copies "$plugin" "$keep" "$dry"
    exit $?
fi

if [ "$cmd" = report ]; then
    out="$(state_json | jq -r '.report // ""')"
    [ -z "$out" ] || { printf '%s\n' "$out"; state_change 'del(.report, .stamp, .lane_repo)'; }
    exit 0
fi

entry="$(repo_entry "$repo")" || die "$repo is not in a git repository" 2
REPO_COMMON="${entry%%$'\t'*}" repo="${entry#*$'\t'}"

if [ "$cmd" = merged ]; then
    [ -n "$pr" ] || usage "$USAGE"
    case "$(autoupdate_state "$session" "$repo")" in "on "*) ;; *) exit 0 ;; esac
    # handled once; a failed update is tried again by later sweeps, three times in all
    ! state_json | jq -e --arg u "$pr" '(.tries[$u] // 0) >= 3' >/dev/null || exit 0
fi

# owner/name of a remote URL or path, lowercase
slug_of() { # url
    printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]' | sed -e 's#/*$##' -e 's#\.git$##' -e 's#:#/#g' | awk -F/ 'NF >= 2 {print $(NF-1) "/" $NF}'
}
REPO_SLUG="$(slug_of "$(git -C "$repo" remote get-url origin 2>/dev/null)")"
same_slug() { [ -n "$REPO_SLUG" ] && [ "$(slug_of "$1")" = "$REPO_SLUG" ]; }
same_checkout() { # folder -> 0 when it is a checkout of this repository
    local e
    e="$(repo_entry "$1" 2>/dev/null)" || return 1
    [ "${e%%$'\t'*}" = "$REPO_COMMON" ] || same_slug "$(git -C "$1" remote get-url origin 2>/dev/null)"
}
top_of() { git -C "$1" rev-parse --show-toplevel 2>/dev/null; }
have() { command -v "$1" >/dev/null 2>&1; }

mkt="$(jq -r '.name // ""' "$repo/.claude-plugin/marketplace.json" 2>/dev/null || true)"
[ -n "$mkt" ] || mkt="$(jq -r '.name // ""' "$repo/.agents/plugins/marketplace.json" 2>/dev/null || true)"
[ -n "$mkt" ] || { [ "$cmd" = merged ] && exit 0; die "NOT A MARKETPLACE SOURCE: $repo has no marketplace.json" 6; }

# 1. What each client has, read BEFORE any checkout moves: a client that reads a folder shows the new
# version at once. *_dir: the local checkout it reads from ("-": the client fetches by itself).
claude_dir="" claude_root="" claude_had='[]' codex_dir="" codex_root="" codex_git=0 codex_had='[]' herdr_had='[]' links="" checkouts=""
claude_list() { claude plugin list --json 2>/dev/null | jq -c --arg m "@$mkt" '[.[] | select(.id | endswith($m))]'; }
codex_list() { codex plugin list --json 2>/dev/null | jq -c --arg m "$mkt" '[.installed[]? | select(.marketplaceName == $m) | {id: .pluginId, name, version}]'; }
ids="$(sed -n 's/^id *= *"\(.*\)"/\1/p' "$repo"/plugins/*/herdr-plugin.toml 2>/dev/null | jq -Rsc 'split("\n") | map(select(. != ""))')"
herdr_list() {
    hx plugin list --json 2>/dev/null | jq -c --argjson ids "${ids:-[]}" \
        '[.result.plugins[]? | select(.plugin_id as $i | $ids | index($i)) | {id: .plugin_id, version, kind: .source.kind, root: (.plugin_root // ""), source}]'
}

if have claude; then
    m="$(claude plugin marketplace list --json 2>/dev/null | jq -c --arg m "$mkt" '[.[] | select(.name == $m)][0] // empty')"
    if [ -n "$m" ]; then
        claude_root="$(jq -r '.installLocation // .path // ""' <<<"$m")"
        if [ "$(jq -r .source <<<"$m")" = directory ]; then
            d="$(top_of "$(jq -r '.path // ""' <<<"$m")")"
            [ -z "$d" ] || ! same_checkout "$d" || claude_dir="$d"
        else
            u="$(jq -r '.repo // .url // ""' <<<"$m")"
            ! same_slug "$u" || claude_dir="-"
        fi
        [ -z "$claude_dir" ] || claude_had="$(claude_list)"
    fi
fi
if have codex; then
    m="$(codex plugin marketplace list --json 2>/dev/null | jq -c --arg m "$mkt" '[.marketplaces[]? | select(.name == $m)][0] // empty')"
    if [ -n "$m" ]; then
        codex_root="$(jq -r '.root // ""' <<<"$m")"
        if [ "$(jq -r '.marketplaceSource.sourceType // ""' <<<"$m")" = git ]; then
            ! same_slug "$(jq -r '.marketplaceSource.source' <<<"$m")" || { codex_dir="-" codex_git=1; }
        else
            d="$(top_of "$codex_root")"
            [ -z "$d" ] || ! same_checkout "$d" || codex_dir="$d"
        fi
        [ -z "$codex_dir" ] || codex_had="$(codex_list)"
    fi
fi
if have herdr; then
    all="$(herdr_list)"
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        if [ "$(jq -r .kind <<<"$p")" = local ]; then
            d="$(top_of "$(jq -r .root <<<"$p")")"
            if [ -z "$d" ] || ! same_checkout "$d"; then continue; fi
        else
            # from GitHub: its source must name this repository, in one string or as owner and repo
            jq -e --arg s "$REPO_SLUG" '$s != "" and ([.source | .. | strings | ascii_downcase] as $v
                | any($v[]; contains($s)) or all($s | split("/")[]; . as $part | $v | index($part) != null))' >/dev/null <<<"$p" || continue
            d="-"
        fi
        herdr_had="$(jq -c --argjson p "$p" --arg d "$d" '. + [$p + {dir: $d}]' <<<"$herdr_had")"
    done < <(jq -c '.[]?' <<<"${all:-[]}")
fi
# install-skills.sh installs: links into a checkout, which are live; new skills need it run again
for pair in "claude|${CLAUDE_CONFIG_DIR:-$HOME/.claude}" "codex|$HOME/.agents" \
    "opencode|${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}"; do
    for l in "${pair#*|}"/skills/* "${pair#*|}"/plugins/*.js; do
        [ -L "$l" ] || continue
        to="$(readlink "$l")"
        case "$to" in /*) ;; *) to="$(dirname "$l")/$to" ;; esac
        [ -d "$to" ] || to="$(dirname "$to")"
        d="$(top_of "$to")"
        if [ -z "$d" ] || [ ! -f "$d/install-skills.sh" ] || ! same_checkout "$d"; then continue; fi
        links="$links${pair%%|*}|$d
"
        break
    done
done

checkouts="$({
    printf '%s\n%s\n' "$claude_dir" "$codex_dir"
    jq -r '.[].dir' <<<"$herdr_had"
    printf '%s' "$links" | cut -d'|' -f2-
} | awk '$0 != "" && $0 != "-" && !seen[$0]++')"
if [ -z "$checkouts$claude_dir$codex_dir$links" ] && [ "$herdr_had" = '[]' ]; then
    [ "$cmd" = merged ] && exit 0
    die "NOT A MARKETPLACE SOURCE: no client has the marketplace $mkt from $repo" 6
fi
lock_in "$state_dir/selfupdate"

report="" failed=0 changed=0 skipped=""
say() { report="$report${report:+
}$1"; }
fail() { say "FAILED $1: $(printf '%s' "$2" | tr '\n' ' ' | cut -c1-300)"; failed=1; }
updated() { say "UPDATED $1 $2 $3 -> $4"; changed=1; }
skip() { skipped="$skipped|$1|"; say "SKIP checkout $1: $2; update it yourself: git -C $1 fetch origin main && git -C $1 merge --ff-only origin/main"; }
usable() { case "$skipped" in *"|$1|"*) return 1 ;; esac; }
versions() { # checkout -> "plugin version" lines
    local f
    for f in "$1"/plugins/*/.claude-plugin/plugin.json; do
        [ -f "$f" ] && jq -r '"\(.name) \(.version)"' "$f"
    done
}

# 2. fast-forward each checkout on main; never anything else
while IFS= read -r d; do
    [ -n "$d" ] || continue
    br="$(git -C "$d" symbolic-ref --short -q HEAD || echo 'no branch')"
    [ "$br" = main ] || { skip "$d" "it is on $br, not main"; continue; }
    # uncommitted changes alone do not hold it: --ff-only refuses, and changes nothing, when the
    # update would overwrite one; it is never stashed, reset or cleaned
    out="$(git_limit -C "$d" fetch -q origin main 2>&1)" || { fail "fetch in $d" "$out"; skipped="$skipped|$d|"; continue; }
    old="$(git -C "$d" rev-parse HEAD)" was="$(versions "$d")"
    out="$(git -C "$d" merge -q --ff-only FETCH_HEAD 2>&1)" || { skip "$d" "main cannot be fast-forwarded to origin/main: $(head -1 <<<"$out")"; continue; }
    [ "$(git -C "$d" rev-parse HEAD)" != "$old" ] || continue
    changed=1
    say "CHECKOUT $d fast-forwarded to $(git -C "$d" rev-parse --short HEAD)"
    while read -r name v; do
        o="$(awk -v n="$name" '$1 == n {print $2}' <<<"$was")"
        [ "$o" = "$v" ] || updated "checkout $d" "$name" "${o:-new}" "$v"
    done < <(versions "$d")
done <<<"$checkouts"

report_changes() { # client, list before, list after
    local id old new
    while IFS=$'\t' read -r id old new; do
        [ -n "$id" ] && updated "$1" "$id" "$old" "$new"
    done < <(jq -r --argjson a "${3:-[]}" '.[] | . as $b | $a[] | select(.id == $b.id and .version != $b.version) | [.id, $b.version, .version] | @tsv' <<<"${2:-[]}")
}

# 3. Claude Code: refresh the marketplace, then update each installed plugin behind its catalog
if [ -n "$claude_dir" ] && usable "$claude_dir"; then
    if out="$(claude plugin marketplace update "$mkt" 2>&1)"; then
        while IFS=$'\t' read -r id v scope; do
            name="${id%@*}"
            new="$(jq -r --arg n "$name" '.plugins[] | select(.name == $n) | .version // ""' "$claude_root/.claude-plugin/marketplace.json" 2>/dev/null)"
            [ -n "$new" ] && [ "$new" != "$v" ] || continue
            out="$(claude plugin update "$id" --scope "$scope" 2>&1)" || fail "claude plugin update $id" "$out"
        done < <(jq -r '.[] | [.id, .version, (.scope // "user")] | @tsv' <<<"$claude_had")
        report_changes claude "$claude_had" "$(claude_list)"
    else
        fail "claude plugin marketplace update $mkt" "$out"
    fi
fi
# Codex: refresh a git marketplace (a local one has nothing to refresh); "plugin add" again installs
if [ -n "$codex_dir" ] && usable "$codex_dir"; then
    ok=1
    [ "$codex_git" -eq 0 ] || out="$(codex plugin marketplace upgrade "$mkt" 2>&1)" || { ok=0; fail "codex plugin marketplace upgrade $mkt" "$out"; }
    if [ "$ok" -eq 1 ]; then
        while IFS=$'\t' read -r id name v; do
            [ -n "$id" ] || continue
            new="$(jq -r '.version // ""' "$codex_root/plugins/$name/.codex-plugin/plugin.json" 2>/dev/null)"
            [ -n "$new" ] && [ "$new" != "$v" ] || continue
            out="$(codex plugin add "$id" 2>&1)" || fail "codex plugin add $id" "$out"
        done < <(jq -r '.[] | [.id, .name, .version] | @tsv' <<<"$codex_had")
        report_changes codex "$codex_had" "$(codex_list)"
    fi
fi
# herdr: one from GitHub is updated (it skips an unchanged commit); a linked one follows its checkout
while IFS=$'\t' read -r id kind; do
    [ -n "$id" ] && [ "$kind" != local ] || continue
    out="$(hx plugin update "$id" --yes 2>&1)" || out="$(hx plugin update "$id" --yes 2>&1)" || { fail "herdr plugin update $id" "$out"; continue; }
    # after a successful update only: old copies go; a failed prune is said, never fails the update
    if out="$(prune_copies "$id" 5 0 2>&1)"; then [ -z "$out" ] || say "$out"; else say "PRUNE FAILED $id (the update stands): $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300)"; fi
done < <(jq -r '.[] | [.id, .kind] | @tsv' <<<"$herdr_had")
if [ "$herdr_had" != '[]' ]; then
    after="$(herdr_list)"
    report_changes herdr "$herdr_had" "$after"
    # a changed graph plugin: one restart action replaces its open panels in place and leaves none
    # open when none was (two toggles raced: the call returns before the action ran, and the second
    # toggle could close the panel again or fail to open it)
    while IFS= read -r id; do
        [ -n "$id" ] || continue
        out="$(hx plugin action invoke restart --plugin "$id" 2>&1)" || fail "restart of the panel of $id" "$out"
    done < <(jq -r --argjson a "${after:-[]}" '.[] | . as $b | select(.id | endswith(".graph")) | $a[] | select(.id == $b.id and .version != $b.version) | .id' <<<"$herdr_had")
fi
# install-skills.sh installs (OpenCode's way): run the installer again for new skills and plugins
while IFS='|' read -r client d; do
    if [ -z "$client" ] || ! usable "$d"; then continue; fi
    if out="$(bash "$d/install-skills.sh" "$client" --global 2>&1)"; then
        [ "$changed" -eq 0 ] || say "OK $client install-skills.sh (links into $d)"
    else
        fail "$client install-skills.sh" "$out"
    fi
done <<<"$links"

if [ "$changed" -eq 1 ]; then
    # the engine's timer runs the code it started with: it hands over to the new copy at its next step
    loopd="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph"
    # the request names the newest copy this one sees (a client cache keeps one folder per version):
    # the loop restarts from it, or from a newer copy it knows (engine.sh loop_newest)
    mkdir -p "$loopd" && printf '%s\n' "$(newest_scripts 2>/dev/null)" >"$loopd/loop.restart" && say "LOOP restart requested: the engine's timer restarts on the new code within 5 s"
    # Claude Code orchestrators: notify.sh types /reload-plugins once per update, when idle (src/events.sh reload_push)
    want="$(printf '%s\n' "$report" | grep '^UPDATED ' | cksum | cut -d' ' -f1)"
    printf '%s\n' "$want" >"$state_dir/reload.want" && say "RELOAD: each Claude Code orchestrator gets /reload-plugins typed in once, when it is idle with an empty input box"
    if [ -n "$codex_dir" ] || printf '%s' "$links" | grep -Eq '^(codex|opencode)[|]'; then
        say "RESTART: Codex and OpenCode chats are not reloaded automatically: start a new chat there to load new skills and hooks (Codex also asks you to trust changed hooks)."
    fi
fi
notable=1
if [ -z "$report" ]; then report="NOTHING TO UPDATE (marketplace $mkt)" notable=0; fi
printf '%s\n' "$report"

if [ "$cmd" = merged ]; then
    n=3
    [ "$failed" -eq 0 ] || n=1
    state_change '.tries[$u] = ((.tries[$u] // 0) + $n)' --arg u "$pr" --argjson n "$n"
    if [ "$shown" -eq 0 ] && [ "$notable" -eq 1 ]; then
        state_change '.report = ([.report // empty, $r] | join("\n")) | .stamp = $now | .lane_repo = $repo' \
            --arg r "$report" --arg now "$(now)" --arg repo "$repo"
        ! have herdr || hx notification show "Plugins self-update" --body "$report" >/dev/null 2>&1 || true
    fi
fi
unlock
exit "$failed"

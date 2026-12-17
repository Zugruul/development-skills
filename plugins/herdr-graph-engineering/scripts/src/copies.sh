#!/usr/bin/env bash
# src/copies.sh -- sourced by the scripts one level up; not run by itself.
# The copies of the plugin and which one runs: the loop's choice (loop_newest, engine.sh) and the
# handover of a hook or feeder entry script to that copy (copy_handover). Needs src/common.sh
# (copy_newer, newest_scripts) for loop_newest; copy_handover's first checks are builtins only.
# shellcheck disable=SC2034

# The copies of the plugin a user has (a checkout, Herdr's install, each client's plugin cache) do
# not sit side by side, so newest_scripts alone cannot compare them. Every tick and every loop
# records its scripts folder in the state folder's file `copies` (one line each, builtins), and the
# loop runs the newest of them (loop_newest): a loop of an older copy, or of a copy that was removed,
# hands over. At an equal version the later commit wins (copy_newer); equal copies keep the running
# loop. A copy in a linked git worktree (a lane's
# checkout: its .git is a file that names a worktrees folder) is never recorded or chosen: its
# branch may hold a bumped version or code not merged yet (copy_linked). Only an installed copy and
# the primary checkout count. An installed Herdr copy (copy_installed) always wins over every other
# copy, whatever the versions: a branch switch or an edit in a development checkout must never change
# the running loop's code (F30). The others count only when no installed Herdr copy is known.
LOOP_STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph"

# copy_installed DIR: 0 when DIR is in Herdr's own plugin folder (where `herdr plugin list --json`
# puts each managed_path), so a copy Herdr installed and updates, not a development checkout
copy_installed() {
    case "$1" in "${XDG_CONFIG_HOME:-$HOME/.config}/herdr/plugins/"*) return 0 ;; esac
    return 1
}

# copy_linked DIR: 0 when DIR is inside a linked git worktree: the nearest .git above it is a file
# whose gitdir names a worktrees folder (builtins only; a submodule's .git file names modules)
copy_linked() {
    local d="$1" l=""
    while [ -n "$d" ] && [ "$d" != / ]; do
        if [ -f "$d/.git" ]; then
            { read -r l <"$d/.git"; } 2>/dev/null
            case "$l" in gitdir:*/worktrees/*) return 0 ;; esac
            return 1
        fi
        [ ! -e "$d/.git" ] || return 1
        d="${d%/*}"
    done
    return 1
}

# copy_version SCRIPTS-DIR: the version of the copy whose scripts folder that is, empty when unreadable
copy_version() { jq -r '.version // ""' "$1/../.claude-plugin/plugin.json" 2>/dev/null; }

# loop_newest [SCRIPTS-DIR]...: the scripts folder of the newest copy known: the ones given first
# (a copy that asked), this one, the copies in `copies`, and each one's newest sibling
# (newest_scripts: a client's cache keeps one folder per version). At an equal version the later
# commit wins (copy_newer), as in newest_scripts and live_scripts; the first of equal copies wins.
# An installed Herdr copy (copy_installed) wins over any other copy, also an older one or a tie.
# A copy in a linked worktree (copy_linked) and a copy without engine.sh do not count; with none
# left, it prints nothing. Missing copies are dropped from `copies`.
# shellcheck disable=SC2120  # engine.sh passes copies (loop_restart); copy_handover passes none
loop_newest() {
    local best="" bestv="" inst="" instv="" c s n v k seen=$'\n' gone=0 all=() owner=() copy_names=()
    # which copies there are, from file names only; then each one is read one time
    COPIES_DONE=$'\n'
    while IFS= read -r c; do
        [ -n "$c" ] || continue
        if [ ! -f "$c/engine.sh" ]; then gone=1; continue; fi
        # a copy in a linked worktree whose siblings are in it too: none of them counts, so ask no version
        ! { copy_linked "$c" && copy_linked "${c%/*/*}"; } || continue
        case "$seen" in *$'\n'"$c"$'\n'*) ;; *) seen="$seen$c"$'\n' owner+=(-1) all+=("$c") ;; esac
        # the place of this copy in the list: a copy beside it counts only with the same plugin name
        k=0
        while [ "${all[$k]}" != "$c" ]; do k=$((k + 1)); done
        copies_beside "$c"
        for s in ${COPIES_BESIDE[@]+"${COPIES_BESIDE[@]}"}; do
            case "$seen" in *$'\n'"$s"$'\n'*) ;; *) seen="$seen$s"$'\n' owner+=("$k") all+=("$s") ;; esac
        done
    done < <(printf '%s\n' "$@" "$HERE"; cat "$LOOP_STATE_DIR/copies" 2>/dev/null)
    k=0
    while IFS=$'\037' read -r s n v; do
        # the lines come in the order of the list; a copy that cannot be read has none
        while [ "$k" -lt "${#all[@]}" ] && [ "${all[$k]}" != "$s" ]; do copy_names[k]="" k=$((k + 1)); done
        [ "$k" -lt "${#all[@]}" ] || break
        copy_names[k]="$n"
        [ "${owner[$k]}" -lt 0 ] || { [ -n "$n" ] && [ "$n" = "${copy_names[${owner[$k]}]}" ]; } || v=""
        k=$((k + 1))
        [ -n "$v" ] || continue
        # copy_linked only for a copy that would be chosen: it looks at each folder above
        if copy_installed "$s"; then
            if { [ -z "$inst" ] || copy_newer "$s" "$v" "$inst" "$instv"; } && ! copy_linked "$s"; then inst="$s" instv="$v"; fi
        elif [ -z "$inst" ] && { [ -z "$best" ] || copy_newer "$s" "$v" "$best" "$bestv"; } && ! copy_linked "$s"; then best="$s" bestv="$v"; fi
    done < <([ ${#all[@]} -eq 0 ] || copies_read ${all[@]+"${all[@]}"})
    if [ "$gone" -eq 1 ] && [ -f "$LOOP_STATE_DIR/copies" ]; then
        while IFS= read -r c; do [ ! -f "$c/engine.sh" ] || printf '%s\n' "$c"; done <"$LOOP_STATE_DIR/copies" >"$LOOP_STATE_DIR/copies.$$" 2>/dev/null &&
            mv "$LOOP_STATE_DIR/copies.$$" "$LOOP_STATE_DIR/copies" 2>/dev/null
        rm -f "$LOOP_STATE_DIR/copies.$$"
    fi
    [ -z "$inst" ] || best="$inst"
    printf '%s' "$best"
    [ -z "$best" ] || printf '\n'
}

# copy_recorded: 0 when the running loop recorded the copy that runs, and COPY_REC is then its scripts
# folder. Builtins and a fixed number of small files, so a hook costs the same with 1 and with 50 copies.
# The copy is the one a loop.restart names (an update: the loop hands over to it within seconds), else
# loop.code. 1 (the caller searches, loop_newest) when that says nothing sure: no live loop, so a
# later update has no one to record it; no copy recorded, or it is gone; or a copy Herdr did not install
# while an installed one is known (the installed one wins).
copy_recorded() {
    local c="" w="" l=""
    COPY_REC=""
    loop_pid_live || return 1
    { read -r c <"$LOOP_STATE_DIR/loop.code"; } 2>/dev/null
    { read -r w <"$LOOP_STATE_DIR/loop.restart"; } 2>/dev/null
    if [ -n "$w" ] && [ -f "$w/engine.sh" ] && { copy_installed "$w" || ! copy_installed "$c"; }; then c="$w"; fi
    [ -n "$c" ] && [ -f "$c/engine.sh" ] || return 1
    if ! copy_installed "$c"; then
        ! copy_linked "$c" || return 1
        while IFS= read -r l; do
            if copy_installed "$l" && [ -f "$l/engine.sh" ]; then return 1; fi
        done <"$LOOP_STATE_DIR/copies"
    fi
    COPY_REC="$c"
}

# copy_handover SCRIPT ARGS...: a hook or feeder entry script (hook.sh, await.sh, resume.sh,
# data-rules.sh, signal.sh, notify.sh, drift.sh, feeder.sh) runs the copy the loop runs, so one
# plugin version runs at a time: the copy the loop recorded (copy_recorded), and a search through the
# copies (loop_newest) only when there is no such record. Claude Code's marketplace may point at a
# repository checkout while Herdr runs its installed copy: such a script, started from another copy,
# execs SCRIPT of the copy chosen so, with the same arguments, when that copy is an installed Herdr copy
# (copy_installed), or when this copy sits in a linked worktree (a lane's checkout, as engine.sh does).
# An installed copy runs as it is (no fork: the hot path). With no other copy known (a development
# machine, a test) the copy runs as it is. HERDR_GRAPH_USE_LOCAL=1 keeps this copy (development).
# The copy that runs records its folder in hook.code (only when it changed), for the health check
# (session-monitor.sh health compares it with loop.code).
copy_handover() {
    local s="$1" t="" l="" other=0
    shift
    if [ -z "${HERDR_GRAPH_USE_LOCAL:-}" ] && ! copy_installed "$HERE"; then
        # builtins first: a copy other than this one is recorded in `copies`
        if [ -f "$LOOP_STATE_DIR/copies" ]; then
            while IFS= read -r l; do [ -z "$l" ] || [ "$l" = "$HERE" ] || { other=1; break; }; done <"$LOOP_STATE_DIR/copies"
        fi
        if [ "$other" -eq 1 ]; then
            # shellcheck disable=SC2119  # no copy to add: the known copies decide
            if copy_recorded; then t="$COPY_REC"; else t="$(loop_newest)"; fi
            if [ -n "$t" ] && [ "$t" != "$HERE" ] && [ -f "$t/$s" ] && { copy_installed "$t" || copy_linked "$HERE"; }; then
                exec bash "$t/$s" ${1+"$@"}
            fi
        fi
    fi
    copy_hook_note
    return 0
}

# copy_hook_note: record this copy's scripts folder in the state folder's hook.code, when it changed
# (a read, no write on the hot path); never creates the state folder
copy_hook_note() {
    local f="$LOOP_STATE_DIR/hook.code" l=""
    [ -d "$LOOP_STATE_DIR" ] || return 0
    { read -r l <"$f"; } 2>/dev/null
    [ "$l" = "$HERE" ] || printf '%s\n' "$HERE" >"$f" 2>/dev/null
    return 0
}

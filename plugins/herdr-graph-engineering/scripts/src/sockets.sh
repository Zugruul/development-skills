#!/usr/bin/env bash
# src/sockets.sh -- sourced by servers.sh; not run by itself. The listening sockets of this computer, read from
# the system: no packet goes to a server. A UDP server has no connection to try, so its open socket is all that
# shows that it runs.
#   Linux    /proc/net/udp, udp6, tcp, tcp6: files, no program and no right needed (about 5 ms)
#   Windows  netstat.exe -an, also from WSL, where a program can listen on Windows and not in Linux: no right
#            needed, only that WSL may start Windows programs (its default) (about 60 ms)
#   macOS    netstat -an: no right needed (lsof shows only the user's own programs)
# Bash 3.2, any awk.
# shellcheck source-path=SCRIPTDIR source=files.sh
# declare -F, not type -t: that searches the PATH for a name that is no function, and on WSL the Windows folders in it
# take 60 ms
declare -F file_system >/dev/null || . "${BASH_SOURCE[0]%/*}/files.sh"
# shellcheck source=browser.sh
declare -F browser_win_tool >/dev/null || . "${BASH_SOURCE[0]%/*}/browser.sh"
# shellcheck source=proc.sh
declare -F run_limit >/dev/null || . "${BASH_SOURCE[0]%/*}/proc.sh"

# Each reader prints one line per socket that waits for anyone: PROTO <tab> ADDRESS <tab> PORT <tab> SIDE, then
# one line for itself: side <tab> SIDE <tab> ok, or why it cannot be read. ADDRESS is 0.0.0.0 or :: for every
# address, and "another" for an IPv6 address that is neither ::, ::1 nor an IPv4 one. A socket with a partner (a
# connection, or a UDP client) is left out.

sockets_linux() {
    local d="${HERDR_GRAPH_TEST_NET:-/proc/net}" f
    local -a files=()
    # a sandbox can give a shell a network of its own: its list says nothing about this computer
    if [ -r "$d/dev" ] && ! awk 'NR > 2 && $1 !~ /^lo:/ { n = 1 } END { exit !n }' "$d/dev"; then
        printf 'side\tLinux\tthis shell has a network of its own (a sandbox)\n'
        return
    fi
    for f in udp udp6 tcp tcp6; do [ ! -r "$d/$f" ] || files+=("$d/$f"); done
    if [ ! -r "$d/udp" ] || [ ! -r "$d/tcp" ]; then printf 'side\tLinux\tno %s\n' "$d/udp and tcp"; return; fi
    awk '
        function hex(s, i, n) { n = 0; for (i = 1; i <= length(s); i++) n = n * 16 + index("0123456789ABCDEF", substr(s, i, 1)) - 1; return n }
        function v4(s) { return hex(substr(s, 7, 2)) "." hex(substr(s, 5, 2)) "." hex(substr(s, 3, 2)) "." hex(substr(s, 1, 2)) }
        FNR == 1 { f = FILENAME; sub(/.*\//, "", f); proto = substr(f, 1, 3); next }
        proto == "tcp" && $4 != "0A" { next }
        $3 !~ /:0000$/ { next }
        {
            split($2, l, ":"); a = l[1]
            if (length(a) == 8) a = v4(a)
            else if (a ~ /^0+$/) a = "::"
            else if (a == "00000000000000000000000001000000") a = "::1"
            else if (substr(a, 1, 24) == "0000000000000000FFFF0000") a = v4(substr(a, 25))
            else a = "another"
            print proto "\t" a "\t" hex(l[2]) "\tLinux"
        }' ${files[@]+"${files[@]}"} && printf 'side\tLinux\tok\n'
}

sockets_windows() {
    local exe out
    exe="$(browser_win_tool netstat.exe)" || { printf 'side\tWindows\tno netstat.exe\n'; return; }
    # the words are in the language of Windows, so only the columns count: who listens has the partner port 0 or *
    if out="$(run_limit 5 "$exe" -an </dev/null 2>/dev/null)" && out="$(printf '%s\n' "$out" | tr -d '\r' | awk '
        ($1 == "TCP" && $3 ~ /:0$/) || ($1 == "UDP" && $3 == "*:*") {
            p = $2; sub(/.*:/, "", p); a = $2; sub(/:[0-9]+$/, "", a); gsub(/[][]/, "", a)
            if (a ~ /:/ && a != "::" && a != "::1") a = "another"
            print tolower($1) "\t" a "\t" p "\tWindows"
        }')" && [ -n "$out" ]; then
        printf '%s\nside\tWindows\tok\n' "$out"
    else printf 'side\tWindows\tnetstat.exe gave no list\n'; fi
}

sockets_macos() {
    local out
    if out="$(run_limit 5 netstat -an </dev/null 2>/dev/null)" && out="$(printf '%s\n' "$out" | awk '
        ($1 ~ /^tcp/ && $6 == "LISTEN") || ($1 ~ /^udp/ && $5 == "*.*") {
            p = $4; sub(/.*\./, "", p); a = $4; sub(/\.[^.]*$/, "", a)
            if (p !~ /^[0-9]+$/) next
            if (a == "*") a = ($1 ~ /4$/) ? "0.0.0.0" : "::"
            else if (a ~ /:/ && a != "::1") a = "another"
            print substr($1, 1, 3) "\t" a "\t" p "\tmacOS"
        }')" && [ -n "$out" ]; then
        printf '%s\nside\tmacOS\tok\n' "$out"
    else printf 'side\tmacOS\tnetstat gave no list\n'; fi
}

# socket_states: standard input holds addresses, a JSON list of {how, url, host, proto, port}; it prints their
# results, one JSON object a line. Windows beside WSL is read only when Linux does not have each one.
# The caller has SERVERS_JQ and CLOCK.
socket_states() {
    local due sys table out
    due="$(cat)" sys="$(file_system)"
    case "$sys" in macos) table="$(sockets_macos)" ;; windows) table="$(sockets_windows)" ;; *) table="$(sockets_linux)" ;; esac
    out="$(socket_eval "$due" "$table")"
    if [ "$sys" = wsl ] && ! jq -es 'all(.state == "up")' >/dev/null <<<"$out"; then
        out="$(socket_eval "$due" "$table"$'\n'"$(sockets_windows)")"
    fi
    printf '%s\n' "$out"
}
# shellcheck disable=SC2016  # jq variables
socket_eval() { # addresses, table
    { printf '%s\n' "$1"; printf '%s\n' "$2" | jq -Rsc 'split("\n") | map(select(. != "") | split("\t"))'; } |
        jq -c --argjson now "$CLOCK" "$SERVERS_JQ"' . as $due | input as $table | $due[] | {how, url, at: ($now | todateiso8601)} + socket_means($table)'
}

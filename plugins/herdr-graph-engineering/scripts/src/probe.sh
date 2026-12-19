#!/usr/bin/env bash
# shellcheck shell=bash
# src/probe.sh -- the read-only guard, the secret mask, the watchdog and the parse and test steps of
# a monitor probe (monitor.sh probe, guard, allow, mask). Sourced after src/common.sh.
#
# The guard (probe_guard) checks a command before it runs. It never runs it.
#   1. Shell shape: one line; no ; & && || > < ` $ \ ( ) { } * ? [ ] ~ # ! outside single quotes; no $ `
#      or \ inside double quotes; a pipe only into read filters (jq grep egrep fgrep head tail wc sort
#      cut uniq tr, awk without system, getline, | or print >).
#   2. Known tools: only read verbs pass (kubectl, aws, gh, curl, wget, docker, git, and the plain
#      read tools), named alone (a path is never the tool its name copies), with options that never
#      write a file, run a helper or read a config; never a secret file by name, --opt=value,
#      revision path or link; never a git read whose config names a helper git would run (an
#      external diff, a text conversion, a filter, an fsmonitor hook, gpg; for ls-remote also ssh,
#      credential and askpass helpers). A write verb of a known tool, a command runner (sh, env, sudo, xargs,
#      ...) and a writing tool (rm, mv, tee, kill, ...) are REFUSED. No approval lets them pass.
#   3. Any other command: NEEDS APPROVAL, until the user approves that exact command once (monitor.sh
#      allow: a monitor_allow rule in the repository settings file).
# Verdicts: ALLOWED (exit 0), REFUSED (6), NEEDS APPROVAL (7); PROBE_WHY says why.
# shellcheck disable=SC2016

# the plugin's scripts folder (this file sits in scripts/src)
PROBE_SCRIPTS="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)"
PROBE_FILTERS=" jq grep egrep fgrep head tail wc sort cut uniq tr awk "
# commands that run other commands, write, or change state: never a probe, never approved
PROBE_NEVER=" sh bash zsh dash ksh fish csh tcsh env sudo su doas xargs eval exec source . nohup timeout gtimeout watch nice ionice command builtin time
 python python2 python3 node nodejs deno bun perl ruby php lua ssh scp sftp rsync ftp nc ncat telnet socat
 rm rmdir mv cp dd tee ln mkdir touch truncate install shred chmod chown chgrp kill pkill killall
 mkfs mount umount reboot shutdown halt poweroff systemctl service launchctl crontab at batch
 npm npx yarn pnpm pip pip3 make cmake vi vim nano emacs ed patch open xdg-open "
PROBE_READ_TOOLS=" ps df free uptime cat head tail grep egrep fgrep jq wc sort cut uniq ls stat du tr awk nproc whoami uname id date "

# probe_split CMD: PROBE_SEGS (one string per pipe segment, its words separated by \037), else
# PROBE_WHY and status 1. Quote-aware; any shell expansion outside single quotes is refused.
probe_split() {
    local s="$1" i n c q="" w="" have=0 seg=""
    PROBE_SEGS=() PROBE_WHY=""
    case "$s" in *$'\n'* | *$'\r'*) PROBE_WHY="one line only: no newline"; return 1 ;; esac
    if printf '%s' "$s" | tr -d '\t' | LC_ALL=C grep -q '[[:cntrl:]]'; then PROBE_WHY="one line only: no newline or control character"; return 1; fi
    n=${#s}
    for ((i = 0; i < n; i++)); do
        c="${s:i:1}"
        if [ "$q" = "'" ]; then
            if [ "$c" = "'" ]; then q=""; else w="$w$c"; fi
            continue
        fi
        if [ "$q" = '"' ]; then
            case "$c" in
                '"') q="" ;;
                '$' | '`' | "\\") PROBE_WHY="no \$, backtick or backslash inside double quotes (use single quotes)"; return 1 ;;
                *) w="$w$c" ;;
            esac
            continue
        fi
        case "$c" in
            "'") q="'"; have=1 ;;
            '"') q='"'; have=1 ;;
            ' ' | $'\t') if [ "$have" -eq 1 ]; then seg="$seg$w"$'\037'; w=""; have=0; fi ;;
            '|')
                [ "${s:i+1:1}" != '|' ] || { PROBE_WHY="no ||: one command, piped only into read filters"; return 1; }
                if [ "$have" -eq 1 ]; then seg="$seg$w"$'\037'; w=""; have=0; fi
                [ -n "$seg" ] || { PROBE_WHY="an empty pipe segment"; return 1; }
                PROBE_SEGS+=("$seg"); seg="" ;;
            ';') PROBE_WHY="no ;: one command, piped only into read filters"; return 1 ;;
            '&') PROBE_WHY="no & or &&: one command, never in the background"; return 1 ;;
            '>' | '<') PROBE_WHY="no redirection: a probe writes no file and reads files by name"; return 1 ;;
            '`') PROBE_WHY="no backticks: no command substitution"; return 1 ;;
            '$') PROBE_WHY="no \$: no variables, no \$(...); write the value itself"; return 1 ;;
            "\\") PROBE_WHY="no backslash outside quotes"; return 1 ;;
            '(' | ')') PROBE_WHY="no ( or ) outside quotes: no subshell"; return 1 ;;
            '{' | '}') PROBE_WHY="no { or } outside quotes: no brace expansion"; return 1 ;;
            '*' | '?' | '[' | ']' | '~') PROBE_WHY="no glob or ~ outside quotes: name each file"; return 1 ;;
            '#' | '!') PROBE_WHY="no # or ! outside quotes"; return 1 ;;
            *) w="$w$c"; have=1 ;;
        esac
    done
    [ -z "$q" ] || { PROBE_WHY="an unclosed quote"; return 1; }
    if [ "$have" -eq 1 ]; then seg="$seg$w"$'\037'; fi
    [ -n "$seg" ] || { PROBE_WHY="an empty command"; return 1; }
    PROBE_SEGS+=("$seg")
}

# probe_pos VALUE-FLAGS WORD...: the positional words, one per line; a flag named in VALUE-FLAGS
# takes the next word as its value
probe_pos() {
    local vf=" $1 " w skip=0
    shift
    for w in "$@"; do
        if [ "$skip" -eq 1 ]; then skip=0; continue; fi
        case "$w" in
            --*=*) ;;
            -?*) case "$vf" in *" $w "*) skip=1 ;; esac ;;
            *) printf '%s\n' "$w" ;;
        esac
    done
}

probe_secret_path() { # path -> 0 when it looks like a secret or credential file
    case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
        .env | .env.* | */.env | */.env.* | *id_rsa* | *id_ed25519* | *id_ecdsa* | *.pem | *.key | *.p12 | *.pfx | *.jks | *credentials* \
            | *.netrc | */.aws/* | .aws/* | */.ssh/* | .ssh/* | */.kube/config | *kubeconfig* | *.gnupg* | */.docker/config.json | */shadow | *secret*) return 0 ;;
    esac
    return 1
}

# probe_resolve PATH: the path with its folders and links resolved (a link to a link too, 20 at most)
probe_resolve() {
    local p="$1" d b t n=0
    while :; do
        d="$(dirname -- "$p")" b="$(basename -- "$p")"
        d="$(cd -- "$d" 2>/dev/null && pwd -P)" || { printf '%s' "$1"; return; }
        p="$d/$b"
        if [ -L "$p" ] && [ "$n" -lt 20 ]; then
            t="$(readlink -- "$p")"
            case "$t" in /*) p="$t" ;; *) p="$d/$t" ;; esac
            n=$((n + 1))
        else break; fi
    done
    printf '%s' "$p"
}

# probe_secret_word WORD: 0 when the word names a secret file: the word, the value of --opt=value, the
# path of a revision path (HEAD:.env), or the file a link resolves to
probe_secret_word() {
    local w="$1"
    case "$w" in
        --*=*) w="${w#*=}" ;;
        -*) return 1 ;;
    esac
    [ -n "$w" ] || return 1
    probe_secret_path "$w" && return 0
    case "$w" in *:*) probe_secret_path "${w#*:}" && return 0 ;; esac
    if [ -e "$w" ] || [ -L "$w" ]; then probe_secret_path "$(probe_resolve "$w")" && return 0; fi
    return 1
}

# the names the guard knows: a path to one of them is never that tool
PROBE_KNOWN=" kubectl aws gh curl wget docker git herdr "

# probe_words_verdict SEGMENT-INDEX WORD...: sets PROBE_V (ok|refuse|approve) and PROBE_WHY
probe_words_verdict() {
    local idx="$1" cmd base w p1 p2 m i l needs=""
    shift
    PROBE_V=ok PROBE_WHY=""
    cmd="$1" base="${1##*/}"
    case "$cmd" in *=*) PROBE_V=refuse PROBE_WHY="no environment assignment before the command"; return ;; esac
    # the one bash command that passes: this plugin's own read-only host health report, the
    # session monitor's cmd target (session-monitor.sh health [--repo DIR]), from this folder only
    if [ "$idx" -eq 0 ] && [ "$cmd" = bash ] && [ "${3:-}" = health ] && { [ $# -eq 3 ] || { [ $# -eq 5 ] && [ "$4" = --repo ]; }; } \
        && [ "$(probe_resolve "${2:-}")" = "$(probe_resolve "$PROBE_SCRIPTS/session-monitor.sh")" ]; then
        return
    fi
    case "$PROBE_NEVER" in *" $base "*) PROBE_V=refuse PROBE_WHY="$base runs other commands or changes state"; return ;; esac
    # a path runs whatever file is there: it is never the known tool its name copies
    case "$cmd" in */*)
        case "$PROBE_KNOWN$PROBE_FILTERS$PROBE_READ_TOOLS" in
            *" $base "*) PROBE_V=refuse PROBE_WHY="$cmd is a path, not the tool $base: write the name alone"; return ;;
        esac ;;
    esac
    if [ "$idx" -gt 0 ]; then
        case "$PROBE_FILTERS" in *" $base "*) ;; *) PROBE_V=refuse PROBE_WHY="a pipe goes only into read filters (jq, grep, head, tail, wc, sort, cut, uniq, tr, awk), not $base"; return ;; esac
    fi
    shift
    case "$base" in
        kubectl)
            p1="$(probe_pos "-n --namespace --context --cluster --kubeconfig -o --output -l --selector -c --container --user -s --server --tail --since --since-time --field-selector --sort-by --template -f --filename --as --request-timeout -L --label-columns --limit-bytes --type" "$@" | sed -n 1p)"
            p2="$(probe_pos "-n --namespace --context --cluster --kubeconfig -o --output -l --selector -c --container --user -s --server --tail --since --since-time --field-selector --sort-by --template -f --filename --as --request-timeout -L --label-columns --limit-bytes --type" "$@" | sed -n 2p)"
            for w in "$@"; do
                case "$w" in
                    --raw) [ "$p1" != config ] || { PROBE_V=refuse PROBE_WHY="kubectl config view --raw prints credentials"; return; } ;;
                    --kubeconfig | --kubeconfig=*) needs="kubectl --kubeconfig: a config file can run credential helpers" ;;
                esac
            done
            case "$p1" in
                get | describe)
                    case "$p1:$(printf '%s' "$p2" | tr '[:upper:]' '[:lower:]')" in get:*secret*) PROBE_V=refuse PROBE_WHY="kubectl get secret prints secret values" ;; esac ;;
                logs | top | explain | version | api-resources | api-versions | events) ;;
                cluster-info) [ -z "$p2" ] || { PROBE_V=refuse PROBE_WHY="kubectl cluster-info $p2 is no read verb (dump writes files)"; } ;;
                rollout) case "$p2" in status | history) ;; *) PROBE_V=refuse PROBE_WHY="kubectl rollout $p2 is no read verb (only status, history)" ;; esac ;;
                auth) case "$p2" in can-i | whoami) ;; *) PROBE_V=refuse PROBE_WHY="kubectl auth $p2 is no read verb" ;; esac ;;
                config) case "$p2" in view | get-contexts | current-context | get-clusters) ;; *) PROBE_V=refuse PROBE_WHY="kubectl config $p2 changes the config" ;; esac ;;
                *) PROBE_V=refuse PROBE_WHY="kubectl ${p1:-?} is no read verb (get, describe, logs, top, rollout status, ...)" ;;
            esac ;;
        aws)
            local pos=() skip=0
            for w in "$@"; do
                if [ "$skip" -eq 1 ]; then skip=0; continue; fi
                case "$w" in
                    --with-decryption) PROBE_V=refuse PROBE_WHY="aws --with-decryption prints secret values"; return ;;
                    --*=* | --debug | --no-paginate | --no-verify-ssl | --no-sign-request | --no-cli-pager | --cli-auto-prompt | --no-cli-auto-prompt) ;;
                    --*) skip=1 ;;
                    -*) ;;
                    *) pos+=("$w") ;;
                esac
            done
            p1="${pos[0]:-}" p2="${pos[1]:-}"
            # an operation that writes its answer takes the output file as a third positional word
            [ "${#pos[@]}" -le 2 ] || { [ "$p1 $p2" = "s3 ls" ] && [ "${#pos[@]}" -le 3 ]; } || { PROBE_V=refuse PROBE_WHY="aws $p1 $p2 ${pos[2]}: a word after the operation is an output file"; return; }
            case "$(printf '%s' "$p2" | tr '[:upper:]' '[:lower:]')" in
                *secret* | *password* | *token* | *credential* | *login* | *decrypt* | get-object* | get-export | get-sdk | get-job-output | get-media | get-clip)
                    PROBE_V=refuse PROBE_WHY="aws $p1 $p2 prints secrets or writes a file" ;;
                describe-* | list-* | get-* | help) ;;
                ls) [ "$p1" = s3 ] || { PROBE_V=refuse PROBE_WHY="aws $p1 $p2 is no read verb"; } ;;
                filter-log-events | tail) [ "$p1" = logs ] || { PROBE_V=refuse PROBE_WHY="aws $p1 $p2 is no read verb"; } ;;
                *) PROBE_V=refuse PROBE_WHY="aws ${p1:-?} ${p2:-?} is no read verb (describe*, list*, get*)" ;;
            esac ;;
        gh)
            for w in "$@"; do case "$w" in -w | --web) PROBE_V=refuse PROBE_WHY="gh --web opens a browser"; return ;; esac; done
            p1="$(probe_pos "-R --repo --hostname" "$@" | sed -n 1p)"
            p2="$(probe_pos "-R --repo --hostname" "$@" | sed -n 2p)"
            # any other first word may be an extension: a program of its own
            case "$p1" in
                pr | issue | run | workflow | release | repo | label | cache | search | api | auth | status | org | project | ruleset | gist | variable | secret) ;;
                *) PROBE_V=refuse PROBE_WHY="gh ${p1:-?} is no known gh command (an extension runs a program of its own)"; return ;;
            esac
            case "$p1" in
                api)
                    [ "$p2" != graphql ] || { PROBE_V=refuse PROBE_WHY="gh api graphql sends a POST"; return; }
                    l=""
                    for w in "$@"; do
                        if [ "$l" = m ]; then m="$(printf '%s' "$w" | tr '[:lower:]' '[:upper:]')"; l=""; case "$m" in GET | HEAD) ;; *) PROBE_V=refuse PROBE_WHY="gh api with method $m: GET or HEAD only"; return ;; esac; continue; fi
                        case "$w" in
                            -X | --method) l=m ;;
                            -X* | --method=*) m="${w#-X}"; m="${m#--method=}"; m="$(printf '%s' "$m" | tr '[:lower:]' '[:upper:]')"
                                case "$m" in GET | HEAD) ;; *) PROBE_V=refuse PROBE_WHY="gh api with method $m: GET or HEAD only"; return ;; esac ;;
                            -f | -F | --field | --raw-field | --input | -f* | -F* | --field=* | --raw-field=* | --input=*) PROBE_V=refuse PROBE_WHY="gh api with fields or input sends a request body (POST)"; return ;;
                        esac
                    done ;;
                auth)
                    [ "$p2" = status ] || { PROBE_V=refuse PROBE_WHY="gh auth $p2: only gh auth status"; return; }
                    for w in "$@"; do case "$w" in -t | --show-token) PROBE_V=refuse PROBE_WHY="gh auth status $w prints the token"; return ;; esac; done ;;
                search) ;;
                *) case "$p2" in view | list | status | checks | diff | watch) ;; *) PROBE_V=refuse PROBE_WHY="gh ${p1:-?} ${p2:-?} is no read verb (view, list, status, checks, diff)" ;; esac ;;
            esac ;;
        curl)
            # an allow list of options: any other may send a body, write a file, read a config or a
            # file, or reach a socket; every URL is http(s)
            l=""
            for w in "$@"; do
                if [ -n "$l" ]; then
                    probe_curl_value "$l" "$w" || return
                    l=""; continue
                fi
                case "$w" in
                    --silent | --show-error | --fail | --fail-with-body | --location | --head | --include | --verbose | --insecure \
                        | --compressed | --get | --no-buffer | --no-progress-meter | --globoff | --http1.1 | --http2 | --ipv4 | --ipv6) ;;
                    --request | --header | --user-agent | --max-time | --connect-timeout | --retry | --retry-delay | --retry-max-time \
                        | --write-out | --output | --referer | --url) l="$w" ;;
                    --*) PROBE_V=refuse PROBE_WHY="curl $w is not on the read-only option list"; return ;;
                    -?*)
                        for ((i = 1; i < ${#w}; i++)); do
                            case "${w:i:1}" in
                                s | S | f | L | I | i | v | k | G | 4 | 6 | N | g) ;;
                                X | H | A | m | w | o | e)
                                    if [ -n "${w:i+1}" ]; then probe_curl_value "-${w:i:1}" "${w:i+1}" || return
                                    else l="-${w:i:1}"; fi
                                    break ;;
                                *) PROBE_V=refuse PROBE_WHY="curl -${w:i:1} is not on the read-only option list"; return ;;
                            esac
                        done ;;
                    *) probe_curl_value --url "$w" || return ;;
                esac
            done ;;
        wget)
            # an allow list of options: any other may run a wgetrc command (-e), read a config,
            # write a log or files, or send a body; the page goes to stdout (-O -) or nowhere (--spider)
            local stdout=0
            l=""
            for w in "$@"; do
                if [ "$l" = o ]; then [ "$w" = - ] || { PROBE_V=refuse PROBE_WHY="wget -O $w writes a file: only -O -"; return; }; stdout=1 l=""; continue; fi
                if [ "$l" = v ]; then l=""; continue; fi
                case "$w" in
                    --spider | --output-document=- | -O- | -qO- | -nvO-) stdout=1 ;;
                    -O | -qO | -nvO | --output-document) l=o ;;
                    -q | --quiet | -nv | --no-verbose | -S | --server-response | --no-check-certificate | --https-only | -4 | -6 \
                        | --inet4-only | --inet6-only | --no-cache | --no-cookies | --no-proxy) ;;
                    -T | -t | -U | --header | --user-agent | --timeout | --tries | --max-redirect) l=v ;;
                    --timeout=* | --tries=* | --header=* | --user-agent=* | --max-redirect=* | --connect-timeout=* | --read-timeout=* \
                        | --dns-timeout=* | -T[0-9]* | -t[0-9]*) ;;
                    -*) PROBE_V=refuse PROBE_WHY="wget $w is not on the read-only option list"; return ;;
                    http://* | https://*) ;;
                    *) PROBE_V=refuse PROBE_WHY="wget $w: only http(s) URLs"; return ;;
                esac
            done
            [ "$stdout" -eq 1 ] || { PROBE_V=refuse PROBE_WHY="wget writes a file unless -O - (or --spider)"; } ;;
        docker)
            p1="$(probe_pos "-H --host --context -c --config -l --log-level" "$@" | sed -n 1p)"
            p2="$(probe_pos "-H --host --context -c --config -l --log-level" "$@" | sed -n 2p)"
            case "$p1" in
                ps | inspect | logs | images | stats | top | port | history | version | info) ;;
                container | image | network | volume | compose)
                    case "$p2" in ls | list | ps | inspect | logs | top | port | stats | history | images | config) ;; *) PROBE_V=refuse PROBE_WHY="docker $p1 $p2 is no read verb" ;; esac ;;
                *) PROBE_V=refuse PROBE_WHY="docker ${p1:-?} is no read verb (ps, inspect, logs, ...)" ;;
            esac ;;
        git)
            for w in "$@"; do
                case "$w" in
                    -c | -c* | --config-env* | --output | --output=* | --exec-path*) PROBE_V=refuse PROBE_WHY="git $w sets config, runs from another path or writes a file"; return ;;
                    --ext-diff | --textconv | --filters | --upload-pack | --upload-pack=* | --exec | --exec=* | --open-files-in-pager* | --receive-pack*)
                        PROBE_V=refuse PROBE_WHY="git $w runs a helper program"; return ;;
                    *::*) PROBE_V=refuse PROBE_WHY="git $w: a transport:: address runs a remote helper"; return ;;
                    --show-signature | --format=*%G* | --pretty=*%G*) PROBE_V=refuse PROBE_WHY="git $w runs gpg to check signatures"; return ;;
                esac
            done
            p1="$(probe_pos "-C --git-dir --work-tree --namespace" "$@" | sed -n 1p)"
            case "$p1" in
                log | show | status | diff | rev-parse | describe | ls-files | cat-file | blame | shortlog) ;;
                ls-remote) for w in "$@"; do case "$w" in -u) PROBE_V=refuse PROBE_WHY="git ls-remote -u runs a helper program"; return ;; esac; done ;;
                *) PROBE_V=refuse PROBE_WHY="git ${p1:-?} is no read verb (log, show, status, diff, rev-parse, ...)" ;;
            esac
            [ "$PROBE_V" != ok ] || probe_git_config "$p1" "$@" ;;
        herdr)
            # only herdr's read verbs, and each needs the user's approval (a pane read shows what
            # another pane holds); any other verb runs, types into or changes a pane, an agent or a
            # workspace. A selector reaches another server. The graph panel has its own kind: panel:
            for w in "$@"; do case "$w" in --session | --session=* | --remote | --remote=* | --machine | --machine=*)
                PROBE_V=refuse PROBE_WHY="herdr $w reaches another server"; return ;; esac; done
            p1="$(probe_pos "" "$@" | sed -n 1p)"
            p2="$(probe_pos "" "$@" | sed -n 2p)"
            case "$p1 $p2" in
                "pane read" | "pane list" | "pane get" | "agent list" | "agent get" | "workspace list" | "tab list")
                    PROBE_V=approve PROBE_WHY="herdr $p1 $p2 reads another pane (for the graph panel use the read kind panel:, one approval for every pane id)"; return ;;
                *) PROBE_V=refuse PROBE_WHY="herdr ${p1:-?} ${p2:-?} is no read verb (pane read, pane list, agent list, ...)"; return ;;
            esac ;;
        sort)
            for w in "$@"; do case "$w" in -o | -o* | --output* | --compress-program*) PROBE_V=refuse PROBE_WHY="sort $w writes a file or runs a program"; return ;; esac; done ;;
        uniq)
            [ "$(probe_pos "-f -s -w --skip-fields --skip-chars --check-chars" "$@" | wc -l | tr -d ' ')" -le 1 ] || { PROBE_V=refuse PROBE_WHY="uniq with two files writes the second"; } ;;
        date)
            for w in "$@"; do case "$w" in -s | --set*) PROBE_V=refuse PROBE_WHY="date -s sets the clock"; return ;; esac; done ;;
        grep | egrep | fgrep)
            # a recursive grep reads files the probe never named (.env, keys)
            l=""
            for w in "$@"; do
                if [ "$l" = d ]; then [ "$w" != recurse ] || { PROBE_V=refuse PROBE_WHY="grep -d recurse reads files it was not given"; return; }; l=""; continue; fi
                case "$w" in
                    --recursive | --dereference-recursive | --directories=recurse | -d) [ "$w" = -d ] && { l=d; continue; }
                        PROBE_V=refuse PROBE_WHY="grep $w reads files it was not given: name each file"; return ;;
                    --*) ;;
                    -?*)
                        for ((i = 1; i < ${#w}; i++)); do
                            case "${w:i:1}" in
                                r | R) PROBE_V=refuse PROBE_WHY="grep -${w:i:1} reads files it was not given: name each file"; return ;;
                                d) [ "${w:i+1}" != recurse ] || { PROBE_V=refuse PROBE_WHY="grep -d recurse reads files it was not given"; return; }; [ -n "${w:i+1}" ] || l=d; break ;;
                                e | f | m | A | B | C | D) break ;;
                            esac
                        done ;;
                esac
            done ;;
        awk)
            # options: only -F and -v; -f loads a program file, -l a library, -o -p -d write files
            l=""
            for w in "$@"; do
                if [ "$l" = v ]; then l=""; continue; fi
                case "$w" in
                    -F | -v) l=v ;;
                    -F?* | -v?* | --field-separator=* | --assign=*) ;;
                    --) ;;
                    -?*) PROBE_V=refuse PROBE_WHY="awk $w is not on the read-only option list (-F, -v)"; return ;;
                esac
                if printf '%s' "$w" | grep -Eq 'system|getline|\||print[^;}]*>|@load|@include'; then PROBE_V=refuse PROBE_WHY="awk without system, getline, pipes, print > or @load"; return; fi
            done ;;
        *)
            case "$PROBE_READ_TOOLS" in
                *" $base "*) ;;
                *) PROBE_V=approve PROBE_WHY="$base is no known read tool"; return ;;
            esac ;;
    esac
    [ "$PROBE_V" = ok ] || return
    # a read tool and git never open a secret or credential file: by name, by revision path or by link
    case "$PROBE_READ_TOOLS git " in
        *" $base "*)
            for w in "$@"; do
                ! probe_secret_word "$w" || { PROBE_V=refuse PROBE_WHY="$w looks like a secret or credential file"; return; }
            done
            # git opens a relative path from its -C folder: check each word from there too
            if [ "$base" = git ] && m="$(probe_git_cwd "$@")" && [ "$m" != "$(pwd -P)" ]; then
                for w in "$@"; do
                    ! (cd -- "$m" && probe_secret_word "$w") || { PROBE_V=refuse PROBE_WHY="$w looks like a secret or credential file"; return; }
                done
            fi ;;
    esac
    [ -z "$needs" ] || { PROBE_V=approve PROBE_WHY="$needs"; }
}

# git runs a helper program that its config names, with no option on the command line: an external
# diff (diff.external, diff.<driver>.command), a text conversion, a clean or smudge filter, an
# fsmonitor hook, gpg; a transport (ls-remote) also its ssh command, credential and askpass helpers.
PROBE_GIT_HELPERS='^(diff\.external|diff\..+\.(command|textconv)|filter\..+\.(clean|smudge|process)|core\.fsmonitor|log\.showsignature|pretty\..+)$'
PROBE_GIT_TRANSPORT='^(core\.(sshcommand|askpass|gitproxy)|credential\.(.+\.)?helper|remote\..+\.uploadpack|protocol\.(.+\.)?allow)$'

# probe_git_cwd GIT-ARG...: prints the folder git works in after its -C options, in their order: a
# relative -C is resolved from the -C before it, an empty -C changes nothing. Fails when one is not
# there (git then stops before it reads anything).
probe_git_cwd() {
    (
        CDPATH=
        while [ $# -gt 0 ]; do
            case "$1" in
                -C)
                    [ $# -ge 2 ] || exit 1
                    case "$2" in
                        '') ;;
                        /*) cd -P -- "$2" 2>/dev/null || exit 1 ;;
                        *) cd -P -- "./$2" 2>/dev/null || exit 1 ;;
                    esac
                    shift 2 ;;
                --git-dir | --work-tree | --namespace) shift 2 || exit 1 ;;
                -*) shift ;;
                *) break ;;
            esac
        done
        pwd -P
    )
}

# probe_git_config VERB GIT-ARG...: PROBE_V refuse when the config git would read for this command
# names a helper that verb can run. git config gets the same -C, --git-dir and --work-tree options in
# the same order, so it resolves them as the command would; a config it cannot read refuses.
# git config only reads the config; it runs nothing.
probe_git_config() {
    local verb="$1" g=() w k v re="$PROBE_GIT_HELPERS" out rc
    shift
    while [ $# -gt 0 ]; do
        case "$1" in
            -C | --git-dir | --work-tree) g+=("$1" "${2:-}"); shift 2 || break ;;
            --git-dir=* | --work-tree=* | --bare) g+=("$1"); shift ;;
            --namespace) shift 2 || break ;;
            -*) shift ;;
            *) break ;;
        esac
    done
    [ "$verb" != ls-remote ] || re="$re|$PROBE_GIT_TRANSPORT"
    # a -C folder that is not there: git stops there, and no helper runs. A --git-dir or --work-tree
    # that is not there is no such stop: git config still reads the global config, and must.
    probe_git_cwd ${g[@]+"${g[@]}"} >/dev/null || return 0
    # one "key value" line per entry; a value with a newline only adds lines that refuse
    out="$(git ${g[@]+"${g[@]}"} config --includes --get-regexp "$re" 2>/dev/null)"; rc=$?
    case "$rc" in
        0) ;;
        1) return 0 ;;
        *) PROBE_V=refuse PROBE_WHY="git: its config cannot be read here (exit $rc), so its helpers are unknown"; return ;;
    esac
    while IFS= read -r w; do
        [ -n "$w" ] || continue
        k="${w%% *}" v=""
        [ "$k" = "$w" ] || v="${w#* }"
        case "$k" in
            core.fsmonitor | log.showsignature)
                case "$(printf '%s' "$v" | tr '[:upper:]' '[:lower:]')" in false | no | off | 0 | '') continue ;; esac ;;
            pretty.*) case "$v" in *%G*) ;; *) continue ;; esac ;;
        esac
        PROBE_V=refuse PROBE_WHY="git $verb: the config sets $k, a helper program git would run"
        return
    done <<<"$out"
}

# probe_curl_value OPTION VALUE: 0 when the value of a curl option is a read; else PROBE_V refuse
probe_curl_value() {
    local m
    case "$1" in
        -X | --request)
            m="$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')"
            case "$m" in GET | HEAD) return 0 ;; esac
            PROBE_V=refuse PROBE_WHY="curl with method $m: GET or HEAD only" ;;
        -o | --output)
            [ "$2" != /dev/null ] || return 0
            PROBE_V=refuse PROBE_WHY="curl -o $2 writes a file: only -o /dev/null" ;;
        -w | --write-out)
            case "$2" in @* | *%output*) PROBE_V=refuse PROBE_WHY="curl -w $2 reads or writes a file" ;; *) return 0 ;; esac ;;
        -H | --header)
            case "$2" in @*) PROBE_V=refuse PROBE_WHY="curl -H $2 reads a file" ;; *) return 0 ;; esac ;;
        --url)
            case "$2" in http://* | https://*) return 0 ;; esac
            PROBE_V=refuse PROBE_WHY="curl $2: only http(s) URLs" ;;
        *) return 0 ;;
    esac
    return 1
}

# probe_allow_rules REPO: the approved commands (monitor_allow in the repository settings file), one per line
probe_allow_rules() {
    local top f
    top="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" || return 0
    f="$top/.herdr-graph/settings.yaml"
    [ -f "$f" ] || return 0
    yq -r '.monitor_allow // [] | .[] | tostring' "$f" 2>/dev/null
}

# The read kind panel: reads the graph panel's screen. Herdr gives the panel a new pane id at every
# restart (an update, /reload-plugins, a toggle), so the pane is found at read time and one approval
# ("panel:" in monitor_allow) holds for every pane id. Only the graph panel: its title, no agent in
# it, and its folder this plugin's folder.
PROBE_PANEL_ID="herdr-graph-engineering.graph"
PROBE_PANEL_TITLE="herdr-graph-panel"

# probe_panel_kind ARG: 0 when ARG names the graph panel (empty, or its plugin id); else PROBE_WHY
probe_panel_kind() {
    case "$1" in "" | "$PROBE_PANEL_ID") return 0 ;; esac
    PROBE_WHY="panel: $1: only the graph panel ($PROBE_PANEL_ID) can be read"
    return 1
}

# probe_revealed: 0 while any reveal file of the panel (${XDG_STATE_HOME}/herdr-graph/data-reveal/*.json,
# {until: epoch ms}) is in force: the panel shows a protected stream in clear text, so no probe reads
# its screen. A file that does not parse is taken as in force (fail closed).
probe_revealed() {
    local f now u
    now=$(( $(date +%s) * 1000 ))
    for f in "${XDG_STATE_HOME:-$HOME/.local/state}"/herdr-graph/data-reveal/*.json; do
        [ -f "$f" ] || continue
        u="$(jq -r '.until // 0 | floor' "$f" 2>/dev/null)" || return 0
        case "$u" in '' | *[!0-9]*) return 0 ;; esac
        [ "$u" -le "$now" ] || return 0
    done
    return 1
}

# probe_panel_approved REPO: 0 when a monitor_allow rule approves panel: ("panel:" or "panel: <the
# plugin id>"). An older rule "herdr pane read <pane id>", approved for the graph panel, counts too.
probe_panel_approved() {
    local rule re='^herdr pane read [A-Za-z0-9:_.-]+$'
    while IFS= read -r rule; do
        case "$rule" in "panel:" | "panel: $PROBE_PANEL_ID" | "panel:$PROBE_PANEL_ID") return 0 ;; esac
        [[ ! "$rule" =~ $re ]] || return 0
    done < <(probe_allow_rules "$1")
    return 1
}

# probe_panel_pane: stdin a herdr pane list answer; prints the graph panel's pane id, else nothing
probe_panel_pane() {
    jq -r --arg t "$PROBE_PANEL_TITLE" '[(.result.panes // [])[]?
        | select((.terminal_title_stripped // .terminal_title // "") == $t and (.agent // "") == ""
            and ((.cwd // "") | test("/herdr-graph-engineering/?$")))
        | .pane_id // empty] | .[0] // empty' 2>/dev/null
}

# probe_panel_rows PANE: stdin a herdr pane list answer; prints PANE's viewport rows (herdr: scroll.viewport_rows;
# an older answer: viewport_rows), else 200. Never more: the rows past the viewport are scrollback
# (old frame tops) and would join the screen file. A bare
# herdr pane read returns only the last part of a tall pane, so the probe reads --lines this many.
probe_panel_rows() {
    local n
    n="$(jq -r --arg p "$1" '[(.result.panes // [])[]? | select(.pane_id == $p) | .scroll.viewport_rows? // .viewport_rows // empty] | .[0] // empty' 2>/dev/null)"
    case "$n" in "" | *[!0-9]* | 0) n=200 ;; esac
    printf '%s' "$n"
}

# probe_reach READ: the data rules (data-rules.sh check --reach): while they are missing or unconfirmed, a
# read of an outside system (mcp:, http: or page: of an outside host, a cmd: of a built-in vendor's
# command or host, or of an outside URL) is refused. Prints the REACH line; exit 0 allowed, 6 refused.
probe_reach() {
    bash "$PROBE_SCRIPTS/data-rules.sh" check --reach "$1" 2>&1 | head -1 | probe_mask
    return "${PIPESTATUS[0]}"
}

# probe_mark READ KEY LANE REPO: the data rules, phase 5 (data-rules.sh check --match). A read that reaches
# a marked vendor or source (its host, MCP server or command, or its declared.probes entry KEY) marks
# the monitor lane LANE before it runs (lane.sh mark, add only). PROBE_TAGS: the tags ("" for no mark).
# Exit 6 with PROBE_MARK_WHY (masked) when the read may not run: UNDECLARED PROBE, or a mark that the
# session's profile (HERDR_GRAPH_PROFILE) may not handle (PROTECTED READ). PROBE_NO_PROFILE=1 (a feeder,
# bash with no model) marks and skips the profile check. Call it in the shell itself, never in $(...).
# shellcheck disable=SC2034  # PROBE_TAGS and PROBE_MARK_WHY are read by the caller
probe_mark() {
    local r="$1" key="$2" lane="$3" repo="$4" a ap="" out tags names
    PROBE_TAGS="" PROBE_MARK_WHY=""
    case "$r" in cmd:*)
        a="$(printf '%s' "${r#*:}" | sed 's/^[[:space:]]*//')"
        probe_guard_raw "$a" "$repo" 2>/dev/null | grep -q '^ALLOWED (approved)' && ap=--approved ;;
    esac
    out="$(bash "$PROBE_SCRIPTS/data-rules.sh" check --match "$r" --key "$key" $ap 2>&1 | head -1)" || { PROBE_MARK_WHY="$(printf '%s\n' "$out" | probe_mask)"; return 6; }
    case "$out" in MATCH\ *) ;; *) return 0 ;; esac
    tags="$(cut -d' ' -f2 <<<"$out")" names="$(cut -d' ' -f3 <<<"$out")"
    PROBE_TAGS="$tags"
    if [ -n "$lane" ]; then
        bash "$PROBE_SCRIPTS/lane.sh" mark --repo "$repo" --lane "$lane" --tags "$tags" --from "monitor read ${key#*/}: $names" >/dev/null 2>&1 ||
            { PROBE_MARK_WHY="$(printf 'PROTECTED READ %s: the lane %s could not be marked %s; the read does not run' "$r" "$lane" "$tags" | probe_mask)"; return 6; }
    fi
    [ "${PROBE_NO_PROFILE:-0}" = 1 ] && return 0
    if [ -z "${HERDR_GRAPH_PROFILE:-}" ]; then out="no profile is set for this session (HERDR_GRAPH_PROFILE)"; false
    else out="$(bash "$PROBE_SCRIPTS/data-rules.sh" check --profile "$HERDR_GRAPH_PROFILE" --tags "$tags" 2>&1 | head -1)"; fi || {
        PROBE_MARK_WHY="$(printf 'PROTECTED READ %s: it reaches %s (%s), and this session (profile %s) may not handle it: %s. An agent on an allowed profile reads it.' \
            "$r" "$names" "$tags" "${HERDR_GRAPH_PROFILE:-none}" "$out" | probe_mask)"
        return 6
    }
    return 0
}

# probe_scrub: stdin through the placeholders of the data rules (data-rules.sh scrub)
probe_scrub() { bash "$PROBE_SCRIPTS/data-rules.sh" scrub; }

# probe_guard CMD REPO [no-approvals]: the verdict, printed with secrets masked; exit 0 ALLOWED, 6 REFUSED,
# 7 NEEDS APPROVAL
probe_guard() {
    local out rc
    out="$(probe_guard_raw "$@")"; rc=$?
    printf '%s\n' "$out" | probe_mask
    return "$rc"
}

# probe_guard_raw: the verdict of probe_guard, unmasked
probe_guard_raw() {
    local c="$1" r="$2" i seg words approve="" rule
    if ! probe_split "$c"; then printf 'REFUSED %s: %s\n' "$c" "$PROBE_WHY"; return 6; fi
    for ((i = 0; i < ${#PROBE_SEGS[@]}; i++)); do
        seg="${PROBE_SEGS[$i]}"
        words=()
        while IFS= read -r -d $'\037' w; do words+=("$w"); done <<<"$seg"
        [ "${#words[@]}" -gt 0 ] || { printf 'REFUSED %s: an empty pipe segment\n' "$c"; return 6; }
        probe_words_verdict "$i" ${words[@]+"${words[@]}"}
        case "$PROBE_V" in
            refuse) printf 'REFUSED %s: %s\n' "$c" "$PROBE_WHY"; return 6 ;;
            approve) approve="$PROBE_WHY" ;;
        esac
    done
    if [ -n "$approve" ]; then
        if [ -z "${3:-}" ]; then
            while IFS= read -r rule; do
                [ "$rule" != "$c" ] || { printf 'ALLOWED (approved) %s\n' "$c"; return 0; }
            done < <(probe_allow_rules "$r")
        fi
        PROBE_WHY="$approve"
        printf 'NEEDS APPROVAL %s: %s; the user approves this exact command once (monitor.sh allow)\n' "$c" "$approve"
        return 7
    fi
    printf 'ALLOWED %s\n' "$c"
}

# MCP tools: a read verb in the tool's name and no write verb; any other needs approval ("mcp: <tool>"
# as a monitor_allow rule)
probe_mcp_verdict() { # tool -> PROBE_V, PROBE_WHY
    local t
    t="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
    PROBE_V=ok PROBE_WHY=""
    if printf '%s' "$t" | grep -Eq '(^|[._-])(create|update|delete|remove|write|put|post|send|set|add|patch|move|upload|merge|approve|run|exec|execute|close|reopen|edit|insert|drop|cancel|trigger|dispatch|comment|reply|publish|push|deploy|restart|scale|kill)([._-]|$)'; then
        PROBE_V=refuse PROBE_WHY="mcp tool $1 changes something: read-only tools only"
    elif ! printf '%s' "$t" | grep -Eq '(^|[._-])(get|list|read|search|query|describe|view|fetch|find|show|status|count|whoami|lookup|inspect|logs)([._-]|$)'; then
        PROBE_V=approve PROBE_WHY="mcp tool $1 is not on the read-only list"
    fi
}

# probe_limited SECONDS OUTFILE CMD...: the command, its output in OUTFILE, stopped with its children
# at the limit (exit 124). A bash watchdog: macOS has no timeout(1).
probe_limited() {
    local lim="$1" out="$2" pid w rc mark
    shift 2
    mark="$out.timeout"
    rm -f "$mark"
    "$@" >"$out" 2>&1 </dev/null &
    pid=$!
    # the mark is written before the kill, so the caller woken by the kill always sees it
    ( sleep "$lim" & s=$!; trap 'kill "$s" 2>/dev/null; exit 0' TERM; wait "$s"
      : >"$mark"; pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null ) &
    w=$!
    wait "$pid"; rc=$?
    kill -TERM "$w" 2>/dev/null; wait "$w" 2>/dev/null
    if [ -e "$mark" ]; then
        pkill -KILL -P "$pid" 2>/dev/null
        rm -f "$mark"
        return 124
    fi
    return "$rc"
}

# cmd_failed CMD CODE...: why the read failed, from the exit code of each pipe segment; empty when
# it did not. grep's 1 is no match and ping's 1 (ping.exe too) is no reply: values, not failures; 2 or
# higher stays a failure. 141 before the last segment is a filter that
# stopped reading (head).
cmd_failed() {
    local c="$1" i n base
    shift
    probe_split "$c" || { printf 'exit %s' "${!#}"; return; }
    n=$#
    for ((i = 0; i < n; i++)); do
        base="${PROBE_SEGS[$i]%%$'\037'*}" base="${base##*/}"
        case "$1" in
            0) ;;
            1) case "$base" in grep | egrep | fgrep | ping | ping.exe) ;; *) printf 'exit 1 from %s' "$base"; return ;; esac ;;
            141) [ "$i" -lt $((n - 1)) ] || { printf 'exit 141 from %s' "$base"; return; } ;;
            *) printf 'exit %s from %s' "$1" "$base"; return ;;
        esac
        shift
    done
}

# probe_run_cmd SECONDS OUTFILE CMD: one guarded command line (probe_guard said ALLOWED), its output in
# OUTFILE, stopped at the limit. The exit code of each pipe segment is written after the command, to
# a side file. git runs no helper of the environment (external diff, ssh, askpass, pager) and writes
# no index. Sets PROBE_RC (the last segment's code, 124 at the limit) and PROBE_FAILED (cmd_failed's
# reason, empty when the read did not fail). monitor.sh probe and feeder.sh share it.
# shellcheck disable=SC2034  # PROBE_RC and PROBE_FAILED are read by monitor.sh and feeder.sh
probe_run_cmd() {
    local lim="$1" out="$2" arg="$3" rc codes=()
    PROBE_FAILED=""
    probe_limited "$lim" "$out" env -u GIT_EXTERNAL_DIFF -u GIT_SSH -u GIT_SSH_COMMAND -u GIT_ASKPASS -u SSH_ASKPASS \
        -u GIT_PROXY_COMMAND -u GIT_EDITOR GIT_PAGER=cat PAGER=cat GIT_OPTIONAL_LOCKS=0 GIT_TERMINAL_PROMPT=0 bash -c "$arg"'
printf "%s" "${PIPESTATUS[*]}" >"$1"' probe "$out.rc"; rc=$?
    if [ "$rc" -ne 124 ] && [ -s "$out.rc" ]; then
        read -r -a codes <"$out.rc"
        rc="${codes[${#codes[@]}-1]}"
        PROBE_FAILED="$(cmd_failed "$arg" ${codes[@]+"${codes[@]}"})"
    fi
    rm -f "$out.rc"
    PROBE_RC="$rc"
}

# probe_mask: stdin to stdout with secrets masked: values of secret-named environment variables,
# private keys, Authorization and cookie headers, bearer tokens, known token shapes, key=value
# secrets and passwords in URLs
PROBE_MASK_JQ='
    reduce $vals[] as $v (.; split($v) | join("***"))
    | gsub("-----BEGIN [A-Z ]*PRIVATE KEY-----[\\s\\S]*?-----END [A-Z ]*PRIVATE KEY-----"; "***PRIVATE KEY***")
    | gsub("(?<h>(proxy-)?authorization|x-api-key|x-auth-token|cookie|set-cookie)(?<s>[ \\t]*:[ \\t]*)[^\\r\\n]*"; "\(.h)\(.s)***"; "i")
    | gsub("(?<b>bearer|basic)[ \\t]+[A-Za-z0-9._~+/=-]{8,}"; "\(.b) ***"; "i")
    | gsub("gh[pousr]_[A-Za-z0-9]{16,}|github_pat_[A-Za-z0-9_]{16,}|sk-[A-Za-z0-9_-]{16,}|xox[abprs]-[A-Za-z0-9-]{8,}|(AKIA|ASIA)[0-9A-Z]{16}|eyJ[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}"; "***")
    | gsub("(?<k>password|passwd|pwd|secret|token|api[_-]?key|access[_-]?key|secret[_-]?key|client[_-]?secret)(?<s>[\"'"'"']?[ \\t]*[=:][ \\t]*[\"'"'"']?)[^\\s\"'"'"',}&*]+"; "\(.k)\(.s)***"; "i")
    | gsub("(?<p>[a-z][a-z0-9+.-]*://[^/\\s:@]+:)[^@\\s/]+@"; "\(.p)***@"; "i")'
probe_mask() {
    local vals
    vals="$(env | jq -Rn '[inputs | capture("^(?<k>[A-Za-z_][A-Za-z0-9_]*)=(?<v>.*)$")?
        | select((.k | test("TOKEN|SECRET|PASSW|API_?KEY|ACCESS_?KEY|PRIVATE|CREDENTIAL|AUTH"; "i")) and (.v | length) >= 6) | .v]' 2>/dev/null)" || vals='[]'
    [ -n "$vals" ] || vals='[]'
    jq -Rjs --argjson vals "$vals" "$PROBE_MASK_JQ"
}

# probe_num_cmp A OP B: a numeric comparison (decimals too); status 2 when A or B is no number
probe_num_cmp() {
    case "$1" in '' | *[!0-9.-]*) return 2 ;; esac
    case "$3" in '' | *[!0-9.-]*) return 2 ;; esac
    awk -v a="$1" -v b="$3" -v op="$2" 'BEGIN {
        if (op == "<") r = (a + 0 < b + 0); else if (op == ">") r = (a + 0 > b + 0)
        else if (op == "<=") r = (a + 0 <= b + 0); else if (op == ">=") r = (a + 0 >= b + 0)
        else if (op == "==") r = (a + 0 == b + 0); else if (op == "!=") r = (a + 0 != b + 0); else exit 2
        exit !r }'
}

# probe_test TEST VALUE COUNT: 0 the test holds, 1 it does not, 2 a test that cannot be read
probe_test() {
    local t="$1" v="$2" cnt="$3" op arg
    case "$t" in
        exists) [ -n "$v" ] ;;
        "contains "*) arg="${t#contains }"; case "$v" in *"$arg"*) return 0 ;; esac; return 1 ;;
        "matches "*) arg="${t#matches }"; [[ "$v" =~ $arg ]] ;;
        "count "*)
            arg="${t#count }" op="${arg%% *}" arg="${arg#* }"
            probe_num_cmp "$cnt" "$op" "$arg" ;;
        "== "* | "!= "*)
            op="${t%% *}" arg="${t#* }"
            if [ "$op" = "==" ]; then [ "$v" = "$arg" ]; else [ "$v" != "$arg" ]; fi ;;
        "< "* | "> "* | "<= "* | ">= "*)
            op="${t%% *}" arg="${t#* }"
            probe_num_cmp "$v" "$op" "$arg" ;;
        *) return 2 ;;
    esac
}

# The read kind graph: reads the engine's own health (src/health.sh), a fixed read with no path and
# no command of the probe's: only "graph: health". probe_graph_kind ARG: 0 for it, else 1 with PROBE_WHY.
probe_graph_kind() {
    [ "$1" = health ] && return 0
    PROBE_WHY="graph: $1: the read kind graph: has one read, graph: health"
    return 1
}

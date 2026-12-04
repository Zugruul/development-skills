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
#      read tools); a write verb of a known tool, a command runner (sh, env, sudo, xargs, ...) and a
#      writing tool (rm, mv, tee, kill, ...) are REFUSED. No approval lets them pass.
#   3. Any other command: NEEDS APPROVAL, until the user approves that exact command once (monitor.sh
#      allow: a monitor_allow rule in the repository settings file).
# Verdicts: ALLOWED (exit 0), REFUSED (6), NEEDS APPROVAL (7); PROBE_WHY says why.
# shellcheck disable=SC2016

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

# probe_words_verdict SEGMENT-INDEX WORD...: sets PROBE_V (ok|refuse|approve) and PROBE_WHY
probe_words_verdict() {
    local idx="$1" cmd base w p1 p2 m i l
    shift
    PROBE_V=ok PROBE_WHY=""
    cmd="$1" base="${1##*/}"
    case "$cmd" in *=*) PROBE_V=refuse PROBE_WHY="no environment assignment before the command"; return ;; esac
    case "$PROBE_NEVER" in *" $base "*) PROBE_V=refuse PROBE_WHY="$base runs other commands or changes state"; return ;; esac
    if [ "$idx" -gt 0 ]; then
        case "$PROBE_FILTERS" in *" $base "*) ;; *) PROBE_V=refuse PROBE_WHY="a pipe goes only into read filters (jq, grep, head, tail, wc, sort, cut, uniq, tr, awk), not $base"; return ;; esac
    fi
    shift
    case "$base" in
        kubectl)
            p1="$(probe_pos "-n --namespace --context --cluster --kubeconfig -o --output -l --selector -c --container --user -s --server --tail --since --since-time --field-selector --sort-by --template -f --filename --as --request-timeout -L --label-columns --limit-bytes --type" "$@" | sed -n 1p)"
            p2="$(probe_pos "-n --namespace --context --cluster --kubeconfig -o --output -l --selector -c --container --user -s --server --tail --since --since-time --field-selector --sort-by --template -f --filename --as --request-timeout -L --label-columns --limit-bytes --type" "$@" | sed -n 2p)"
            case "$p1" in
                get | describe)
                    case "$p1:$p2" in get:secret | get:secrets | get:secret/* | get:secrets/*) PROBE_V=refuse PROBE_WHY="kubectl get secret prints secret values" ;; esac ;;
                logs | top | explain | version | api-resources | api-versions | cluster-info | events) ;;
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
            case "$(printf '%s' "$p2" | tr '[:upper:]' '[:lower:]')" in
                *secret* | *password* | *token* | *credential* | *login* | *decrypt* | get-object) PROBE_V=refuse PROBE_WHY="aws $p1 $p2 prints secrets or writes a file" ;;
                describe-* | list-* | get-* | help) ;;
                ls) [ "$p1" = s3 ] || { PROBE_V=refuse PROBE_WHY="aws $p1 $p2 is no read verb"; } ;;
                filter-log-events | tail) [ "$p1" = logs ] || { PROBE_V=refuse PROBE_WHY="aws $p1 $p2 is no read verb"; } ;;
                *) PROBE_V=refuse PROBE_WHY="aws ${p1:-?} ${p2:-?} is no read verb (describe*, list*, get*)" ;;
            esac ;;
        gh)
            for w in "$@"; do case "$w" in -w | --web) PROBE_V=refuse PROBE_WHY="gh --web opens a browser"; return ;; esac; done
            p1="$(probe_pos "-R --repo --hostname" "$@" | sed -n 1p)"
            p2="$(probe_pos "-R --repo --hostname" "$@" | sed -n 2p)"
            case "$p1" in
                api)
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
                auth) [ "$p2" = status ] || { PROBE_V=refuse PROBE_WHY="gh auth $p2: only gh auth status"; } ;;
                search) ;;
                *) case "$p2" in view | list | status | checks | diff | watch) ;; *) PROBE_V=refuse PROBE_WHY="gh ${p1:-?} ${p2:-?} is no read verb (view, list, status, checks, diff)" ;; esac ;;
            esac ;;
        curl)
            l=""
            for w in "$@"; do
                if [ "$l" = m ]; then m="$(printf '%s' "$w" | tr '[:lower:]' '[:upper:]')"; l=""; case "$m" in GET | HEAD) ;; *) PROBE_V=refuse PROBE_WHY="curl with method $m: GET or HEAD only"; return ;; esac; continue; fi
                case "$w" in
                    -X | --request) l=m ;;
                    --request=*) m="$(printf '%s' "${w#--request=}" | tr '[:lower:]' '[:upper:]')"; case "$m" in GET | HEAD) ;; *) PROBE_V=refuse PROBE_WHY="curl with method $m: GET or HEAD only"; return ;; esac ;;
                    --data* | --form* | --upload-file* | --json* | --output* | --remote-name* | --config* | --cookie-jar* | --dump-header* | --create-dirs | --trace* | --libcurl* | --stderr* | --hsts* | --alt-svc* | --etag-save*)
                        PROBE_V=refuse PROBE_WHY="curl $w sends a body or writes a file"; return ;;
                    --*) ;;
                    -*)
                        for ((i = 1; i < ${#w}; i++)); do
                            case "${w:i:1}" in
                                X) m="${w:i+1}"; if [ -z "$m" ]; then l=m; else m="$(printf '%s' "$m" | tr '[:lower:]' '[:upper:]')"; case "$m" in GET | HEAD) ;; *) PROBE_V=refuse PROBE_WHY="curl with method $m: GET or HEAD only"; return ;; esac; fi; break ;;
                                o | O | d | F | T | K | c | D) PROBE_V=refuse PROBE_WHY="curl -${w:i:1} sends a body or writes a file"; return ;;
                            esac
                        done ;;
                esac
            done ;;
        wget)
            local stdout=0
            l=""
            for w in "$@"; do
                if [ "$l" = o ]; then [ "$w" != - ] || stdout=1; l=""; continue; fi
                case "$w" in
                    --spider | --output-document=- | -O- | -qO- | -q0- | -nvO-) stdout=1 ;;
                    -O | -qO | --output-document) l=o ;;
                    --post* | --body* | --method=* | --method | -o | --output-file* | -a | --append-output* | -r | --recursive | -m | --mirror | -P | --directory-prefix* | -i | --input-file* | -x | -N)
                        PROBE_V=refuse PROBE_WHY="wget $w sends a body or writes files"; return ;;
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
            for w in "$@"; do case "$w" in -c | -c* | --config-env* | --output | --output=*) PROBE_V=refuse PROBE_WHY="git $w sets config or writes a file"; return ;; esac; done
            p1="$(probe_pos "-C --git-dir --work-tree --namespace" "$@" | sed -n 1p)"
            case "$p1" in
                log | show | status | diff | rev-parse | describe | ls-files | ls-remote | cat-file | blame | shortlog) ;;
                *) PROBE_V=refuse PROBE_WHY="git ${p1:-?} is no read verb (log, show, status, diff, rev-parse, ...)" ;;
            esac ;;
        sort)
            for w in "$@"; do case "$w" in -o | -o* | --output*) PROBE_V=refuse PROBE_WHY="sort -o writes a file"; return ;; esac; done ;;
        uniq)
            [ "$(probe_pos "-f -s -w --skip-fields --skip-chars --check-chars" "$@" | wc -l | tr -d ' ')" -le 1 ] || { PROBE_V=refuse PROBE_WHY="uniq with two files writes the second"; } ;;
        date)
            for w in "$@"; do case "$w" in -s | --set*) PROBE_V=refuse PROBE_WHY="date -s sets the clock"; return ;; esac; done ;;
        awk)
            for w in "$@"; do
                if printf '%s' "$w" | grep -Eq 'system|getline|\||print[^;}]*>'; then PROBE_V=refuse PROBE_WHY="awk without system, getline, pipes or print >"; return; fi
            done ;;
        *)
            case "$PROBE_READ_TOOLS" in
                *" $base "*) ;;
                *) PROBE_V=approve PROBE_WHY="$base is no known read tool"; return ;;
            esac ;;
    esac
    [ "$PROBE_V" = ok ] || return
    # a read tool never opens a secret or credential file
    case "$PROBE_READ_TOOLS" in
        *" $base "*)
            for w in "$@"; do
                case "$w" in -*) continue ;; esac
                ! probe_secret_path "$w" || { PROBE_V=refuse PROBE_WHY="$w looks like a secret or credential file"; return; }
            done ;;
    esac
}

# probe_allow_rules REPO: the approved commands (monitor_allow in the repository settings file), one per line
probe_allow_rules() {
    local top f
    top="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" || return 0
    f="$top/.herdr-graph/settings.yaml"
    [ -f "$f" ] || return 0
    yq -r '.monitor_allow // [] | .[] | tostring' "$f" 2>/dev/null
}

# probe_guard CMD REPO [no-approvals]: the verdict, printed; exit 0 ALLOWED, 6 REFUSED, 7 NEEDS APPROVAL
probe_guard() {
    local c="$1" r="$2" i seg words approve="" rule
    if ! probe_split "$c"; then printf 'REFUSED %s: %s\n' "$c" "$PROBE_WHY"; return 6; fi
    for ((i = 0; i < ${#PROBE_SEGS[@]}; i++)); do
        seg="${PROBE_SEGS[$i]}"
        words=()
        while IFS= read -r -d $'\037' w; do words+=("$w"); done <<<"$seg"
        [ "${#words[@]}" -gt 0 ] || { printf 'REFUSED %s: an empty pipe segment\n' "$c"; return 6; }
        probe_words_verdict "$i" "${words[@]}"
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

#!/usr/bin/env bash
# src/servers.sh -- sourced by servers.sh; not run by itself. The rules of the servers of the graph panel
# (SERVERS) as jq programs: who is the same server, how a registration merges, and the state shown.
# The panel has the state rules too (panel/src/model/servers.ts). jq 1.6, bash 3.2.
# jq programs are single-quoted on purpose: $names in them are jq variables.
# shellcheck disable=SC2016,SC2034

servers_dir() { printf '%s/herdr-graph\n' "${XDG_STATE_HOME:-$HOME/.local/state}"; }

# clean(N): one line with no control, zero-width or direction character, at most N characters.
# refuse(CODE; TEXT): stops the program; the script exits with CODE and prints TEXT.
SERVERS_JQ='
    def refuse($code; $text): error({code: $code, text: $text});
    def plain: gsub("[[:cntrl:]\u0080-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]+"; " ") | gsub("^ +| +$"; "");
    def clean($n): plain | if length > $n then .[0:$n - 1] + "…" else . end;
    def str($what): if . == null then "" elif type == "string" then . else refuse(2; "\($what) must be text") end;
    def name: "\(.type) - \(.id)";
    def hex: explode | map(if . >= 97 then . - 87 elif . >= 65 then . - 55 else . - 48 end) | .[0] * 16 + .[1];
    # %xx of the printable ASCII characters only
    def decoded: [match("%([2-7][0-9A-Fa-f])|%?[^%]*"; "g") | if .captures[0].string != null then ([.captures[0].string | hex] | implode) else .string end] | join("");
    def url_host: (capture("^https?://(?<h>\\[[^\\]]*\\]|[^/:?#]+)"; "i").h // "") | ascii_downcase;
    # the port of a URL, a number: as written, else that of its scheme
    def url_port: ((capture("^https?://(\\[[^\\]]*\\]|[^/:?#]+):(?<p>[0-9]+)"; "i").p) // (if test("^https:"; "i") then "443" else "80" end)) | tonumber;
    # a host (url_host) that the check may ask with no word of the user
    def loopback: test("^(localhost|127(\\.[0-9]{1,3}){3}|\\[::1\\])$");
    # a host (url_host) that is this computer or a private address (panel/src/model/servers.ts LOCAL_HOST)
    def local_host: test("^(([^.]+\\.)*localhost|0\\.0\\.0\\.0|(127|10)(\\.[0-9]{1,3}){3}|(192\\.168|169\\.254|172\\.(1[6-9]|2[0-9]|3[01]))(\\.[0-9]{1,3}){2}|\\[(::1?|(f[cd][0-9a-f]{2}|fe[89ab][0-9a-f]):[0-9a-f:.]*)\\])$");
    # the names of the keys in the query or the fragment that carry a credential
    def secret_keys: (sub("^[^?#]*"; "")) as $q | [$q, ($q | decoded), ($q | decoded | decoded)] | map(split("[?&;#]"; null)[] | select(contains("=")) | sub("=.*"; ""; "s"))
        | map(select(test("^(code|key|sig|signature|auth|jwt|token|secret|password|session)$|[_-](key|sig|signature|jwt|token|secret|password)$|^x-(amz|goog)-"; "i"))) | unique;
    # the control characters first: ^ and $ also match at a line break in the text
    def url_ok($what):
        if test("[[:cntrl:]]") then refuse(2; "\($what): a URL has no line break or other control character")
        elif test("^https?://"; "i") | not then refuse(2; "\($what): only an http or https URL")
        elif length > 2000 then refuse(2; "\($what): a URL has at most 2000 characters")
        elif test("^https?://[^/?#]*@"; "i") then refuse(2; "SECRET: \($what): a URL with a user or password in it is never stored")
        elif test("^https?://([A-Za-z0-9._-]+|\\[[0-9A-Fa-f:.]+\\])(:[0-9]{1,5})?([/?#][-A-Za-z0-9._~:/?#\\[\\]@!$&\u0027()*+,;=%]*)?$"; "i") | not then refuse(2; "\($what): not a URL (write other characters as %xx)")
        else (secret_keys) as $k | if $k == [] then . else refuse(2; "SECRET: \($what): the URL has the key \"\($k[0] | clean(40))\", which can carry a credential; it is never stored") end end;
    # a port of a server that is not a web page: [LABEL=][HOST:]PORT/udp or /tcp, or the same as an object
    def port_ok($what):
        (if type == "object" then . else refuse(2; "\($what): each port is an object") end)
        | (if .spec == null then . else ((.spec | plain | capture("^((?<label>[^=]*)=)?((?<host>\\[[^\\]]*\\]|[^][:/=]+):)?(?<port>[0-9]+)/(?<proto>[A-Za-z]+)$"))
            // refuse(2; "\($what): write a port with its protocol: 4000/udp, game=4000/udp or game=127.0.0.1:4000/tcp")) + {check} end)
        | {label: ((.label | str("\($what): label") | clean(40)) | if . == "" then "port" else . end),
            host: ((.host | str("\($what): host") | plain | ascii_downcase) | if . == "" or . == "0.0.0.0" then "127.0.0.1" else . end),
            port: (.port | if type == "string" and test("^[0-9]{1,5}$") then tonumber else . end),
            proto: (.proto | str("\($what): protocol") | ascii_downcase), check: (.check == true)}
        | if .proto != "udp" and .proto != "tcp" then refuse(2; "\($what): the protocol of a port is udp or tcp (4000/udp)")
          elif (.port | type != "number" or . < 1 or . > 65535 or . != floor) then refuse(2; "\($what): a port is a number from 1 to 65535")
          elif (.host | test("^([a-z0-9._-]{1,253}|\\[[0-9a-f:.]+\\])$") | not) then refuse(2; "\($what): not a host name or address")
          else . end;
    def until_ok: if . == "" then .
        elif test("^\\+[0-9]{1,5}[mhd]$") then (capture("(?<n>[0-9]+)(?<u>.)")) as $t | ($now + ($t.n | tonumber) * ({m: 60, h: 3600, d: 86400}[$t.u])) | floor | todateiso8601
        else (try (fromdateiso8601 | todateiso8601) catch refuse(2; "--until is a UTC time (2026-01-31T18:00:00Z) or a time from now (+90m, +8h, +2d)")) end;

    # a change as given (the options of add, or one entry of apply) in its stored form; $n names it in a message
    def normal:
        if type != "object" then refuse(2; "each server is a JSON object") else . end
        | {type: (.type | str("type") | clean(20)), id: (.id | str("id") | clean(80))} as $k
        | if $k.type == "" or $k.id == "" then refuse(2; "each server needs a type and an id") else . end
        | ($k | name) as $n
        | . as $in
        | $k
        + (["repo", "worktree"] | map(select($in[.] != null) as $f | {($f): ($in[$f] | str("\($n): \($f)") | plain)}) | add // {})
        + (["project", "lane", "version"] | map(select($in[.] != null) as $f | {($f): ($in[$f] | str("\($n): \($f)") | clean(80))}) | add // {})
        + (if $in.until != null then {until: ($in.until | str("\($n): until") | until_ok)} else {} end)
        + (if $in.check_label != null then {check_label: ($in.check_label | str("check") | clean(40))} else {} end)
        + {links: [($in.links // []) | if type == "array" then .[] else refuse(2; "\($n): links must be a list") end
              | if type != "object" then refuse(2; "\($n): each link is an object") else . end
              | {label: ((.label | str("\($n): label") | clean(40)) | if . == "" then "app" else . end), check: (.check == true)} as $l
              | $l + {url: (.url | str("\($n): url") | url_ok("\($n): link \($l.label)"))}]}
        + (($in.ports // []) as $p | if ($p | type) != "array" then refuse(2; "\($n): ports must be a list") elif $p == [] then {} else {ports: ($p | map(port_ok("\($n): port")))} end)
        + (if $in.pid != null then {pid: $in.pid, pid_ident: ($in.pid_ident // "")} else {} end)
        + {items: [($in.items // []) | if type == "array" then .[] else refuse(2; "\($n): items must be a list") end
              | if type != "object" then refuse(2; "\($n): each item is an object") else . end
              | {text: (.text | str("\($n): item") | clean(200))} + (if .cannot != null then {cannot: (.cannot | str("\($n): cannot") | clean(200))} else {} end)
              | if .text == "" then refuse(2; "\($n): an item needs a text") else . end]}
        | if (.links | map(.label) | length != (unique | length)) then refuse(2; "\($n): two links have the same label; write LABEL=URL") else . end
        | if (.ports // [] | map(.label) | length != (unique | length)) then refuse(2; "\($n): two ports have the same label; write LABEL=PORT/udp") else . end
        | if ([.links[], (.ports // [])[] | select(.check)] | length) > 1 then refuse(2; "\($n): only one link or port can have the check") else . end;

    # each text of a change as given, one line each: SERVER <tab> FIELD <tab> TEXT (servers.sh looks for secrets in it)
    def texts: (try normal_name catch "a server") as $n
        | def line($f): select(type == "string") | plain | gsub("\t"; " ") | select(. != "") | "\($n)\t\($f)\t\(.)";
        (.type | line("type")), (.id | line("id")), (.project | line("project")), (.lane | line("lane")), (.version | line("version")),
        (.repo | line("repo")), (.worktree | line("worktree")), (.check_label | line("label")),
        (.links | arrays | .[] | objects | .label | line("label")),
        (.links | arrays | .[] | objects | (.url | line("url")), (.url | strings | decoded | line("url"))),
        (.ports | arrays | .[] | objects | (.label | line("label")), (.host | line("host")), (.spec | line("port"))),
        (.items | arrays | to_entries[] | .key as $i | .value | objects | (.text | line("text of item \($i + 1)")), (.cannot | line("reason of item \($i + 1)")));

    def base: sub("/+$"; "") | sub(".*/"; "");
    def where: "\(name)  project \(if .project == "" then "-" else .project end)  repo \(if .repo == "" then "-" else .repo end)";
    def two($list): refuse(6; "TWO SERVERS: \($list[0] | name) names more than one; add --repo or --project\n" + ($list | map("  " + where) | join("\n")));
    # the place of the server that a registration means, or null (a new one). A local server is known by its
    # repository, each other type by its project. An entry where that field is empty is taken and filled
    def place($c; $repo; $project):
        (if $c.type == "local" then {f: "repo", v: $repo} else {f: "project", v: $project} end) as $by
        | [.servers | to_entries[] | select(.value.type == $c.type and .value.id == $c.id)] as $same
        | ([$same[] | select(.value[$by.f] == $by.v)][0]) as $exact
        | if $exact != null then $exact.key
          elif $repo == "" and $project == "" then
              if ($same | length) > 1 then two([$same[].value]) else $same[0].key end
          elif $by.v == "" then [$same[] | select(.value.project == $project)] | if length == 1 then .[0].key else null end
          else [$same[] | select(.value[$by.f] == "" and (.value.project == "" or .value.project == $project))] | if length == 1 then .[0].key else null end end;
    def new_entry($c): {type: $c.type, id: $c.id, project: "", repo: "", worktree: "", lane: "", version: "", until: "", next_item: 1, links: [], items: []};
    # the check belongs to one link or one port; a label that both have means the link
    def no_check: .links |= map(del(.check)) | if .ports then .ports |= map(del(.check)) else . end;
    def set_check($label): no_check
        | if any(.links[]; .label == $label) then .links |= map(if .label == $label then .check = true else . end)
          else .ports |= map(if .label == $label then .check = true else . end) end;
    def merge_port($p): ([(.ports // [])[].label] | index($p.label)) as $i
        | ($p | del(.check)) as $new
        | (if $p.check then no_check else . end)
        | if $i == null then .ports += [$new] else .ports[$i] += $new end
        | if $p.check then .ports |= map(if .label == $p.label then .check = true else . end) else . end;
    def merge_link($l): ([.links[].label] | index($l.label)) as $i
        | (if $i == null then .links += [{label: $l.label, url: $l.url}] else .links[$i].url = $l.url end)
        | if $l.check then set_check($l.label) else . end;
    def with_reason($t): if $t.cannot == null then . elif $t.cannot == "" then del(.cannot) else .cannot = $t.cannot | del(.tick) end;
    def merge_item($t): ([.items[].text] | index($t.text)) as $i
        | if $i == null then .items += [{id: .next_item, text: $t.text} | with_reason($t)] | .next_item += 1
          else .items[$i] |= with_reason($t) end;
    def local_links: [.links[] | select(.url | url_host | local_host)];
    # the ports of the links of this computer or of a private address, each one time
    def local_ports: reduce (local_links[] | .url | url_port | select(. >= 1 and . <= 65535)) as $p ([]; if index([$p]) then . else . + [$p] end);
    # each port as it is shown: ":4300" of a link, ":4000 udp" of a server that is not a web page
    def port_texts: (if .type == "local" then local_ports | map(":\(.)") else [] end) as $l
        | reduce ((.ports // [])[] | ":\(.port)" as $t | select(.proto != "tcp" or ($l | index([$t])) == null) | ":\(.port) \(.proto)") as $p ($l; if index([$p]) then . else . + [$p] end);
    def has_port($proto; $port): any((.ports // [])[]; .proto == $proto and .port == $port) or ($proto == "tcp" and (local_ports | index([$port])) != null);
    def all_hosts: [(.links[].url | url_host), (.ports // [])[].host];
    def all_local: all_hosts | . != [] and all(local_host);
    # ephemeral with links of this computer only is refused; an entry that was so before keeps its type
    def right_type($old): if (.type | ascii_downcase) == "ephemeral" and all_local and ($old | all_local | not) then
            refuse(2; "NOT STORED: \(name): each link or port is on this computer or on a private address, and ephemeral is only for an environment that is made for a short time and then goes away. For a server on this computer use --type local"
                + (if all_hosts | all(loopback) then "" else "; for a lasting environment use its name (production, preview, staging, development)" end))
        else . end;
    def type_warning: if .type == "local" and (all_hosts | . != [] and (any(local_host) | not)) then
            "WARNING \(name): local is for a server on this computer, and each link or port is on another host. Use the name of the environment (production, preview, staging, development), or ephemeral for one that is made for a short time"
        else empty end;
    # one registration into the document: {doc, said}, said is a list. $cwd: the repository and worktree of the current folder
    def register($c; $cwd):
        ($c.repo // $cwd.repo) as $repo
        | ($c.project // ($repo | base)) as $project
        | . as $doc | place($c; $repo; $project) as $at
        | (if $at == null then new_entry($c) else .servers[$at] end) as $old
        | ($old
            | (if ($c.repo // "") != "" or .repo == "" then .repo = $repo else . end)
            | (if $c.project != null and ($c.project != "" or $c.type == "local") then .project = $c.project elif .project == "" then .project = $project else . end)
            | (if $c.worktree != null then .worktree = $c.worktree
               elif .worktree == "" and .type == "local" and .repo != "" and .repo == $cwd.repo then .worktree = $cwd.worktree else . end)
            | (if $c.lane == null and .lane == "" and .type == "local" and .repo != "" and .repo == $cwd.repo then .lane = ($cwd.lane // "") else . end)
            # registered again after its end, or with a new process: it started now, so a result for an earlier start counts no more
            | (.until != "" and (.type == "local" or $c.pid != null) and (.until | fromdateiso8601) <= $now) as $again
            | (if $again then .until = "" else . end)
            | (if $again or $c.pid != null and [$c.pid, $c.pid_ident] != [.pid, .pid_ident] then .started = ($now | floor | todateiso8601) else . end)
            | (if $c.pid != null then .pid = $c.pid | .pid_ident = $c.pid_ident else . end)
            | reduce ("lane", "version", "until") as $f (.; if $c[$f] != null then .[$f] = $c[$f] else . end)
            | reduce $c.links[] as $l (.; merge_link($l))
            | reduce ($c.ports // [])[] as $p (.; merge_port($p))
            | reduce $c.items[] as $t (.; merge_item($t))
            | if $c.check_label == null then .
              elif any(.links[], (.ports // [])[]; .label == $c.check_label) then set_check($c.check_label)
              else refuse(6; "NO LINK: \(name) has no link or port \($c.check_label)") end
            | right_type($old)) as $new
        | (if $at == null then {doc: ($doc | .servers += [$new]), said: "ADDED \($new | name)"}
          elif $new == $old then {doc: $doc, said: "UNCHANGED \($new | name)"}
          else {doc: ($doc | .servers[$at] = $new), said: "UPDATED \($new | name)"} end)
        | .said = [.said, ($new | type_warning)];
    # the place of the server that each other command means: by type and id, then --repo and --project as given,
    # then the current repository
    def find($c; $cwd):
        [.servers | to_entries[] | select(.value.type == $c.type and .value.id == $c.id)
            | select(($c.repo == null or .value.repo == $c.repo) and ($c.project == null or .value.project == $c.project))] as $all
        | if ($all | length) == 0 then refuse(6; "NO SERVER: \($c | name) (servers.sh list shows each one)")
          elif ($all | length) == 1 then $all[0].key
          else [$all[] | select($cwd.repo != "" and .value.repo == $cwd.repo)] | if length == 1 then .[0].key else two([$all[].value]) end end;
    def item_at($n): ([.items[].id] | index($n)) as $i | if $i == null then refuse(6; "NO ITEM: \(name) has no item \($n)") else $i end;

    # what gives the state, {how, url} or null: the link or the port with the check, else the first link, else the
    # first port. how: port (a connection to the port of a link), http, or socket (read from the system)
    def gate: ([.links[], (.ports // [])[] | select(.check == true)][0]) // .links[0] // (.ports // [])[0];
    def address: (if .type == "local" then "port" else "http" end) as $how
        | gate | if . == null then null elif .url != null then {how: $how, url} else {how: "socket", url: "\(.proto)://\(.host):\(.port)", host, port, proto} end;
    # its server ended: the entry says so, stays for a day with its checks, and names no process
    def end_now: del(.pid, .pid_ident) | .until = ($now | floor | todateiso8601);
    # the state shown: ended from until, else the result of the one link that gives it, when it is at most 5 min old
    def state_of($results):
        (.started // "") as $started | address as $l
        | if .until != "" and ((.until | fromdateiso8601) <= $now) then {state: "ended", why: "ended \(.until)", at: ""}
          elif $l == null then {state: "unknown", why: "no link", at: ""}
          else ([$results[] | select(.url == $l.url and .how == $l.how)][0]) as $r
              | if $r == null or ($r.started // "") < $started then {state: "unknown", why: "not checked yet", at: ""}
                elif $r.denied == true then {state: "unknown", why: $r.why, at: $r.at}
                elif ($now - ($r.at | fromdateiso8601)) > 300 then {state: "unknown", why: "last check \((($now - ($r.at | fromdateiso8601)) / 60) | floor) min ago", at: $r.at}
                else {state: $r.state, why: $r.why, at: $r.at} end end;
    def ended_for($seconds): .until != "" and ((.until | fromdateiso8601) + $seconds) <= $now;
    # the addresses that give a state, each once: {how, url, host, port, denied, runs, started, due}. $hosts: the permitted
    # ones. runs: the process of its server is there; until its port is open, 2 s are enough for the next look
    def addresses($results; $hosts): [.servers[] | select(ended_for(0) | not) | (.pid != null) as $runs | (.started // "") as $started | address | select(. != null) | .runs = $runs | .started = $started]
        | group_by([.how, .url]) | map(
        .[0] + {runs: any(.runs), started: (map(.started) | max)}
        | . as $a
        | ([$results[] | select(.url == $a.url and .how == $a.how)][0]) as $r
        | if .how == "socket" then .denied = false
          else .host = (.url | url_host) | .port = (.url | url_port) | .host as $h | .denied = (($h | loopback | not) and ($hosts | index($h)) == null) end
        | .due = ($r == null or ($r.started // "") < $a.started or ($r.denied == true) != .denied or (.denied | not) and (($now - ($r.at | fromdateiso8601)) | . < 0 or . >= (if $a.runs and $r.state != "up" then 2 else 60 end))));
    # what the sockets of this computer say of one address: {state, why}. $table: the lines of src/sockets.sh
    def socket_means($table): .host as $h | (.host | ltrimstr("[") | rtrimstr("]")) as $ip | "\(.proto) port \(.port)" as $what
        | [.proto, "\(.port)"] as $k | ($h | loopback) as $self
        | [$table[] | select(.[0] == $k[0] and .[2] == $k[1])] as $open
        | [$table[] | select(.[0] == "side")] as $sides
        | ([$sides[] | select(.[2] != "ok")][0]) as $blind
        | ([$open[] | select(.[1] as $a | $a == $ip or $self and ($a == "0.0.0.0" or $a == "::" or $h == "localhost" and ($a == "127.0.0.1" or $a == "::1")))][0]) as $hit
        | if $hit != null then {state: "up", why: "a program listens on \($what) (\($hit[3]))"}
          elif $self | not then {state: "unknown", why: "\($h) can be another computer, and only the sockets of this one can be read"}
          elif $open != [] then {state: "unknown", why: "a program listens on \($what) of \($open[0][1] | if . == "another" then "another address" else . end), not of \($h)"}
          elif $blind != null then {state: "unknown", why: "the sockets of \($blind[1]) cannot be read: \($blind[2])"}
          elif $sides == [] then {state: "unknown", why: "the sockets of this computer cannot be read"}
          else {state: "down", why: "no program listens on \($what) (\($sides | map(.[1]) | join(" and ")))"} end;
    # a new result with what its address says of the servers: the start it is for, and
    # a server whose process is there is not down: its port is not open yet
    def for_server($a): (if $a.started == "" then . else .started = $a.started end) | if $a.runs and .state == "down" then .state = "unknown" | .why = "its program runs, but \(.why)" else . end;
    # what one answer means: {state, why}. A port: rc 0 open, 1 refused, 2 no such name, else no answer.
    # curl: its exit code, the HTTP code (000: none), the redirect address, refused (0 or 1)
    def port_means: if .rc == 0 then {state: "up", why: "the port is open"} elif .rc == 1 then {state: "down", why: "the port refuses the connection"}
        elif .rc == 2 then {state: "unknown", why: "no such name"} else {state: "unknown", why: "no answer in 2 s"} end;
    def http_means: .code as $c | (.to | url_host) as $to
        | if $c >= 200 and $c < 300 then {state: "up", why: "HTTP \($c)"}
          elif $c >= 300 and $c < 400 and $to != "" and $to == (.url | url_host) then {state: "up", why: "HTTP \($c)"}
          elif $c >= 300 and $c < 400 and $to != "" then {state: "unknown", why: "a redirect to \($to | clean(80))"}
          elif $c >= 500 then {state: "down", why: "HTTP \($c)"}
          elif $c == 401 or $c == 403 or $c == 407 then {state: "unknown", why: "HTTP \($c): behind a sign-in"}
          elif $c > 0 then {state: "unknown", why: "HTTP \($c)"}
          elif .refused == 1 then {state: "down", why: "the host refuses the connection"}
          elif .rc == 6 then {state: "unknown", why: "no such name"}
          elif .rc == 28 then {state: "unknown", why: "no answer in 2 s"}
          elif .rc == 35 or .rc == 51 or .rc == 60 then {state: "unknown", why: "the TLS connection failed"}
          else {state: "unknown", why: "no connection"} end;
    def count: . as $s | [.items[] | select(.cannot == null)] | {done: (map(select(.tick != null and .tick.version == $s.version)) | length), total: length};
'
# normal_name is used by texts above it in the program: the name of a change, before any check
SERVERS_JQ='def normal_name: "\(.type | strings | gsub("[[:cntrl:]]+"; " ") | .[0:20]) - \(.id | strings | gsub("[[:cntrl:]]+"; " ") | .[0:80])";'"$SERVERS_JQ"

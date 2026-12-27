#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# shellcheck disable=SC2016  # single quotes: jq programs
# data-rules.sh -- the data rules of this computer: which agent profiles may handle PHI, PII or
# BAA-only data, and which sources and vendors hold it (references/data-rules.md). It writes the rule file only through
# setup (a terminal dialog with a typed line), mark and declare: each weakening change needs the
# typed line in a terminal; a stricter one needs no typed line, or the user's --words with no
# terminal (recorded via chat, never under AFK).
# Usage:
#   data-rules.sh status [--json]
#       the state of this computer's rules: missing | unconfirmed | none | protected, the file, the
#       reason, the profiles, the marks in force, the declarations and warnings. Exit 0 for none and
#       protected, 3 for missing and unconfirmed.
#   data-rules.sh profiles [--detect]
#       the profiles of the rule file (exit 3 when the file is missing or invalid); with --detect,
#       the agent profiles found on this computer, one line each:
#       PROFILE <name> | <kind> | <what selects it> | <account or provider>
#       never a token; emails masked.
#   data-rules.sh check --profile P --tags T
#       ALLOWED P: ... (exit 0) when P may handle every tag of T (phi, pii, baa; "none" or "" for
#       work with no mark), else DENIED P: <reason> (exit 6)
#   data-rules.sh check --source NAME | --vendor NAME
#       MARK source|vendor NAME <tags|none>: the mark in force. A name adds the marks of every name
#       it is under (a/b/c: a, a/b and a/b/c), for sources and vendors. One question per check: a
#       repeated flag or the flags of two questions exit 2.
#   data-rules.sh check --declared sources|probes|releases --key K --read TEXT
#       DECLARED <kind> K ... (exit 0) when the confirmed rule file has an entry K whose content hash
#       is the hash of TEXT (the command or read it was confirmed for), else UNDECLARED SOURCE|PROBE|
#       RELEASE K: <reason> (exit 6)
#   data-rules.sh hash --read TEXT
#       the hex sha256 of TEXT, as a declaration stores it. No command prints the hash of the rule
#       file: confirmed.hash is written only after a confirmed change (dr_write).
#   data-rules.sh setup
#       the dialog, in a terminal only (NOT A TERMINAL, 6 elsewhere): the answer no, confirmed by
#       typing none; or yes: the allowed profiles and their tags, confirmed by a typed line, then the
#       marked sources and vendors
#   data-rules.sh setup --none --words W
#       the answer none from a chat, with the user's words (recorded via chat, never under AFK): no
#       profile may handle a tag; marks and confirmed declarations are kept. --words without --none
#       is refused (WEAKENING, 6): a setup that lets a profile handle protected data is terminal only
#   data-rules.sh mark --source NAME|--vendor NAME (--tags T [--host H]... [--mcp S]... [--command C]... | --remove) [--words W]
#       adds a mark (stricter), or removes one (weakening: the typed line in a terminal)
#   data-rules.sh declare --source L|--probe M/P --reads none|NAME --cmd CMD [--words W]
#   data-rules.sh declare --release M/F --vendor V --labels a,b --read TEXT [--words W]
#       a declaration keyed by the hash of CMD or TEXT; reads none and a release are weakening
#   data-rules.sh weakening --new JSON
#       the weakening changes from the confirmed rules to JSON, one line each (none: no line)
#   data-rules.sh check --reach READ
#       REACH ALLOWED|DENIED READ: ... for a monitor read (cmd:, http:, mcp:, page:, ...): while the rules
#       are missing or unconfirmed, a read of an outside system is denied (exit 6)
#   data-rules.sh pick --kind claude|codex|opencode --tags T
#       the profile an agent of that kind starts with for work marked T: PROFILE <name>, then one
#       ENV KEY=VALUE line for each env value (~ and $HOME expanded) and one ARG line for each arg.
#       With tags: the first allowed profile of the kind that may handle every tag (state
#       protected), else NO ALLOWED PROFILE <kind> for <tags>: <why> (exit 6). With none: the kind's
#       default profile (no env, no args), else NO PROFILE <kind> (exit 0)
#   data-rules.sh verify --self
#       the started agent's own check (its SessionStart hook; the OpenCode plugin at load): with
#       HERDR_GRAPH_PROFILE and HERDR_GRAPH_VERIFY_FILE set, it runs the profile's verify check in its
#       own env and writes VERIFIED, MISMATCH or UNKNOWN to that file. Prints nothing; exit 0
#   data-rules.sh needs --session S
#       DATA RULES <state>[: what to do]: the line start.sh and the SessionStart hook print; in state
#       missing or unconfirmed one NEEDS YOU item "Set the data rules" (once), removed once they are set
#   data-rules.sh guard [--client claude|codex|opencode]
#       the tool guard of every session: the hook JSON on stdin ({tool_name, tool_input}). Exit 2 with
#       DENIED by data rules: ... on stderr for an MCP tool, a shell call or a web call that reaches a
#       marked vendor the session's verified profile does not cover, and for a write to the rule file;
#       else exit 0 and no output
#   data-rules.sh keep --source NAME (--fields a,b | --reset) [--words W]
#       the allow-list of the intake sanitizer for a source (sources.<name>.keep); a list that keeps a
#       field more, or --reset to a wider built-in list, is weakening: the typed line in a terminal
#   data-rules.sh sanitize --source NAME [--reads NAME]
#       JSON lines (ingest items) on stdin, sanitized on stdout: for a marked source (or a command
#       source that reads a marked system) only the allow-list fields stay, the free text gets typed
#       placeholders ([email], [phone], [person], ...), and an item that still holds a dropped value
#       is refused (id, state, labels and "[refused by sanitizer]"). Rules none: a pass-through
#   data-rules.sh sanitize --text [--source NAME] [--own ID]...
#       free text on stdin, one line at a time, through the placeholders (none: a pass-through)
#   data-rules.sh purge --repo DIR --lane L
#       the stored items of a stopped ingest lane go (ingest.sh purge); their ids stay known
#   data-rules.sh new-lane --lane NAME [--repo DIR] [--pattern P] [--why REASON] [--words WORDS] [--gate CMD]
#       a lane from task text on stdin, sanitized first unless the rules are none: NEW LANE NAME: <idea>
# The rule file is ${XDG_CONFIG_HOME:-~/.config}/herdr-graph/data-rules.yaml (mode 600), per user and
# per computer, never in a repository. The rule file follows XDG_CONFIG_HOME, and HOME when
# XDG_CONFIG_HOME is not set, as for the other user files of the plugin; there is no other path and
# no other variable. A client started with another XDG_CONFIG_HOME, or another HOME, reads another
# rule file.
# Exit codes: 0 ok, 2 usage, 3 rules missing or unconfirmed (status, profiles, mark, declare), 6
# denied or undeclared (check), or nothing saved (setup, mark, declare).
set -uo pipefail
# no dirname: this script runs before each tool call
case "${BASH_SOURCE[0]}" in */*) HERE="${BASH_SOURCE[0]%/*}/" ;; *) HERE=. ;; esac
HERE="$(cd "$HERE" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/copies.sh
. "$HERE/src/copies.sh"
# started from another copy of the plugin: run the copy the loop runs (src/copies.sh)
copy_handover data-rules.sh ${1+"$@"}
# shellcheck source=src/proc.sh
. "$HERE/src/proc.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/setupguard.sh
. "$HERE/src/setupguard.sh"
# shellcheck source=src/searchabove.sh
. "$HERE/src/searchabove.sh"

USAGE="data-rules.sh status [--json] | profiles [--detect] | check --profile P --tags T | check --source NAME | check --vendor NAME | check --declared sources|probes|releases --key K --read TEXT | check --match READ [--key M/P] [--approved] | scrub [--json] | leak-check --lane L [--repo DIR] | strict-check [--repo DIR] | hash --read TEXT | setup [--none --words W] | mark --source NAME|--vendor NAME (--tags T [--host H]... [--mcp S]... [--command C]... | --remove) [--words W] | declare --source L|--probe M/P --reads none|NAME --cmd CMD [--words W] | declare --release M/F --vendor V --labels a,b --read TEXT [--words W] | weakening --new JSON | guard [--client claude|codex|opencode] | needs --session S | pick --kind K --tags T | verify --self | keep --source NAME (--fields a,b | --reset) [--words W] | sanitize --source NAME [--reads NAME] | sanitize --text [--source NAME] [--own ID]... | purge --repo DIR --lane L | new-lane --lane NAME [--repo DIR] [--pattern P] [--gate CMD] | request --lane L [--node N] (--source S --what W --why Y | --line TEXT) [--repo DIR] | allow|deny --lane L --id ID --words W [--repo DIR] | allow-fetch --lane L --source S [--words W] | sanitize --check | fetch-write --lane L --id ID [--format json|md] [--repo DIR] | handoff --lane L --id ID [--repo DIR]"
# the guard with no jq or yq: it cannot read the rules, so it denies each call that may reach a
# vendor or the rule file (fail closed), and lets the others run
if [ "${1:-}" = guard ] && ! { command -v jq >/dev/null 2>&1 && command -v yq >/dev/null 2>&1; }; then
    case "$(cat)" in *'"mcp__'* | *'"Bash"'* | *'"bash"'* | *'"shell"'* | *'"WebFetch"'* | *'"WebSearch"'* | *'"webfetch"'* | *'"websearch"'* | *data-rules.yaml*)
        printf 'DENIED by data rules: the guard needs jq and yq, and one is missing. Install both: the plugin needs them.\n' >&2; exit 2 ;;
    esac
    exit 0
fi
require_tools jq yq

# The tags a mark and a profile's may_handle use, in the order they print.
DR_TAGS='["phi","pii","baa"]'
# The verify checks a profile may name (the started agent runs it, phase 3). A profile with any
# other check is never allowed for a mark.
DR_CHECKS='["claude-auth","claude-bedrock","claude-vertex","codex-login","opencode-provider"]'
# BUILTIN_VENDORS: the systems the setup offers. While the rules are missing or unconfirmed, each one
# counts as marked with every tag, as a source and as a vendor. Changed only by a plugin PR.
BUILTIN_VENDORS='{
  "datadog": {"hosts": ["datadoghq.com", "datadoghq.eu", "ddog-gov.com"], "mcp": ["datadog"], "commands": ["datadog-ci", "dog", "@datadog/datadog-ci", "pup"]},
  "sentry":  {"hosts": ["sentry.io"], "mcp": ["sentry"], "commands": ["sentry-cli", "@sentry/cli"]},
  "clickup": {"hosts": ["api.clickup.com", "app.clickup.com"], "mcp": ["clickup"], "commands": []},
  "jira":    {"hosts": ["atlassian.net", "atlassian.com"], "mcp": ["atlassian", "jira"], "commands": ["jira", "acli"]}
}'

# The jq functions that match a read or a tool call to the marked systems (check --reach, guard).
#   table($s; $d; $b): {name: {tags, hosts, mcp, commands}} from the status JSON $s, the file $d and
#     BUILTIN_VENDORS $b: each marked vendor with its match and the built-in match of its name; each
#     marked source whose first part is a built-in name, with that built-in match (a source instance
#     gives its tags to the whole slug: a call cannot tell instances apart).
#   hits($t; $text): the names whose host is in TEXT, or whose command is the command word of a
#     part of TEXT (after | ; & && || $( `, past the words readings() skips: references/data-rules.md,
#     "The command word").
#   mcphits($t; $tool): the names one of whose MCP server names is a word of the tool's server
#     (mcp__<server>__<tool>, or <server>_<tool> and <server>.<tool> as OpenCode and Codex name them).
#   urlhosts($text): the hosts of the http(s) URLs in TEXT. loopback: the host is this computer.
DR_MATCH_LIB='
def lst: if type == "array" then . else [] end;
def table($s; $d; $b):
  (reduce ((($s.marks.vendors // {}) | to_entries[] | select((.value | lst | length) > 0)
            | .key as $n | {n: $n, tags: .value, m: (((($d // {}).marks.vendors // {})[$n] // {}).match // {}), bm: ($b[$n | split("/")[0]] // {})}),
           (($s.marks.sources // {}) | to_entries[] | select((.value | lst | length) > 0)
            | (.key | split("/")[0]) as $n | select($b[$n] != null) | {n: $n, tags: .value, m: {}, bm: $b[$n]}))
     as $e ({}; .[$e.n] = {tags: (((.[$e.n].tags // []) + $e.tags) | unique),
                           hosts: (((.[$e.n].hosts // []) + ($e.m.hosts | lst) + ($e.bm.hosts | lst)) | unique),
                           mcp: (((.[$e.n].mcp // []) + ($e.m.mcp | lst) + ($e.bm.mcp | lst)) | unique),
                           commands: (((.[$e.n].commands // []) + ($e.m.commands | lst) + ($e.bm.commands | lst)) | unique)}));
def esc: gsub("(?<c>[.*+?^${}()|\\[\\]\\\\/-])"; "\\\(.c)");
def hosthit($text; $h): ($text | ascii_downcase) | test("(^|[^a-z0-9-])" + ($h | ascii_downcase | esc) + "($|[^a-z0-9-])");
def wrappers: ["sudo", "doas", "env", "command", "builtin", "exec", "time", "nohup", "nice", "xargs", "then", "do", "else", "if", "while", "until", "!",
  "bash", "sh", "zsh", "dash", "ksh", "timeout", "watch", "npx", "npm", "pnpm", "yarn", "bunx", "dlx", "stdbuf", "unbuffer", "script", "flock",
  "ionice", "chrt", "caffeinate", "eval", "su", "setsid", "taskset", "strace", "ltrace", "parallel", "busybox", "pnpx", "uvx", "corepack",
  "chronic", "unshare", "firejail", "dotenv"];
def wrapopts: {sudo: ["-u", "-g", "-p", "-C", "-h", "-U", "-r", "-t", "-D"], doas: ["-u", "-C"], env: ["-u", "-C", "--unset", "--chdir"],
  timeout: ["-s", "-k", "--signal", "--kill-after"], nice: ["-n", "--adjustment"], ionice: ["-c", "-n", "-p", "--class", "--classdata"],
  xargs: ["-I", "-n", "-P", "-L", "-s", "-d", "-E", "-a"], bash: ["-o", "-O"], sh: ["-o"], zsh: ["-o"], dash: ["-o"], ksh: ["-o"],
  npx: ["-p", "--package"], npm: ["-p", "--package"], flock: ["-w", "-E", "--timeout", "--conflict-exit-code"], watch: ["-n", "--interval"],
  stdbuf: ["-i", "-o", "-e"], su: ["-s", "-g", "-G", "--shell", "--group"], su1: ["-s", "-g", "-G", "--shell", "--group"], exec: ["-a"],
  taskset: ["-c", "--cpu-list", "-p", "--pid"], strace: ["-e", "-o", "-p", "-s", "-u", "-P", "-I", "-b", "-X", "-a", "-E"],
  ltrace: ["-e", "-o", "-p", "-s", "-u", "-n", "-a", "-E"], parallel: ["-j", "-S", "--jobs"], dotenv: ["-e", "-c", "-v"],
  unshare: ["-S", "-G", "--setuid", "--setgid", "-w", "--wd"], firejail: ["--profile"],
  doppler: ["-p", "--project", "-c", "--config", "--token"], uv: ["--with", "--python", "-p", "--from", "--project", "--directory", "--package"],
  pipx: ["--spec", "--python"], "aws-vault": ["-d", "--duration", "--region"], op: ["--env-file", "--account"],
  mise: ["-C", "--cd", "-E", "--env"], poetry: ["-C", "--directory", "-P", "--project"], pdm: ["-p", "--project"], hatch: ["-e", "--env"],
  pixi: ["-e", "--environment", "--manifest-path"], devbox: ["-c", "--config"], bundle: ["--gemfile"]};
# a runner and its subcommand run the next word (uv run X), past the options of the runner and their values,
# before and after the subcommand (poetry -C dir run X);
# direnv and aws-vault take one more word
def runners: {uv: ["run"], pipx: ["run"], bun: ["x", "run"], direnv: ["exec"], op: ["run"], doppler: ["run"], mise: ["exec", "x"],
  asdf: ["exec"], "aws-vault": ["exec"], poetry: ["run"], pdm: ["run"], hatch: ["run"], pixi: ["run"], devbox: ["run"], bundle: ["exec"]};
# the words before the command word: env assignments, wrappers (a shell with -c runs its argument),
# also with a folder (/usr/bin/env), their options and the values of the options that take one, a
# number or a duration after a wrapper (timeout 10, chrt 5), a taskset mask, the lock file of flock,
# the user of su before -c, and a runner with its own options and its subcommand. After a wrapper or a runner, the words
# after its first -- are a command too (doppler run --opt v -- X): the guard takes both readings, so it
# denies more, never less.
# readings($p): one pass over the words $p of a part, left to right. Each reading is a walker {c: the
# context (the wrapper or runner before), s: the wrappers skipped, at: the index of its next word}.
# Walkers at the same word in the same context go on as one (their s joined), and a new walker starts
# after the first -- that follows a wrapper or a runner, so the work is linear in the words. Output:
# [the command word or null, the wrappers skipped], once for each reading.
def readings($p):
  ($p | length) as $n
  | ([range(0; $n) | select($p[.] == "-c" or ($p[.] | startswith("--command")))] | max // -1) as $lc
  | def step($i):
      $p[$i] as $w | ($w | sub("^.*/"; "")) as $b | .c as $c
      | if ($c | startswith("rpre:")) then $c[5:] as $r
          # before the subcommand of runner $r: its own options and their values, then the subcommand;
          # another word makes the runner the command word
          | if ($w | startswith("-")) then .at = $i + (if any((wrapopts[$r] // [])[]; . == $w) then 2 else 1 end)
            elif any(runners[$r][]; . == $w) then {c: (if $r == "direnv" or $r == "aws-vault" then "pos:" + $r else $r end), s, at: ($i + 1), spawn: true}
            else {done: .rw, s} end
        elif ($w | test("^[A-Za-z_][A-Za-z0-9_]*=")) then .at = $i + 1
        elif ($w | startswith("-")) then .at = $i + (if any((wrapopts[$c] // [])[]; . == $w) then 2 else 1 end)
        elif $c == "su" and $lc > $i then .c = "su1" | .at = $i + 1
        elif any(wrappers[]; . == $b) then {c: $b, s: (.s + [$b]), at: ($i + 1), spawn: true}
        elif runners[$b] != null then {c: ("rpre:" + $b), s, at: ($i + 1), rw: $w}
        elif ($c | startswith("pos:")) then .c = $c[4:] | .at = $i + 1
        elif $c == "flock" then .c = "" | .at = $i + 1
        elif $c == "taskset" and ($w | test("^(0x[0-9a-fA-F]+|[0-9a-fA-F,-]+)$")) then .c = "" | .at = $i + 1
        elif $c != "" and ($w | test("^[0-9]+(\\.[0-9]+)?[smhd]?$")) then .at = $i + 1
        else {done: $w, s} end;
  reduce range(0; $n) as $i ({act: [{c: "", s: [], at: 0}], out: [], pend: false};
      (if $p[$i] == "--" and .pend then .act += [{c: "", s: [], at: ($i + 1)}] | .pend = false else . end)
      | [.act[] | select(.at == $i) | step($i)] as $r
      | .act = ([.act[] | select(.at != $i)] + [$r[] | select(has("done") | not) | del(.spawn)]
                | group_by([.c, .at, .rw]) | map(.[0] + {s: ([.[].s[]] | unique)}))
      | .out += [$r[] | select(has("done")) | [.done, .s]]
      | .pend = (.pend or any($r[]; .spawn == true)))
  | (.out + [.act[] | [(if (.c | startswith("rpre:")) then .rw else null end), .s]]) | unique | .[];
def cmdparts($text):
  $text | gsub("\\$\\(|`|\\(|\\)|\\{|\\}"; ";") | splits("[|;&\n]+")
  | [splits("\\s+") | select(length > 0) | gsub("^[\"'"'"'\\\\]+|[\"'"'"'\\\\]+$"; "")];
def cmdwords($text):
  [cmdparts($text) | readings(.)
   | .[0] // empty | ascii_downcase | sub("^(?<p>@?[^@]+)@.*$"; "\(.p)") | if startswith("@") then . else sub("^.*/"; "") end];
# a part runs a pty wrapper: one of the wrappers readings() skips, or its command word, is a pty wrapper,
# or the command word is an interpreter and the part names a pty library
def ptyhit($text): any(cmdparts($text) | . as $p | readings($p) | (.[1] + [(.[0] // "") | sub("^.*/"; "")]) as $ws
  | any($ws[]; IN("script", "expect", "unbuffer", "empty", "zpty", "socat", "ptyexec"))
    or (($ws[-1] | test("^(python[0-9.]*|perl|ruby|node)$")) and any($p[]; test("(^|[^A-Za-z0-9_-])(pty|pexpect|ptyprocess)($|[^A-Za-z0-9_-])"))); .);
def hits($t; $text): cmdwords($text) as $w
  | [$t | to_entries[] | select(any(.value.hosts[]; hosthit($text; .)) or any(.value.commands[]; . as $c | $w | index([$c | ascii_downcase]) != null)) | .key];
def words: ascii_downcase | gsub("[^a-z0-9]+"; "_") | "_" + . + "_";
def mcphits($t; $tool): ($tool | if test("^mcp__") then (split("__")[1] // "") else (split(".")[0] | split("_") | .[:-1] | join("_")) end) as $srv
  | ($tool | if test("^mcp__") then $srv else (split(".")[0]) end | words) as $sw
  | [$t | to_entries[] | select(any(.value.mcp[]; . as $m | $sw | contains($m | words))) | .key];
def urlhosts($text): [$text | match("[A-Za-z][A-Za-z0-9+.-]*://([^/?#\\s\"'"'"'@]*@)?(\\[[^\\]]*\\]|[^/?#:\\s\"'"'"']+)"; "g") | .captures[1].string | ascii_downcase] | unique;
def loopback: test("^(localhost|.*\\.localhost|127(\\.[0-9]+){3}|\\[::1\\]|::1|0\\.0\\.0\\.0)$");
'

# ---- the intake sanitizer (phase 4, references/data-rules.md, "The intake sanitizer") ----

# The built-in allow-lists: the fields an item of a marked source keeps, by the first part of the
# source name; "*" for any other source. sources.<name>.keep in the rule file replaces them. Changed
# only by a plugin PR.
DR_KEEP_BUILTIN='{
  "*":       ["id", "qualified_id", "url", "state", "status", "priority", "labels", "tags", "updated_at", "created_at", "due_date", "start_date", "closed_at", "assignee", "assignees", "parent", "status_group", "action", "ok", "before", "after"],
  "clickup": ["id", "qualified_id", "url", "state", "status", "priority", "labels", "tags", "updated_at", "created_at", "due_date", "start_date", "closed_at", "assignee", "assignees", "parent", "status_group", "action", "ok", "before", "after", "custom_id", "list_id", "folder_id", "space_id"],
  "jira":    ["id", "qualified_id", "url", "state", "status", "priority", "labels", "tags", "updated_at", "created_at", "due_date", "start_date", "closed_at", "assignee", "assignees", "parent", "status_group", "action", "ok", "before", "after", "key", "issue_type", "project_key"],
  "github":  ["id", "qualified_id", "url", "state", "status", "priority", "labels", "tags", "updated_at", "created_at", "due_date", "start_date", "closed_at", "assignee", "assignees", "parent", "status_group", "action", "ok", "before", "after", "number", "repository"]
}'
# The free-text fields: always kept, through the placeholders; never a keep field. children: the
# items of an epic, each sanitized the same way.
DR_TEXT_FIELDS='["title", "body", "description", "comments"]'

# keepfor($d; $n; $r): the allow-list of source $n (or, for a command source, the system $r it reads):
# the rule file's sources.<n>.keep, else that of a name it is under (a/b: a), else of $r, else the
# built-in list of its first part, else of $r's, else "*". Needs $bk (DR_KEEP_BUILTIN).
DR_KEEP_LIB='
def rulekeep($d; $n): first(($n | split("/")) as $p | range(($p | length); 0; -1) as $i
    | ((($d // {}).sources // {})[$p[:$i] | join("/")] // {}) | if type == "object" then (.keep // empty) else empty end) // null;
def keepfor($d; $n; $r): rulekeep($d; $n) // (if $r != "" then rulekeep($d; $r) else null end)
    // $bk[$n | split("/")[0]] // (if $r != "" then $bk[$r | split("/")[0]] else null end) // $bk["*"];
'

# The sanitizer: scrub($own) puts typed placeholders for PII shapes in a text ($own: the digit runs of
# the item's own ids, which stay); san($keep; $txt) sanitizes one item: the fields of $keep stay (labels
# and tags through scrub, assignees as handles), the free-text fields $txt go through scrub, children
# the same way, every other field is dropped; an item whose sanitized form still holds a value of a
# dropped field (4 characters or more, case ignored) is refused: id, state, the labels that hold no
# dropped value, and the title "[refused by sanitizer]".
IFS= read -r -d '' DR_SANITIZE_JQ <<'JQ' || true
def lst: if type == "array" then . else [] end;
def scrub($own): tostring
  | gsub("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"; "[email]")
  | gsub("\\b[0-9]{3}-[0-9]{2}-[0-9]{4}\\b"; "[ssn]")
  | gsub("(?<k>\\b(?:[Dd][Oo][Bb]|[Dd]\\.[Oo]\\.[Bb]\\.?|[Dd]ate of [Bb]irth|[Bb]irth ?[Dd]ate|[Bb]irthday|[Bb]orn(?: on)?)\\s*[:-]?\\s*)(?:[0-9]{1,4}[-/.][0-9]{1,2}[-/.][0-9]{1,4}|[A-Za-z]{3,9}\\.? [0-9]{1,2},? [0-9]{4}|[0-9]{1,2} [A-Za-z]{3,9}\\.? [0-9]{4})"; "\(.k)[dob]")
  | gsub("(?:\\+[0-9]{1,3}[\\s.-]?)?(?:\\([0-9]{2,4}\\)\\s?|\\b[0-9]{3}[\\s.-])[0-9]{3}[\\s.-][0-9]{4}\\b"; "[phone]")
  | gsub("\\+[0-9]{1,3}(?:[\\s.-]?[0-9]{2,4}){2,4}\\b"; "[phone]")
  | gsub("\\b[0-9]{4}(?:[ -][0-9]{4}){2,3}\\b"; "[number]")
  | gsub("\\b[0-9]{1,6}\\s+(?:[A-Z][A-Za-z]+\\s+){1,4}(?:Street|St|Avenue|Ave|Road|Rd|Boulevard|Blvd|Lane|Ln|Drive|Dr|Court|Ct|Way|Place|Pl|Terrace|Parkway|Pkwy|Highway|Hwy)\\b\\.?"; "[address]")
  | gsub("(?<n>\\b[0-9]{6,}\\b)"; if (.n as $x | $own | index([$x])) != null then .n else "[number]" end)
  | gsub("\\b(?:Mr|Mrs|Ms|Miss|Mx|Dr|Prof)\\.?\\s+[A-Z][A-Za-z'-]+(?:\\s+[A-Z][A-Za-z'-]+)?"; "[person]")
  | gsub("(?<k>\\b(?:[Pp]atient|[Mm]ember|[Ii]nsured|[Ss]ubscriber|[Gg]uardian|[Cc]lient|[Cc]ustomer|[Cc]ontact|[Rr]eferred by)(?:\\s+[Nn]ame)?\\s*:\\s*|\\b(?:[Pp]atient|[Gg]uardian|[Ii]nsured)\\s+|\\b[Nn]ame\\s*:\\s*)[A-Z][A-Za-z'-]+(?:\\s+[A-Z][A-Za-z'-]+){0,2}"; "\(.k)[person]");
def leaves: [.. | scalars | select(type == "string" or type == "number") | tostring | gsub("^\\s+|\\s+$"; "") | select(length > 0)];
def idkeys: ["id", "qualified_id", "number", "key", "custom_id", "list_id", "folder_id", "space_id", "project_key"];
def datekeys: ["updated_at", "created_at", "due_date", "start_date", "closed_at"];
def idshape: tostring | test("^[A-Za-z0-9_.:/#-]+$");
def hshape: tostring | test("^@?[A-Za-z0-9_.-]+$");
def dshape: test("^[0-9][0-9TZ:.+/ -]*$");
def handle: if type == "object" then with_entries(select(.key | IN("id", "username", "login", "handle"))
      | select(if .key == "id" then (.value | idshape) else (.value | type == "string" and hshape) end))
    elif type == "string" then (if hshape then . else null end) elif type == "number" then . else null end;
def ownids: [.[idkeys[]] | select(. != null) | tostring | match("[0-9]{6,}"; "g").string];
def pathnums: (split("?")[0] | split("#")[0]) | [match("[0-9]{6,}"; "g").string];
# keptbad($own): a kept field that is no free text, label, tag, child or assignee still holds a PII
# shape: an id field that is no id shape, a link whose text the placeholders change (the long numbers
# of its path stay), a date that is no date shape and that they change, any other string they change
def keptbad($own): to_entries | any(.[]; .key as $kk
    | select(($kk | IN("title", "body", "description", "comments", "labels", "tags", "children", "assignee", "assignees")) | not)
    | .value | [.. | (strings, (objects | keys[]))] | any(.[];
        if ($kk | IN(idkeys[])) then (idshape | not)
        elif $kk == "url" then (. as $u | scrub($own + ($u | pathnums)) != $u)
        elif ($kk | IN(datekeys[])) and dshape then false
        else (. as $s | scrub($own) != $s) end));
def textval($own): if type == "null" then null
  elif type == "array" then map(if type == "object" then (.body // .text // .comment // null) else . end | select(. != null) | scrub($own))
  else scrub($own) end;
def labelval($own): (if type == "array" then . elif type == "null" then [] else [.] end)
  | map(if type == "object" then (.name // .label // null) else . end | select(. != null) | scrub($own));
def san($keep; $txt):
  . as $o | ($o | ownids) as $own
  # the id and the qualified id stay as they are, also in a refusal: one that is no id shape drops the item
  | if any($o.id, $o.qualified_id; . != null and (idshape | not)) then error("an id that is no id shape") else . end
  | (reduce ($o | to_entries[]) as $e ({};
      if ($e.key | IN($txt[])) then ($e.value | textval($own)) as $tv | if $tv == null then . else .[$e.key] = $tv end
      elif $e.key == "children" then .children = [$e.value | lst[] | objects | san($keep; $txt)]
      elif ($e.key | IN($keep[])) | not then .
      elif ($e.key | IN("assignee", "assignees")) then .[$e.key] = ($e.value | if type == "array" then map(handle | select(. != null)) else handle end)
      elif ($e.key | IN("labels", "tags")) then .[$e.key] = ($e.value | labelval($own))
      else .[$e.key] = $e.value end)) as $k
  | ([$o | to_entries[] | select((.key | IN($keep[]) or IN($txt[]) or . == "children") | not) | .value | leaves[]]
     + [$o | to_entries[] | select(.key | IN("assignee", "assignees")) | .value | leaves[]]) as $dropall
  | ([$k | to_entries[] | select((.key | IN($txt[]) or IN("labels", "tags", "children")) | not) | .value | leaves[] | ascii_downcase]) as $safe
  | ([$dropall[] | ascii_downcase | select(length >= 4)] | unique - $safe) as $d
  | ($k | leaves | map(ascii_downcase) | join("\n")) as $hay
  | if any($d[]; . as $v | $hay | contains($v)) or ($k | keptbad($own)) then
      {id: $o.id} + (if $o.qualified_id != null then {qualified_id: $o.qualified_id} else {} end)
      + {state: (($k.state // "open") | if type == "string" and scrub([]) == . then . else "open" end),
         labels: [$k.labels | lst[] | tostring | select(ascii_downcase as $l | all($d[]; . as $v | $l | contains($v) | not))],
         title: "[refused by sanitizer]", body: "", sanitized: true, refused: true}
    else $k + {sanitized: true} end;
JQ

dr_file() { printf '%s/herdr-graph/data-rules.yaml\n' "${XDG_CONFIG_HOME:-$HOME/.config}"; }
# shellcheck disable=SC2088  # the ~ is printed as text, never expanded
dr_tilde() { # path -> the path with ~ for the home folder
    case "$1" in "$HOME"/*) printf '~/%s\n' "${1#"$HOME"/}" ;; *) printf '%s\n' "$1" ;; esac
}
dr_sha() { # stdin -> its sha256 in hex
    local h
    if command -v sha256sum >/dev/null 2>&1; then h="$(sha256sum)"; else h="$(shasum -a 256)"; fi
    printf '%s\n' "${h%% *}"
}

# The problems of the rule file (its JSON on stdin), one line each; nothing when it is valid.
DR_VALIDATE_JQ='
def tagsok($w): if type != "array" then "\($w): the tags are a list"
    else .[] | select((type != "string") or ((. as $t | $tags | index($t)) == null)) | "\($w): unknown tag \(.)" end;
def textlist($w): if type != "array" or any(.[]; type != "string") then "\($w) is a list of text" else empty end;
def namesok($w): keys[] | select(test("^[a-z0-9][a-z0-9._-]*(/[a-z0-9][a-z0-9._-]*)*$") | not) | "\($w) name \(.) is not lower-case letters, digits and . _ - in parts split by /, each part starting with a letter or digit";
if type != "object" then "the file is not a map of keys"
elif .version != 1 then "unknown version \(.version)"
else
  (if (.answer | IN("none", "protected")) | not then "answer must be none or protected" else empty end),
  (if has("orchestrator") and ((.orchestrator | IN("blind", "strict")) | not) then "orchestrator must be blind or strict" else empty end),
  (if has("confirmed") and (.confirmed | type) != "object" then "confirmed is a map" else empty end),
  ((.profiles // {}) | if type != "object" then "profiles is a map" else
    (keys[] | select(test("^[a-z0-9][a-z0-9-]*$") | not) | "profile name \(.) is not lower-case letters, digits and -"),
    (to_entries[] | .key as $n | .value |
      if type != "object" then "profile \($n) is a map" else
        (if (.kind | IN("claude", "codex", "opencode")) | not then "profile \($n): kind must be claude, codex or opencode" else empty end),
        (if ((.env // {}) | type) != "object" or any((.env // {})[]; type != "string") then "profile \($n): env is a map of text values" else empty end),
        ((.args // []) | textlist("profile \($n): args")),
        (if (.verify | type) != "object" or ((.verify.check // null) | type) != "string" then "profile \($n): verify needs a check" else empty end),
        ((.may_handle // []) | tagsok("profile \($n): may_handle"))
      end) end),
  ((.marks // {}) | if type != "object" then "marks is a map" else
    ((.sources // {}) | if type != "object" then "marks.sources is a map" else
      namesok("source"), (to_entries[] | .key as $n | .value | tagsok("source \($n)")) end),
    ((.vendors // {}) | if type != "object" then "marks.vendors is a map" else
      namesok("vendor"),
      (to_entries[] | .key as $n | .value |
        if type != "object" then "vendor \($n) is a map with tags and match" else
          ((.tags // null) | tagsok("vendor \($n)")),
          ((.match // {}) | if type != "object" then "vendor \($n): match is a map" else
            ((.hosts // []) | textlist("vendor \($n): match.hosts")), ((.mcp // []) | textlist("vendor \($n): match.mcp")),
            ((.commands // []) | textlist("vendor \($n): match.commands")) end)
        end) end)
  end),
  ((.sources // {}) | if type != "object" then "sources is a map" else
    namesok("sources"),
    (to_entries[] | .key as $n | .value |
      if type != "object" then "sources.\($n) is a map with keep"
      elif has("keep") and ((.keep | type) != "array" or any(.keep[]; type != "string" or (test("^[A-Za-z0-9_.-]+$") | not)))
        then "sources.\($n).keep is a list of field names (letters, digits and . _ -)"
      else empty end) end),
  ((.fetch_allow // {}) | if type != "object" then "fetch_allow is a map of lanes" else
    (to_entries[] | .key as $l | .value |
      if type != "object" then "fetch_allow.\($l) is a map of sources"
      else (to_entries[] | select((.value | type) != "object" or ((.value.words // null) | type) != "string") | "fetch_allow.\($l).\(.key) needs the words of the user") end) end),
  ((.actions // {}) | if type != "object" then "actions is a map of sources" else
    (to_entries[] | select((.value | type) != "array" or any(.value[]; IN("status", "label", "comment") | not))
     | "actions.\(.key) is a list of status, label and comment") end),
  ((.declared // {}) | if type != "object" then "declared is a map" else
    (to_entries[] | select((.key | IN("sources", "probes", "releases")) | not) | "declared.\(.key) is not sources, probes or releases"),
    (to_entries[] | select(.value != null and (.value | type) != "object") | "declared.\(.key) is a map") end)
end'

# The status JSON of the rule file: jq with $state $reason $code $file $builtin $tags $checks, and the file
# as input (null when it is missing or invalid).
DR_STATUS_JQ='
def order($t): [$tags[] | select(. as $x | $t | index($x))];
def okhash($k): (.[$k] // "") | type == "string" and test("^[0-9a-f]{64}$");
(if $state == "missing" then null else . end) as $d
| (($state == "missing") or ($state == "unconfirmed")) as $unset
| ($d.marks.sources // {}) as $fs | ($d.marks.vendors // {} | map_values(.tags // [])) as $fv
| {
    state: $state, file: $file, reason: (if $reason == "" then null else $reason end),
    reason_code: (if $code == "" then null else $code end),
    answer: $d.answer, orchestrator: (if $d then ($d.orchestrator // "blind") else null end),
    confirmed: (if $d.confirmed then {at: $d.confirmed.at, via: $d.confirmed.via} else null end),
    profiles: [($d.profiles // {}) | to_entries[] | {name: .key, kind: .value.kind,
        may_handle: order(.value.may_handle // []), check: .value.verify.check,
        check_known: (.value.verify.check as $c | $checks | index($c) != null)}
        | .allowed = ($state == "protected" and .check_known)],
    builtin: $unset,
    builtin_names: (if $unset then ($builtin | keys) else [] end),
    marks: {
      sources: ((if $unset then ($builtin | map_values($tags)) else {} end) as $b
        | reduce (($b | to_entries[]), ($fs | to_entries[])) as $e ({}; .[$e.key] = order((.[$e.key] // []) + $e.value))),
      vendors: ((if $unset then ($builtin | map_values($tags)) else {} end) as $b
        | reduce (($b | to_entries[]), ($fv | to_entries[])) as $e ({}; .[$e.key] = order((.[$e.key] // []) + $e.value)))
    },
    keep: (($d.sources // {}) | to_entries | map(select((.value.keep // null) != null) | {key, value: .value.keep}) | from_entries),
    declared: [($d.declared // {}) | to_entries[] | .key as $k | (.value // {}) | to_entries[]
        | {kind: $k, key: .key, entry: .value,
           ok: (if $k == "releases" then (.value | type) == "object" and (.value | okhash("read_sha256")) and ((.value.vendor // null) | type) == "string" and ((.value.labels // null) | type) == "array"
                else (.value | type) == "object" and (.value | okhash("cmd_sha256")) and ((.value.reads // null) | type) == "string" end)}
        | .allowed = (.ok and ($state == "none" or $state == "protected"))],
  }
| .warnings = [.declared[] | select(.ok | not)
    | (if .kind == "releases" then "read_sha256" else "cmd_sha256" end) as $h
    | if ((.entry | type) == "object" and (.entry[$h] != null)) then "declared \(.kind) \(.key) is incomplete (\(if .kind == "releases" then "vendor, labels" else "reads" end) and a 64-digit \($h)): it never applies"
      else "declared \(.kind) \(.key) has no \($h): it never applies" end]'

# dr_content_hash JSON -> sha256:<hex> of the canonical content (sorted keys, no confirmed block).
# For the setup of a later phase, which writes confirmed.hash after the typed line; no command prints it.
dr_content_hash() { printf "sha256:%s\n" "$(jq -S -c "del(.confirmed)" <<<"$1" | dr_sha)"; }

# dr_load: sets DR_STATE, DR_REASON, DR_DOC (the file as JSON, "null" when missing or invalid),
# DR_HASH (the canonical content hash, "" when missing or invalid), DR_MODE (ls mode letters) and
# DR_REASON_CODE (in unconfirmed: never = no confirmed.hash, changed = a hash of other content; else "")
dr_load() {
    local f problems stored
    f="$(dr_file)"
    DR_DOC=null DR_HASH="" DR_MODE="" DR_REASON="" DR_REASON_CODE=""
    if [ ! -f "$f" ]; then DR_STATE=missing DR_REASON="no rule file"; return 0; fi
    # shellcheck disable=SC2012  # the mode letters of one file; find has no portable form for them
    DR_MODE="$(ls -ln "$f" 2>/dev/null | cut -c1-10)"
    if ! DR_DOC="$(yq -o=json -I0 '.' "$f" 2>/dev/null)" || [ -z "$DR_DOC" ]; then
        DR_DOC=null DR_STATE=missing DR_REASON="the file does not parse as YAML"; return 0
    fi
    problems="$(jq -r --argjson tags "$DR_TAGS" "$DR_VALIDATE_JQ" <<<"$DR_DOC" 2>/dev/null)" || problems="the file could not be read"
    if [ -n "$problems" ]; then
        DR_DOC=null DR_STATE=missing DR_REASON="invalid: $(head -1 <<<"$problems")"; return 0
    fi
    DR_HASH="$(dr_content_hash "$DR_DOC")"
    stored="$(jq -r '.confirmed.hash // ""' <<<"$DR_DOC")"
    if [ -z "$stored" ]; then DR_STATE=unconfirmed DR_REASON_CODE=never DR_REASON="the rules were never confirmed"
    elif [ "$stored" != "$DR_HASH" ]; then DR_STATE=unconfirmed DR_REASON_CODE=changed DR_REASON="the content is not the content that was confirmed"
    else DR_STATE="$(jq -r '.answer' <<<"$DR_DOC")"
    fi
}

dr_status_json() {
    jq -c --arg state "$DR_STATE" --arg reason "$DR_REASON" --arg code "$DR_REASON_CODE" --arg file "$(dr_tilde "$(dr_file)")" \
        --argjson builtin "$BUILTIN_VENDORS" --argjson tags "$DR_TAGS" --argjson checks "$DR_CHECKS" \
        "$DR_STATUS_JQ" <<<"$DR_DOC"
}

# the PROFILE lines of a status JSON on stdin
DR_PROFILE_LINES_JQ='.profiles[] | "PROFILE \(.name) \(.kind) "
    + if .check_known | not then "verify \(.check) unknown: never allowed"
      elif $state == "missing" or $state == "unconfirmed" then "may handle \(if (.may_handle | length) == 0 then "nothing" else .may_handle | join(",") end) in the file: not allowed until the rules are confirmed"
      elif $state == "none" then "may handle nothing (answer none)"
      elif (.may_handle | length) == 0 then "may handle nothing"
      else "may handle \(.may_handle | join(","))" end'

cmd_status() {
    local json=0 j
    while [ $# -gt 0 ]; do
        case "$1" in --json) json=1; shift ;; *) usage "$USAGE" ;; esac
    done
    dr_load
    j="$(dr_status_json)" || die "could not build the status" 1
    case "$DR_MODE" in '' | -rw-------) ;; *) j="$(jq -c --arg m "$DR_MODE" '.warnings += ["the file mode is \($m), not -rw------- (600): other users may read it"]' <<<"$j")" ;; esac
    if [ "$json" = 1 ]; then
        printf '%s\n' "$j"
    else
        jq -r --arg state "$DR_STATE" '
            "STATE \(.state)", "FILE \(.file)",
            (.reason // empty | "REASON \(.)"),
            (if .state == "unconfirmed" then " (in the file: not in force until the rules are confirmed)" else "" end) as $nf
            | (.answer // empty | "ANSWER \(.)\($nf)"), (.orchestrator // empty | "ORCHESTRATOR \(.)\($nf)"),
            .reason_code as $rc
            | (.confirmed // empty | "CONFIRMED \(.at // "?") via \(.via // "?")\(if $rc == "never" then " (not confirmed: the file has no confirmed.hash)" elif $rc == "changed" then " (for other content: the rules changed since)" else "" end)"),
            ('"$DR_PROFILE_LINES_JQ"'),
            (.builtin_names as $bn | .marks | (.sources | to_entries[] | "MARK source \(.key) \(.value | join(","))\(if (.key as $k | $bn | index($k)) then " (built-in, until the rules are set)" else "" end)"),
                (.vendors | to_entries[] | "MARK vendor \(.key) \(.value | join(","))\(if (.key as $k | $bn | index($k)) then " (built-in, until the rules are set)" else "" end)")),
            (.declared[] | select(.ok) | (if .kind == "releases" then "DECLARED releases \(.key) vendor \(.entry.vendor) labels \(.entry.labels | join(","))"
                else "DECLARED \(.kind) \(.key) reads \(.entry.reads)" end) + (if .allowed then "" else " (not in force until the rules are confirmed)" end)),
            ((.keep // {}) | to_entries[] | "KEEP source \(.key) \(.value | join(","))\($nf)"),
            (.warnings[] | "WARNING \(.)"),
            (if .state == "missing" then "NEXT Set the data rules for this computer. Until then, no ingest lane and no read of an outside vendor starts (references/data-rules.md)."
             elif .reason_code == "never" then "NEXT The data rules were never confirmed. Confirm them."
             elif .state == "unconfirmed" then "NEXT The data rules changed. Confirm them again." else empty end)' <<<"$j"
    fi
    case "$DR_STATE" in none | protected) return 0 ;; *) return 3 ;; esac
}

dr_parse_tags() { # text -> the tags as a JSON list; exit 2 on an unknown tag or a list with no tag
    local t out="[]"
    case "$1" in '' | none) printf '[]\n'; return 0 ;; esac
    for t in $(printf '%s' "$1" | tr ',' ' '); do
        case "$t" in phi | pii | baa) out="$(jq -c --arg t "$t" '. + [$t] | unique' <<<"$out")" ;; *) usage "$USAGE (unknown tag $t: the tags are phi, pii and baa)" ;; esac
    done
    [ "$out" != "[]" ] || usage "$USAGE (the tag list '$1' gives no tag: give phi, pii, baa, or none)"
    printf '%s\n' "$out"
}

# check --match READ [--key M/P] [--approved]: the marks a monitor read reaches (phase 5). A read that
# names a marked vendor's or source's host, MCP server or command, or whose declared.probes entry
# (M/P, for this command) reads a marked system: MATCH <tags> <names>. Else NO MATCH. --approved (an
# unknown command the user approved, monitor_allow) with no direct match needs its declared.probes
# entry while any mark exists: UNDECLARED PROBE (exit 6).
cmd_check_match() {
    local read="" readset=0 key="" approved=0 j a h
    while [ $# -gt 0 ]; do
        case "$1" in
            --match) need_value "$1" $#; read="$2"; readset=1; shift 2 ;;
            --key) need_value "$1" $#; key="$2"; shift 2 ;;
            --approved) approved=1; shift ;;
            *) usage "$USAGE (check --match READ takes only --key M/P and --approved)" ;;
        esac
    done
    [ "$readset" = 1 ] && [ -n "$read" ] || usage "$USAGE"
    dr_load
    j="$(dr_status_json)" || die "could not build the status" 1
    a="$(printf '%s' "${read#*:}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    h="$(printf '%s' "$a" | dr_sha)"
    jq -rn --argjson s "$j" --argjson d "$DR_DOC" --argjson b "$BUILTIN_VENDORS" --argjson tags "$DR_TAGS" --arg r "$read" --arg a "$a" \
        --arg key "$key" --arg h "$h" --argjson ap "$approved" "$DR_MATCH_LIB"'
        table($s; $d; $b) as $t
        | ($r | sub("^\\s+"; "") | capture("^(?<k>[a-z]+):") // {k: ""}).k as $k
        | (if $k == "mcp" then mcphits($t; $a)
           elif $k == "http" or $k == "page" then [$t | to_entries[] | select(any(.value.hosts[]; hosthit($a; .))) | .key]
           elif $k == "cmd" then hits($t; $a)
           else [] end) as $direct
        | ([$s.declared[] | select(.kind == "probes" and .key == $key and .ok and .entry.cmd_sha256 == $h)] | first) as $e
        | (if $key != "" and $k == "cmd" and $e != null and $e.entry.reads != "none" then [$e.entry.reads] else [] end) as $decl
        | def tagsof($n): (($s.marks.vendors // {})[$n] // []) + ([($n | split("/")) as $p | range(1; ($p | length) + 1) as $i | ($s.marks.sources // {})[$p[:$i] | join("/")] // [] | .[]]);
        ([$direct[] | $t[.].tags[]] + [$decl[] | tagsof(.)[]]) as $all
        | [$tags[] | select(. as $x | $all | index($x))] as $mt
        | ([$s.marks.sources[], $s.marks.vendors[]] | map(length) | add // 0) as $nmarks
        | if ($mt | length) > 0 then "MATCH \($mt | join(",")) \(($direct + $decl) | unique | join(","))"
          elif $ap == 1 and $k == "cmd" and $nmarks > 0 and ($direct | length) == 0 and $e == null then
            "UNDECLARED PROBE \($key): an approved command that names no marked vendor may still reach one; while the data rules hold marks it needs its entry: data-rules.sh declare --probe \($key) --reads none|<name> --cmd <its command>"
          else "NO MATCH \($r)" end' |
        { IFS= read -r line; printf '%s\n' "$line"; case "$line" in UNDECLARED*) (exit 6) ;; esac; }
}

cmd_check() {
    local profile="" tags="" tagsset=0 source="" vendor="" dkind="" key="" read="" readset=0 j
    case " $* " in *" --match "*) cmd_check_match "$@"; return ;; esac
    local seen=" " modes=" " mode
    while [ $# -gt 0 ]; do
        # one question per call: a repeated flag, or the flags of two modes, is a usage error (an
        # answer to one question would drop the other with no word)
        case "$1" in
            --profile | --tags) mode=profile ;; --source) mode=source ;; --vendor) mode=vendor ;;
            --declared | --key | --read) mode=declared ;; --reach) mode=reach ;; *) usage "$USAGE" ;;
        esac
        case "$seen" in *" $1 "*) usage "$USAGE (one question per check: $1 is given twice)" ;; esac
        seen="$seen$1 "
        case "$modes" in *" $mode "*) ;; *) modes="$modes$mode " ;; esac
        case "$1" in
            --profile) need_value "$1" $#; profile="$2"; shift 2 ;;
            --tags) need_value "$1" $#; tags="$2"; tagsset=1; shift 2 ;;
            --source) need_value "$1" $#; source="$2"; shift 2 ;;
            --vendor) need_value "$1" $#; vendor="$2"; shift 2 ;;
            --declared) need_value "$1" $#; dkind="$2"; shift 2 ;;
            --key) need_value "$1" $#; key="$2"; shift 2 ;;
            --read) need_value "$1" $#; read="$2"; readset=1; shift 2 ;;
            --reach) need_value "$1" $#; read="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    case "$modes" in " " | " profile " | " source " | " vendor " | " declared " | " reach ") ;;
        *) usage "$USAGE (one question per check: --profile/--tags, --source, --vendor, --declared/--key/--read or --reach)" ;; esac
    case "$seen" in *" --tags "*) case "$seen" in *" --profile "*) ;; *) usage "$USAGE" ;; esac ;; esac
    case "$modes" in " declared ") case "$seen" in *" --declared "*) ;; *) usage "$USAGE" ;; esac ;; esac
    dr_load
    j="$(dr_status_json)" || die "could not build the status" 1
    if [ "$modes" = " reach " ]; then
        [ -n "$read" ] || usage "$USAGE"
        jq -rn --argjson s "$j" --argjson d "$DR_DOC" --argjson b "$BUILTIN_VENDORS" --arg r "$read" "$DR_MATCH_LIB"'
            ($r | sub("^\\s+"; "")) as $r
            | ($r | capture("^(?<k>[a-z]+):\\s*(?<a>.*)$") // {k: "", a: $r}) as $p
            | if $s.state == "none" or $s.state == "protected" then "REACH ALLOWED \($r): the data rules are set (state \($s.state))"
              else table($s; $d; $b) as $t
                | (if $p.k == "mcp" then ["an MCP read reaches an outside system"]
                   elif $p.k == "http" or $p.k == "page" then [urlhosts($p.a)[] | select(loopback | not) | "it reaches the outside host \(.)"]
                   elif $p.k == "cmd" then
                     ([hits($t; $p.a)[] | "it reaches \(.)"]
                      + [urlhosts($p.a)[] | select(loopback | not) | "it reaches the outside host \(.)"])
                   elif ($p.k | IN("file", "lane", "pr", "panel", "graph")) then []
                   else ["an unknown read kind"] end) as $why
                | if ($why | length) == 0 then "REACH ALLOWED \($r): it reads no outside system"
                  else "REACH DENIED \($r): the data rules are not set (state \($s.state)) and \($why | unique | join("; ")). Set the data rules first: /herdr-graph-engineering:data-rules" end
              end' |
            { IFS= read -r line; printf '%s\n' "$line"; case "$line" in "REACH ALLOWED"*) ;; *) (exit 6) ;; esac; }
        return
    fi
    if [ "$modes" = " profile " ]; then
        [ -n "$profile" ] && [ "$tagsset" = 1 ] || usage "$USAGE"
        tags="$(dr_parse_tags "$tags")" || exit 2
        jq -r --arg p "$profile" --argjson want "$tags" '
            def need: ($want - (.profiles[] | select(.name == $p) | .may_handle));
            if ($want | length) == 0 then "ALLOWED \($p): the work has no mark"
            elif .state == "missing" or .state == "unconfirmed" then "DENIED \($p): the data rules are not set (state \(.state)), so no profile may handle \($want | join(","))"
            elif .state == "none" then "DENIED \($p): answer none: no profile on this computer may handle protected data"
            elif ([.profiles[] | select(.name == $p)] | length) == 0 then "DENIED \($p): no such profile in the data rules"
            elif (.profiles[] | select(.name == $p) | .check_known | not) then "DENIED \($p): its verify check \(.profiles[] | select(.name == $p) | .check) is unknown"
            elif (need | length) > 0 then "DENIED \($p): it may not handle \(need | join(","))"
            else "ALLOWED \($p): it may handle \($want | join(","))" end' <<<"$j" |
            ( IFS= read -r line; printf '%s\n' "$line"; case "$line" in ALLOWED*) exit 0 ;; *) exit 6 ;; esac )
        return
    fi
    if [ "$modes" = " source " ] || [ "$modes" = " vendor " ]; then
        # a name not in the form of the file's names would get no mark: the open answer, so a usage error
        local n re='^[a-z0-9][a-z0-9._-]*(/[a-z0-9][a-z0-9._-]*)*$'
        local kind=source
        n="$source"; [ "$modes" = " source " ] || { kind=vendor n="$vendor"; }
        [[ "$n" =~ $re ]] || usage "$USAGE (the name '$n' is not lower-case letters, digits and . _ - in parts split by /, each part starting with a letter or digit)"
        # a name adds the marks of every name it is under: for a/b/c, the marks of a, a/b and a/b/c
        jq -r --arg k "$kind" --arg n "$n" --argjson tags "$DR_TAGS" '(.marks[$k + "s"]) as $m
            | ($n | split("/")) as $p
            | ([range(1; ($p | length) + 1) as $i | $p[:$i] | join("/") | $m[.] // []] | add // []) as $all
            | [$tags[] | select(. as $x | $all | index($x))] as $t
            | "MARK \($k) \($n) \(if ($t | length) == 0 then "none" else $t | join(",") end)"' <<<"$j"
        return 0
    fi
    if [ "$modes" = " declared " ]; then
        case "$dkind" in sources | probes | releases) ;; *) usage "$USAGE" ;; esac
        [ -n "$key" ] && [ "$readset" = 1 ] || usage "$USAGE"
        local word h
        case "$dkind" in sources) word=SOURCE ;; probes) word=PROBE ;; releases) word=RELEASE ;; esac
        h="$(printf '%s' "$read" | dr_sha)"
        jq -r --arg k "$dkind" --arg key "$key" --arg h "$h" --arg w "$word" '
            ([.declared[] | select(.kind == $k and .key == $key)] | first) as $e
            | if .state != "none" and .state != "protected" then "UNDECLARED \($w) \($key): the data rules are not set (state \(.state)), so no declaration applies"
              elif $e == null then "UNDECLARED \($w) \($key): no entry under declared.\($k) in the confirmed data rules"
              elif ($e.ok | not) then "UNDECLARED \($w) \($key): its entry has no content hash, so it never applies"
              elif (if $k == "releases" then $e.entry.read_sha256 else $e.entry.cmd_sha256 end) != $h then "UNDECLARED \($w) \($key): the read is not the command it was confirmed for; confirm it again"
              elif $k == "releases" then "DECLARED releases \($key) vendor \($e.entry.vendor) labels \($e.entry.labels | join(","))"
              else "DECLARED \($k) \($key) reads \($e.entry.reads)" end' <<<"$j" |
            ( IFS= read -r line; printf '%s\n' "$line"; case "$line" in DECLARED*) exit 0 ;; *) exit 6 ;; esac )
        return
    fi
    usage "$USAGE"
}

cmd_hash() { # hash --read TEXT only: a bare `hash` would print the value confirmed.hash must hold
    [ $# -eq 2 ] && [ "$1" = --read ] || usage "$USAGE"
    printf "%s" "$2" | dr_sha
}

# ---- profile detection ----

dr_mask() { # text -> emails masked (a***@host) and API keys cut (sk-***)
    sed -E -e 's/([A-Za-z0-9])[A-Za-z0-9._%+-]*@([A-Za-z0-9.-]+)/\1***@\2/g' -e 's/(sk-)[A-Za-z0-9_-]+/\1***/g'
}

# the account text of a `claude auth status --json` answer on stdin
DR_CLAUDE_ACCOUNT_JQ='
if .loggedIn != true then "not logged in"
elif (.apiProvider // "firstParty") != "firstParty" then "provider \(.apiProvider)"
else ([(.orgName // .organizationName // null), (.subscriptionType // null | if . then "(\(.))" else null end)] | map(select(.)) | join(" ")) as $o
  | ([(if $o == "" then "logged in (\(.authMethod // "unknown"))" else $o end), (.email // empty)] | join(", ")) end'

dr_claude_json() { # env assignments... -> the `claude auth status --json` answer of that Claude login
    env -u CLAUDE_CONFIG_DIR -u CLAUDE_CODE_USE_BEDROCK -u CLAUDE_CODE_USE_VERTEX "$@" claude auth status --json 2>/dev/null </dev/null
}
dr_claude_account() { # auth status JSON -> the account text of that Claude login
    jq -r "$DR_CLAUDE_ACCOUNT_JQ" <<<"$1" 2>/dev/null | head -1 | grep . || echo "status unknown"
}
dr_claude_org() { # auth status JSON -> its organization id, "" when it shows none
    jq -r '.orgId // .organizationId // .org_id // ""' <<<"$1" 2>/dev/null | head -1
}

dr_codex_account() { # codex home -> the login text, never a key
    local out
    out="$(CODEX_HOME="$1" codex login status 2>&1 </dev/null | grep -v '^WARNING' | head -3)"
    case "$out" in
        *"Not logged in"*) echo "not logged in" ;;
        *ChatGPT*) echo "ChatGPT login" ;;
        *"API key"*) echo "API key" ;;
        '') echo "status unknown" ;;
        *) head -1 <<<"$out" | dr_mask ;;
    esac
}

# DR_SEEN: the profile names printed so far. A name printed before gets -2, -3, ... so that each
# name tells one profile apart (setup writes the profile the user picks by name).
DR_SEEN=" "
# DR_DETECTED: the profiles found, a JSON list of {name, kind, selector, account, profile}, where
# profile is the entry setup writes to the rule file. DR_QUIET=1: collect only, print no line.
DR_DETECTED='[]' DR_QUIET=0
dr_row() { # name kind selector account profile-entry-JSON
    local n="$1" i=2 acct
    while case "$DR_SEEN" in *" $n "*) true ;; *) false ;; esac; do n="$1-$i"; i=$((i + 1)); done
    DR_SEEN="$DR_SEEN$n "
    acct="$(printf "%s" "$4" | dr_mask)"
    DR_DETECTED="$(jq -c --arg n "$n" --arg k "$2" --arg s "$3" --arg a "$acct" --argjson p "${5:-null}" \
        '. + [{name: $n, kind: $k, selector: $s, account: $a, profile: $p}]' <<<"$DR_DETECTED")"
    [ "$DR_QUIET" = 1 ] || printf "PROFILE %s | %s | %s | %s\n" "$n" "$2" "$3" "$acct"
}
dr_entry() { # kind env-JSON verify-JSON [args-JSON] -> a profile entry
    jq -cn --arg k "$1" --argjson e "$2" --argjson v "$3" --argjson a "${4:-[]}" \
        '{kind: $k, env: $e} + (if ($a | length) > 0 then {args: $a} else {} end) + {verify: ($v | with_entries(select(.value != ""))), may_handle: []}'
}
dr_claude_row() { # name selector env-JSON env assignments... : one Claude row from its auth status
    local n="$1" sel="$2" e="$3" j
    shift 3
    j="$(run_limit 20 dr_claude_json "$@")"
    dr_row "$n" claude "$sel" "$(dr_claude_account "$j")" \
        "$(dr_entry claude "$e" "$(jq -cn --arg o "$(dr_claude_org "$j")" '{check: "claude-auth", org_id: $o}')")"
}

dr_detect_claude() {
    local d n sel e v
    command -v claude >/dev/null 2>&1 || return 0
    if [ -f "$HOME/.claude.json" ] || [ -d "$HOME/.claude" ]; then
        dr_claude_row claude-default "normal login (~/.claude.json)" '{}'
    fi
    for d in "$HOME"/.claude-*; do
        [ -f "$d/.claude.json" ] || continue
        n="${d##*/.claude-}"
        case "$n" in '' | *[!A-Za-z0-9_-]*) continue ;; esac
        n="$(printf '%s' "$n" | tr 'A-Z_' 'a-z-')"
        # the names of the normal login and the shell's env rows stay theirs: the folder gets claude-dir-
        case "$n" in default | env | bedrock | vertex) n="dir-$n" ;; esac
        dr_claude_row "claude-$n" "CLAUDE_CONFIG_DIR=$(dr_tilde "$d")" "$(jq -cn --arg d "$(dr_tilde "$d")" '{CLAUDE_CONFIG_DIR: $d}')" CLAUDE_CONFIG_DIR="$d"
    done
    if [ -n "${CLAUDE_CONFIG_DIR:-}" ] && [ -d "$CLAUDE_CONFIG_DIR" ]; then
        case "$CLAUDE_CONFIG_DIR" in "$HOME"/.claude-* | "$HOME/.claude") ;; *)
            dr_claude_row claude-env "CLAUDE_CONFIG_DIR=$(dr_tilde "$CLAUDE_CONFIG_DIR")" \
                "$(jq -cn --arg d "$(dr_tilde "$CLAUDE_CONFIG_DIR")" '{CLAUDE_CONFIG_DIR: $d}')" CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR" ;;
        esac
    fi
    if [ "${CLAUDE_CODE_USE_BEDROCK:-}" = 1 ]; then
        sel="CLAUDE_CODE_USE_BEDROCK=1${AWS_PROFILE:+ AWS_PROFILE=$AWS_PROFILE}${AWS_REGION:+ AWS_REGION=$AWS_REGION}"
        e="$(jq -cn --arg p "${AWS_PROFILE:-}" --arg r "${AWS_REGION:-}" '{CLAUDE_CODE_USE_BEDROCK: "1", AWS_PROFILE: $p, AWS_REGION: $r} | with_entries(select(.value != ""))')"
        v="$(jq -cn --arg p "${AWS_PROFILE:-}" --arg r "${AWS_REGION:-}" '{check: "claude-bedrock", aws_profile: $p, region: $r}')"
        dr_row claude-bedrock claude "$sel" "$(dr_claude_account "$(run_limit 20 dr_claude_json CLAUDE_CODE_USE_BEDROCK=1)")" "$(dr_entry claude "$e" "$v")"
    fi
    if [ "${CLAUDE_CODE_USE_VERTEX:-}" = 1 ]; then
        sel="CLAUDE_CODE_USE_VERTEX=1${ANTHROPIC_VERTEX_PROJECT_ID:+ ANTHROPIC_VERTEX_PROJECT_ID=$ANTHROPIC_VERTEX_PROJECT_ID}${CLOUD_ML_REGION:+ CLOUD_ML_REGION=$CLOUD_ML_REGION}"
        e="$(jq -cn --arg p "${ANTHROPIC_VERTEX_PROJECT_ID:-}" --arg r "${CLOUD_ML_REGION:-}" '{CLAUDE_CODE_USE_VERTEX: "1", ANTHROPIC_VERTEX_PROJECT_ID: $p, CLOUD_ML_REGION: $r} | with_entries(select(.value != ""))')"
        v="$(jq -cn --arg p "${ANTHROPIC_VERTEX_PROJECT_ID:-}" --arg r "${CLOUD_ML_REGION:-}" '{check: "claude-vertex", project: $p, region: $r}')"
        dr_row claude-vertex claude "$sel" "$(dr_claude_account "$(run_limit 20 dr_claude_json CLAUDE_CODE_USE_VERTEX=1)")" "$(dr_entry claude "$e" "$v")"
    fi
}

dr_detect_codex() {
    local home acct f n names=" " e
    command -v codex >/dev/null 2>&1 || return 0
    home="${CODEX_HOME:-$HOME/.codex}"
    [ -d "$home" ] || return 0
    acct="$(run_limit 20 dr_codex_account "$home")"
    e="$(jq -cn --arg h "$(dr_tilde "$home")" '{CODEX_HOME: $h}')"
    dr_row codex codex "CODEX_HOME=$(dr_tilde "$home")" "$acct" "$(dr_entry codex "$e" '{"check":"codex-login"}')"
    # --profile NAME: $CODEX_HOME/NAME.config.toml (the current Codex), [profiles.NAME] in config.toml (older)
    for f in "$home"/*.config.toml; do
        [ -f "$f" ] || continue
        n="${f##*/}"; n="${n%.config.toml}"
        names="$names$n "
    done
    if [ -f "$home/config.toml" ]; then
        while IFS= read -r n; do names="$names$n "; done < <(sed -n -E 's/^[[:space:]]*\[profiles\.("?)([A-Za-z0-9_-]+)\1\][[:space:]]*$/\2/p' "$home/config.toml")
    fi
    for n in $(tr ' ' '\n' <<<"$names" | sort -u); do
        case "$n" in '' | *[!A-Za-z0-9_-]*) continue ;; esac
        dr_row "codex-$(printf '%s' "$n" | tr 'A-Z_' 'a-z-')" codex "CODEX_HOME=$(dr_tilde "$home") --profile $n" "$acct" \
            "$(dr_entry codex "$e" '{"check":"codex-login"}' "$(jq -cn --arg n "$n" '["--profile", $n]')")"
    done
}

# OpenCode providers. `opencode providers list` shows the stored credentials (and, in some versions,
# the providers it found in the environment). A provider whose credentials come from the environment
# or an SDK (Amazon Bedrock through an AWS profile, a cloud login) can be missing there, while
# `opencode models` lists its models. Each command runs for at most 30 s; no credential file is read.
dr_oc_names() { # the display names of `opencode providers list`, one per line
    local esc
    esc="$(printf '\033')"
    printf '%s\n' "$1" | grep -F '●' | sed -e "s/${esc}\[90m.*\$//" -e "s/${esc}\[[0-9;]*m//g" -e 's/^.*●[[:space:]]*//' -e 's/[[:space:]]*$//'
}
dr_oc_slug() { printf '%s' "$1" | tr 'A-Z ' 'a-z-' | tr -cd 'a-z0-9-'; }
# the provider ids of `opencode models` (lines provider/model), one per line, without opencode's own
# free models: they need no login, so they never count as the user's provider
dr_oc_model_providers() {
    run_limit 30 opencode models 2>/dev/null </dev/null | sed -n -E 's#^([a-z0-9][a-z0-9._-]*)/[^[:space:]]+[[:space:]]*$#\1#p' | grep -vx opencode | sort -u
}
dr_model_arg() { # profile entry JSON -> the model of its -m or --model arg, or nothing
    jq -r '(.args // []) as $a | [range(0; $a | length) | select($a[.] == "-m" or $a[.] == "--model") | $a[. + 1] // ""][0] // ""' <<<"$1"
}
# dr_aws_chain [PROFILE [REGION]]: 0 when the AWS credential chain of this env (or the named AWS
# profile) gives working credentials (aws sts get-caller-identity; its answer names the account, so it
# is dropped), 1 when it does not, 2 when the AWS CLI is missing or gave no answer in time
dr_aws_chain() {
    local rc
    command -v aws >/dev/null 2>&1 || return 2
    run_limit 20 aws sts get-caller-identity ${1:+--profile "$1"} ${2:+--region "$2"} >/dev/null 2>&1 </dev/null; rc=$?
    case "$rc" in 0) return 0 ;; 124) return 2 ;; *) return 1 ;; esac
}
# dr_jsonc: JSONC on stdin (opencode.json and opencode.jsonc allow // and /* */ comments and trailing
# commas) -> JSON on stdout: comments outside strings and trailing commas are dropped
dr_jsonc() {
    LC_ALL=C awk '{ s = s $0 "\n" }
END {
    n = length(s); out = ""; ws = ""; st = 0; comma = 0
    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (st == 1) { out = out c; if (c == "\\") { i++; out = out substr(s, i, 1) } else if (c == "\"") st = 0; continue }
        if (st == 2) { if (c == "\n") { st = 0; ws = ws c }; continue }
        if (st == 3) { if (c == "*" && substr(s, i + 1, 1) == "/") { i++; st = 0 }; continue }
        if (c == "/" && substr(s, i + 1, 1) == "/") { st = 2; i++; continue }
        if (c == "/" && substr(s, i + 1, 1) == "*") { st = 3; i++; continue }
        if (c == " " || c == "\t" || c == "\r" || c == "\n") { ws = ws c; continue }
        if (comma) { if (c != "}" && c != "]") out = out ","; comma = 0 }
        out = out ws; ws = ""
        if (c == ",") { comma = 1; continue }
        out = out c
        if (c == "\"") st = 1
    }
    printf "%s", out ws
}'
}
# dr_oc_bedrock_opt KEY: provider.amazon-bedrock.options.KEY (profile, region) of opencode's own config
# files, only that value: the global config ($XDG_CONFIG_HOME/opencode: config.json, opencode.json,
# opencode.jsonc), then OPENCODE_CONFIG, then the project's opencode.json and opencode.jsonc from the git
# root down to this folder; a later file wins. A value that is no plain name ({env:...}, {file:...}) is
# skipped. No credential or SSO cache file is read, and nothing is printed but the value.
dr_oc_bedrock_opt() {
    local k="$1" d f x v="" files="" dir="$PWD"
    d="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
    files="$d/config.json"$'\n'"$d/opencode.json"$'\n'"$d/opencode.jsonc"
    [ -z "${OPENCODE_CONFIG:-}" ] || files="$files"$'\n'"$OPENCODE_CONFIG"
    local proj=""
    while :; do
        proj="$dir/opencode.json"$'\n'"$dir/opencode.jsonc"${proj:+$'\n'"$proj"}
        { [ -e "$dir/.git" ] || [ "$dir" = / ] || [ -z "$dir" ]; } && break
        dir="${dir%/*}"; [ -n "$dir" ] || dir=/
    done
    [ -e "$dir/.git" ] || proj="$PWD/opencode.json"$'\n'"$PWD/opencode.jsonc"
    while IFS= read -r f; do
        [ -f "$f" ] && [ -r "$f" ] || continue
        x="$(dr_jsonc <"$f" | jq -r --arg k "$k" '.provider["amazon-bedrock"].options[$k] // empty | strings' 2>/dev/null)"
        case "$x" in '' | *[!A-Za-z0-9._@+=,/-]*) continue ;; esac
        v="$x"
    done <<<"$files"$'\n'"$proj"
    printf '%s' "$v"
}
# dr_oc_provider_result PROVIDER LOGGED-IN MODEL-PROVIDERS -> "RESULT<TAB>reason" for one provider id
dr_oc_provider_result() {
    local p="$1"
    if grep -qx -- "$p" <<<"$2"; then printf 'VERIFIED\tprovider %s is logged in\n' "$p"; return; fi
    if ! grep -qx -- "$p" <<<"$3"; then printf 'MISMATCH\tprovider %s is not logged in in opencode\n' "$p"; return; fi
    if [ "$p" = amazon-bedrock ]; then
        # no AWS_PROFILE in the env: opencode takes the AWS profile (and region) of its own config
        local ap=""
        [ -n "${AWS_PROFILE:-}" ] || ap="$(dr_oc_bedrock_opt profile)"
        if [ -n "$ap" ]; then
            dr_aws_chain "$ap" "$(dr_oc_bedrock_opt region)"
            case $? in
                0) printf 'VERIFIED\tprovider %s, credentials from the AWS profile in the opencode config\n' "$p" ;;
                1) printf 'MISMATCH\tprovider %s: the AWS profile in the opencode config gives no working credentials (log in with the AWS CLI again, for example aws sso login --profile with that profile)\n' "$p" ;;
                *) printf 'UNKNOWN\tprovider %s: the AWS CLI is missing or gave no answer, so the AWS profile in the opencode config is not checked\n' "$p" ;;
            esac
            return
        fi
        dr_aws_chain
        case $? in
            0) printf 'VERIFIED\tprovider %s, credentials from the AWS credential chain\n' "$p" ;;
            1) printf 'MISMATCH\tprovider %s: the AWS credential chain gives no working credentials (log in with the AWS CLI)\n' "$p" ;;
            *) printf 'UNKNOWN\tprovider %s: the AWS CLI is missing or gave no answer, so the credential chain is not checked\n' "$p" ;;
        esac
        return
    fi
    printf 'VERIFIED\tprovider %s has credentials from the environment\n' "$p"
}

dr_detect_opencode() {
    local out name slug found=0 seen=" " e='{}' sel=""
    command -v opencode >/dev/null 2>&1 || return 0
    out="$(run_limit 30 opencode providers list 2>/dev/null </dev/null)"
    while IFS= read -r name; do
        [ -n "$name" ] || continue
        slug="$(dr_oc_slug "$name")"
        [ -n "$slug" ] || continue
        dr_row "opencode-$slug" opencode "provider $name" "logged in" \
            "$(dr_entry opencode '{}' "$(jq -cn --arg p "$slug" '{check: "opencode-provider", provider: $p}')")"
        seen="$seen$slug " found=1
    done < <(dr_oc_names "$out")
    # a provider with credentials from the environment: AWS_PROFILE selects them, so the profile keeps it
    if [ -n "${AWS_PROFILE:-}" ]; then e="$(jq -cn --arg p "$AWS_PROFILE" '{AWS_PROFILE: $p}')" sel=", AWS_PROFILE=$AWS_PROFILE"; fi
    while IFS= read -r slug; do
        [ -n "$slug" ] || continue
        case "$seen" in *" $slug "*) continue ;; esac
        # Amazon Bedrock with no AWS_PROFILE: the AWS profile of opencode's own config (its name not printed)
        if [ "$slug" = amazon-bedrock ] && [ -z "${AWS_PROFILE:-}" ] && [ -n "$(dr_oc_bedrock_opt profile)" ]; then
            dr_row "opencode-$slug" opencode "provider $slug, AWS profile from the opencode config" "credentials from the opencode config" \
                "$(dr_entry opencode '{}' "$(jq -cn --arg p "$slug" '{check: "opencode-provider", provider: $p}')")"
            seen="$seen$slug " found=1
            continue
        fi
        dr_row "opencode-$slug" opencode "provider $slug$sel" "credentials from the environment" \
            "$(dr_entry opencode "$e" "$(jq -cn --arg p "$slug" '{check: "opencode-provider", provider: $p}')")"
        seen="$seen$slug " found=1
    done < <(dr_oc_model_providers)
    [ "$found" = 1 ] || dr_row opencode opencode "no provider" "not logged in" "$(dr_entry opencode '{}' '{"check":"opencode-provider"}')"
    # any provider opencode can use: offered here, chosen only by the user in the setup dialog
    dr_row opencode-any opencode "any provider$sel" "any provider opencode can use" \
        "$(dr_entry opencode "$e" '{"check":"opencode-provider","provider":"any"}')"
}

cmd_profiles() {
    local j
    case "${1:-}" in
        --detect)
            [ $# -eq 1 ] || usage "$USAGE"
            dr_detect_claude; dr_detect_codex; dr_detect_opencode
            return 0 ;;
        '') ;;
        *) usage "$USAGE" ;;
    esac
    dr_load
    [ "$DR_DOC" != null ] || { printf 'NO PROFILES: %s (state %s)\n' "$DR_REASON" "$DR_STATE"; return 3; }
    j="$(dr_status_json)" || die "could not build the status" 1
    jq -r --arg state "$DR_STATE" "$DR_PROFILE_LINES_JQ" <<<"$j"
}

# ---- writes: setup, mark, declare (phase 2) ----

DR_NAME_RE='^[a-z0-9][a-z0-9._-]*(/[a-z0-9][a-z0-9._-]*)*$'
dr_tty() { [ -t 0 ]; }

# The weakening changes from the confirmed rules $old to $new, one line each (references/data-rules.md,
# "Weakening changes"). $old null: the rules are not confirmed, so every change is one.
DR_WEAK_JQ='
def obj: if type == "object" then . else {} end;
def lst: if type == "array" then . else [] end;
def marked($d; $x): ((($d.marks.vendors // {})[$x] // {}) | obj | .tags | lst) + ((($d.marks.sources // {})[$x]) | lst) | unique;
if $old == null then "the rules are not confirmed (state \($state)): every change needs the typed line" else
  (if $old.answer != $new.answer then "answer \($old.answer) to \($new.answer)" else empty end),
  (if ($old.orchestrator // "blind") == "strict" and ($new.orchestrator // "blind") != "strict" then "orchestrator strict to blind" else empty end),
  (($new.profiles // {}) | obj | to_entries[] | .key as $n | (.value | obj) as $p | ((($old.profiles // {})[$n]) // null) as $o
    | ((($p.may_handle | lst) - (($o // {}) | obj | .may_handle | lst)) as $add
        | if ($add | length) > 0 then "profile \($n) may now handle \($add | join(","))" else empty end),
      (if $o != null and ((($p.may_handle | lst) | length) > 0 or ((($o | obj).may_handle | lst) | length) > 0)
          and ([$p.kind, $p.env, $p.args, $p.verify] != [($o | obj).kind, ($o | obj).env, ($o | obj).args, ($o | obj).verify])
       then "profile \($n): kind, env, args or verify changed" else empty end)),
  (($old.marks.sources // {}) | obj | to_entries[] | .key as $n
    | ((.value | lst) - ((($new.marks.sources // {})[$n]) | lst)) as $rm
    | if ($rm | length) > 0 then "source \($n) loses \($rm | join(","))" else empty end),
  (($old.marks.vendors // {}) | obj | to_entries[] | .key as $n | (.value | obj) as $ov | ((($new.marks.vendors // {})[$n]) | obj) as $nv
    | (((($ov.tags | lst) - ($nv.tags | lst))) as $rm | if ($rm | length) > 0 then "vendor \($n) loses \($rm | join(","))" else empty end),
      (("hosts", "mcp", "commands") as $k | ((($ov.match | obj)[$k] | lst) - (($nv.match | obj)[$k] | lst)) as $rm
        | if ($rm | length) > 0 then "vendor \($n): match.\($k) loses \($rm | join(","))" else empty end)),
  (("sources", "probes") as $k | (($new.declared // {}) | obj | .[$k] | obj) | to_entries[] | .key as $key | (.value | obj) as $e
    | (((($old.declared // {}) | obj | .[$k] | obj)[$key]) // null) as $o
    # an entry that reads none or a system with no mark lets the data out the same way
    | ($e.reads == "none" or (marked($new; $e.reads) | length) == 0) as $out
    | ($o != null and (($o | obj).reads == "none" or (marked($old; ($o | obj).reads) | length) == 0)) as $oout
    | if $out and ($o == null or ($oout | not) or ($o | obj).cmd_sha256 != $e.cmd_sha256)
      then (if $e.reads == "none" then "declared \($k) \($key) reads none" else "declared \($k) \($key) reads \($e.reads), which has no mark" end)
      elif $o != null and ($o | obj).reads != $e.reads and ((marked($old; ($o | obj).reads) - marked($new; $e.reads)) | length) > 0
      then "declared \($k) \($key) reads \($e.reads), with fewer tags than \(($o | obj).reads)"
      else empty end),
  ((($new.declared // {}) | obj | .releases | obj) | to_entries[] | .key as $key | (.value | obj) as $e
    | (((($old.declared // {}) | obj | .releases | obj)[$key]) // null) as $o
    | if $o == null then "declared releases \($key) is new"
      elif ($o | obj).vendor != $e.vendor or ($o | obj).read_sha256 != $e.read_sha256 then "declared releases \($key): vendor or read changed"
      elif ((($e.labels | lst) - (($o | obj).labels | lst)) | length) > 0 then "declared releases \($key) has new labels \((($e.labels | lst) - (($o | obj).labels | lst)) | join(","))"
      else empty end),
  # the allow-list of the sanitizer: a source that keeps a field more lets that field out
  ([(($old.sources // {}) | obj | keys[]), (($new.sources // {}) | obj | keys[])] | unique[] as $n
    | (keepfor($new; $n; "") - keepfor($old; $n; "")) as $add
    | if ($add | length) > 0 then "source \($n) keeps more fields: \($add | join(","))" else empty end)
end'

dr_weak_list() { # new-JSON -> the weakening changes from the confirmed rules (dr_load first)
    local old=null
    case "$DR_STATE" in none | protected) old="$DR_DOC" ;; esac
    jq -rn --argjson old "$old" --argjson new "$1" --arg state "$DR_STATE" --argjson bk "$DR_KEEP_BUILTIN" "$DR_KEEP_LIB$DR_WEAK_JQ"
    # a write upstream newly allowed (actions.<source>, "Protected writes") lets the orchestrator change a
    # marked system: weakening
    jq -rn --argjson old "$old" --argjson new "$1" '[($new.actions // {}) | to_entries[] | .key as $s | .value[] | . as $k
        | select(((($old // {}).actions // {})[$s] // []) | index($k) | not) | "action \($k) writes to \($s)"] | .[]'
    # a lifecycle's writes newly allowed, or allowed again for a changed file: weakening
    jq -rn --argjson old "$old" --argjson new "$1" '[($new.lifecycle_writes // {}) | to_entries[] | .key as $s | .value | to_entries[]
        | select(((($old // {}).lifecycle_writes // {})[$s] // {})[.key].sha != .value.sha) | "lifecycle \(.key) writes to \($s)"] | .[]'
}

dr_afk_on() { # 0 when AFK is on in any session of this user
    local f
    for f in "$(session_dir)"/*.yaml; do
        [ -f "$f" ] || continue
        [ "$(afk_json "$(path_base "$f" .yaml)" | jq -r '.state')" != on ] || return 0
    done
    return 1
}

dr_write() { # new-JSON via words: writes the rule file, confirmed with the content hash; mode 600
    local doc="$1" f dir tmp h want
    f="$(dr_file)" dir="${f%/*}"
    if ! mkdir -p "$dir" || ! chmod 700 "$dir"; then die "could not make $(dr_tilde "$dir")" 1; fi
    doc="$(jq -c 'del(.confirmed) | .version = 1' <<<"$doc")"
    h="$(dr_content_hash "$doc")"
    doc="$(jq -c --arg at "$(now)" --arg via "$2" --arg w "$3" --arg h "$h" \
        '{version, answer, orchestrator: (.orchestrator // "blind"), confirmed: {at: $at, via: $via, words: $w, hash: $h}} + del(.version, .answer, .orchestrator)' <<<"$doc")"
    tmp="$(mktemp "$dir/.data-rules.XXXXXX")" || die "could not write in $(dr_tilde "$dir")" 1
    chmod 600 "$tmp"
    if ! yq -P '.' <<<"$doc" >"$tmp" 2>/dev/null || ! mv -f "$tmp" "$f"; then rm -f "$tmp"; die "could not write $(dr_tilde "$f")" 1; fi
    want="$(jq -r '.answer' <<<"$doc")"
    dr_load
    [ "$DR_STATE" = "$want" ] || die "the saved rules read back as state $DR_STATE ($DR_REASON), not $want" 1
}

dr_ask() { # prompt -> DR_LINE, the line typed; the end of the input saves nothing more (DR_SAVED: setup saved the profiles)
    printf '%s' "$1"
    IFS= read -r DR_LINE && return 0
    if [ "${DR_SAVED:-0}" = 1 ]; then
        printf '\nNo input. The profiles are saved; no source or vendor is marked by this setup. Run data-rules.sh mark to mark them.\n'
    else
        printf '\nNo input. Nothing is saved.\n'
    fi
    exit 6
}

dr_need_confirmed() { # dr_load first: the rules must be confirmed before a change of them
    case "$DR_STATE" in none | protected) return 0 ;; esac
    printf 'NOT CONFIRMED: the data rules are not confirmed (state %s: %s). Run the setup in a terminal first: bash %s/data-rules.sh setup\n' "$DR_STATE" "$DR_REASON" "$HERE"
    exit 3
}

# dr_commit NEW LINE WORDS SUMMARY: save NEW. A weakening change needs LINE typed in a terminal. A
# stricter change needs no typed line in a terminal; with no terminal it needs WORDS (the user's
# words, recorded via chat), never under AFK. WORDS with a weakening change is refused.
dr_commit() {
    local new="$1" line="$2" words="$3" summary="$4" reasons
    reasons="$(dr_weak_list "$new")" || die "could not compare the rules" 1
    if [ -n "$reasons" ]; then
        printf '%s\n' "$reasons" | sed 's/^/WEAKENING /'
        if [ -n "$words" ] || ! dr_tty; then
            printf 'A weakening change needs the typed line in a terminal: run this command in a terminal, without --words. Nothing is saved.\n'
            exit 6
        fi
        printf 'To confirm, type this line exactly:\n%s\n' "$line"
        dr_ask "> "
        [ "$DR_LINE" = "$line" ] || { printf 'The text is not the same. Nothing is saved. Try again.\n'; exit 6; }
        dr_write "$new" terminal "$line"
    elif [ -z "$words" ] && dr_tty; then
        dr_write "$new" terminal "a stricter change in a terminal: $summary"
    else
        [ -n "$words" ] || { printf 'NO WORDS: with no terminal, give --words with the user'"'"'s own words for this change (%s). Nothing is saved.\n' "$summary"; exit 6; }
        ! dr_afk_on || { printf 'AFK: a change of the data rules through the chat waits for the user; AFK is on. Nothing is saved.\n'; exit 6; }
        dr_write "$new" chat "$words"
    fi
    printf 'Saved.\n'
}

dr_and() { # words... -> "a", "a and b", "a, b and c"
    case $# in 0) ;; 1) printf '%s' "$1" ;; *)
        local out="" i=1
        for w in "$@"; do
            if [ "$i" -eq 1 ]; then out="$w"; elif [ "$i" -eq $# ]; then out="$out and $w"; else out="$out, $w"; fi
            i=$((i + 1))
        done
        printf '%s' "$out" ;;
    esac
}
dr_tag_words() { # tags JSON -> "phi, pii and baa"
    local t
    # shellcheck disable=SC2046  # the tags are single words
    t="$(jq -r --argjson o "$DR_TAGS" '(. as $tt | [$o[] | select(. as $x | $tt | index($x))]) | .[]' <<<"$1" | tr '\n' ' ')"
    # shellcheck disable=SC2086
    dr_and $t
}
dr_tags_of_text() { # "phi pii", "phi,pii" or "all" -> the tags JSON; status 1 when a word is no tag
    local t out="[]"
    case "$1" in all | ALL) printf '%s\n' "$DR_TAGS"; return 0 ;; esac
    for t in $(printf '%s' "$1" | tr ',' ' '); do
        case "$t" in phi | pii | baa) out="$(jq -c --arg t "$t" '. + [$t] | unique' <<<"$out")" ;; *) return 1 ;; esac
    done
    [ "$out" != "[]" ] || return 1
    printf '%s\n' "$out"
}

cmd_weakening() { # weakening --new JSON: the weakening changes from the confirmed rules to JSON
    [ $# -eq 2 ] && [ "$1" = --new ] || usage "$USAGE"
    jq -e 'type == "object"' >/dev/null 2>&1 <<<"$2" || usage "$USAGE (--new is the rules as one JSON object)"
    dr_load
    dr_weak_list "$2"
}

cmd_mark() {
    local kind="" name="" tags="" tagsset=0 remove=0 words="" hosts="[]" mcps="[]" cmds="[]" new line cur b
    while [ $# -gt 0 ]; do
        case "$1" in
            --source | --vendor) need_value "$1" $#; [ -z "$kind" ] || usage "$USAGE (one mark per call)"; kind="${1#--}" name="$2"; shift 2 ;;
            --tags) need_value "$1" $#; tags="$2"; tagsset=1; shift 2 ;;
            --host) need_value "$1" $#; hosts="$(jq -c --arg v "$2" '. + [$v]' <<<"$hosts")"; shift 2 ;;
            --mcp) need_value "$1" $#; mcps="$(jq -c --arg v "$2" '. + [$v]' <<<"$mcps")"; shift 2 ;;
            --command) need_value "$1" $#; cmds="$(jq -c --arg v "$2" '. + [$v]' <<<"$cmds")"; shift 2 ;;
            --remove) remove=1; shift ;;
            --words) need_value "$1" $#; words="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$kind" ] || usage "$USAGE"
    [[ "$name" =~ $DR_NAME_RE ]] || usage "$USAGE (the name '$name' is not lower-case letters, digits and . _ - in parts split by /, each part starting with a letter or digit)"
    if [ "$remove" = 1 ]; then
        [ "$tagsset" = 0 ] && [ "$hosts$mcps$cmds" = "[][][]" ] || usage "$USAGE (--remove takes no --tags, --host, --mcp or --command)"
    else
        [ "$tagsset" = 1 ] || usage "$USAGE (a mark needs --tags)"
        tags="$(dr_parse_tags "$tags")" || exit 2
        [ "$tags" != "[]" ] || usage "$USAGE (a mark needs a tag)"
        [ "$kind" = vendor ] || [ "$hosts$mcps$cmds" = "[][][]" ] || usage "$USAGE (--host, --mcp and --command are for a vendor)"
    fi
    dr_load
    dr_need_confirmed
    if [ "$remove" = 1 ]; then
        cur="$(jq -c --arg k "${kind}s" --arg n "$name" '(.marks // {})[$k][$n] // null' <<<"$DR_DOC")"
        [ "$cur" != null ] || { printf 'NO MARK %s %s: nothing to remove\n' "$kind" "$name"; return 0; }
        new="$(jq -c --arg k "${kind}s" --arg n "$name" 'del(.marks[$k][$n])' <<<"$DR_DOC")"
        line="I confirm: remove the mark of $kind $name."
        dr_commit "$new" "$line" "$words" "remove the mark of $kind $name"
        return
    fi
    if [ "$kind" = source ]; then
        new="$(jq -c --arg n "$name" --argjson t "$tags" --argjson o "$DR_TAGS" \
            '.marks.sources[$n] = ((.marks.sources[$n] // []) + $t | unique | (. as $tt | [$o[] | select(. as $x | $tt | index($x))]))' <<<"$DR_DOC")"
    else
        b="$(jq -c --arg n "$name" '.[$n] // {}' <<<"$BUILTIN_VENDORS")"
        new="$(jq -c --arg n "$name" --argjson t "$tags" --argjson o "$DR_TAGS" --argjson b "$b" --argjson h "$hosts" --argjson m "$mcps" --argjson c "$cmds" '
            (.marks.vendors[$n] // {}) as $v
            | .marks.vendors[$n] = {tags: (($v.tags // []) + $t | unique | (. as $tt | [$o[] | select(. as $x | $tt | index($x))])),
                match: ({hosts: ((($v.match.hosts // []) + ($b.hosts // []) + $h) | unique), mcp: ((($v.match.mcp // []) + ($b.mcp // []) + $m) | unique),
                         commands: ((($v.match.commands // []) + ($b.commands // []) + $c) | unique)} | with_entries(select((.value | length) > 0)))}' <<<"$DR_DOC")"
    fi
    dr_commit "$new" "I confirm: mark $kind $name $(dr_tag_words "$tags")." "$words" "mark $kind $name $(jq -r 'join(",")' <<<"$tags")"
}

cmd_declare() {
    local kind="" key="" reads="" cmd="" cmdset=0 vendor="" labels="" read="" readset=0 words="" entry line new
    while [ $# -gt 0 ]; do
        case "$1" in
            --source | --probe | --release) need_value "$1" $#; [ -z "$kind" ] || usage "$USAGE (one declaration per call)"
                case "$1" in --source) kind=sources ;; --probe) kind=probes ;; --release) kind=releases ;; esac
                key="$2"; shift 2 ;;
            --reads) need_value "$1" $#; reads="$2"; shift 2 ;;
            --cmd) need_value "$1" $#; cmd="$2"; cmdset=1; shift 2 ;;
            --vendor) need_value "$1" $#; vendor="$2"; shift 2 ;;
            --labels) need_value "$1" $#; labels="$2"; shift 2 ;;
            --read) need_value "$1" $#; read="$2"; readset=1; shift 2 ;;
            --words) need_value "$1" $#; words="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$kind" ] || usage "$USAGE"
    [[ "$key" =~ $DR_NAME_RE ]] || usage "$USAGE (the key '$key' is not lower-case letters, digits and . _ - in parts split by /)"
    if [ "$kind" = releases ]; then
        [ -n "$vendor" ] && [ -n "$labels" ] && [ "$readset" = 1 ] && [ -z "$reads" ] && [ "$cmdset" = 0 ] || usage "$USAGE (a release needs --vendor, --labels and --read)"
        [[ "$vendor" =~ $DR_NAME_RE ]] || usage "$USAGE (the vendor '$vendor' is not a name)"
        labels="$(printf '%s' "$labels" | jq -Rc 'split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0)) | unique')"
        [ "$labels" != "[]" ] || usage "$USAGE (--labels gives no label)"
        entry="$(jq -cn --arg v "$vendor" --argjson l "$labels" --arg h "$(printf '%s' "$read" | dr_sha)" '{vendor: $v, labels: $l, read_sha256: $h}')"
        line="I confirm: $key may show $vendor numbers labelled $(jq -r 'join(", ")' <<<"$labels")."
    else
        [ -n "$reads" ] && [ "$cmdset" = 1 ] && [ -z "$vendor$labels" ] && [ "$readset" = 0 ] || usage "$USAGE (a source or probe needs --reads and --cmd)"
        [ "$reads" = none ] || [[ "$reads" =~ $DR_NAME_RE ]] || usage "$USAGE (--reads is none or a name)"
        entry="$(jq -cn --arg r "$reads" --arg h "$(printf '%s' "$cmd" | dr_sha)" '{reads: $r, cmd_sha256: $h}')"
        line="I confirm: $key reads $reads."
    fi
    dr_load
    dr_need_confirmed
    if [ "$kind" != releases ] && [ "$reads" != none ] \
        && jq -e --arg n "$reads" '(((.marks.vendors // {})[$n] // {}).tags // []) + ((.marks.sources // {})[$n] // []) | length == 0' >/dev/null <<<"$DR_DOC"; then
        printf 'NOT MARKED: %s has no mark in the data rules, so a declaration that reads it lets data out like --reads none. Use --reads none (a weakening change: the typed line in a terminal), or mark %s first. Nothing is saved.\n' "$reads" "$reads"
        exit 2
    fi
    new="$(jq -c --arg k "$kind" --arg key "$key" --argjson e "$entry" '.declared[$k][$key] = $e' <<<"$DR_DOC")"
    dr_commit "$new" "$line" "$words" "declare $kind $key"
}

# keep --source NAME (--fields a,b | --reset) [--words W]: the sanitizer's allow-list of a source.
# A list that keeps a field the old one did not (also --reset to a wider built-in list) is a weakening
# change: the typed line in a terminal. A narrower list is stricter.
cmd_keep() {
    local name="" fields="" fset=0 reset=0 words="" f list="[]" new line
    while [ $# -gt 0 ]; do
        case "$1" in
            --source) need_value "$1" $#; name="$2"; shift 2 ;;
            --fields) need_value "$1" $#; fields="$2"; fset=1; shift 2 ;;
            --reset) reset=1; shift ;;
            --words) need_value "$1" $#; words="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    [[ "$name" =~ $DR_NAME_RE ]] || usage "$USAGE (the name '$name' is not lower-case letters, digits and . _ - in parts split by /)"
    [ $((fset + reset)) -eq 1 ] || usage "$USAGE (keep takes --fields or --reset)"
    if [ "$fset" = 1 ]; then
        for f in $(printf '%s' "$fields" | tr ',' ' '); do
            [[ "$f" =~ ^[A-Za-z0-9_.-]+$ ]] || usage "$USAGE (the field '$f' is not a field name: letters, digits and . _ -)"
            ! jq -e --arg f "$f" 'index([$f]) != null' >/dev/null <<<"$DR_TEXT_FIELDS" || usage "$USAGE ($f is free text: it is always kept, through the placeholders, and is no keep field)"
            [ "$f" != children ] || usage "$USAGE (children are always sanitized as items, and are no keep field)"
            list="$(jq -c --arg f "$f" 'if index([$f]) then . else . + [$f] end' <<<"$list")"
        done
        [ "$list" != "[]" ] || usage "$USAGE (--fields gives no field)"
    fi
    dr_load
    dr_need_confirmed
    if [ "$reset" = 1 ]; then
        new="$(jq -c --arg n "$name" 'del(.sources[$n]) | if (.sources // {}) == {} then del(.sources) else . end' <<<"$DR_DOC")"
        line="I confirm: source $name keeps the default fields."
    else
        new="$(jq -c --arg n "$name" --argjson l "$list" '.sources[$n] = ((.sources[$n] // {}) + {keep: $l})' <<<"$DR_DOC")"
        line="I confirm: source $name keeps the fields $(jq -r 'join(", ")' <<<"$list")."
    fi
    dr_commit "$new" "$line" "$words" "keep of source $name"
}

# dr_mark_tags NAME [--vendor-too]: the tags of source NAME (and of each name it is under) in force, as
# JSON (dr_load first). --vendor-too adds the tags of vendor NAME: what a command source is declared to
# read (--reads) is a marked source or a marked vendor, as declare accepts both.
dr_mark_tags() {
    dr_status_json | jq -c --arg n "$1" --arg v "${2:-}" '.marks as $mk | $mk.sources as $m | ($n | split("/")) as $p
        | [range(1; ($p | length) + 1) as $i | $m[$p[:$i] | join("/")] // [] | .[]]
          + (if $v == "--vendor-too" then (($mk.vendors // {})[$n] // []) else [] end) | unique'
}

# sanitize --source NAME [--reads NAME]: JSON lines on stdin, one item each, sanitized on stdout.
# sanitize --text [--source NAME] [--own ID]...: lines of free text, through the placeholders.
# State none: a pass-through. State protected: a source with a mark (or the marked system a command
# source reads) is sanitized, any other passes. Missing or unconfirmed: every source is sanitized
# (fail closed). A line that is no JSON object is dropped; an item that cannot be sanitized too.
cmd_sanitize() {
    local name="" reads="" text=0 own="[]" tags keep o check=0
    while [ $# -gt 0 ]; do
        case "$1" in
            --source) need_value "$1" $#; name="$2"; shift 2 ;;
            --reads) need_value "$1" $#; reads="$2"; shift 2 ;;
            --text) text=1; shift ;;
            --check) check=1; shift ;;
            --own) need_value "$1" $#; own="$(jq -c --arg v "$2" '. + [$v] + [$v | match("[0-9]{6,}"; "g").string] | unique' <<<"$own")"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    # --check: the refusal check alone, in every state: exit 3 with one PROTECTED TEXT line per line
    # that still holds a PII shape (its kinds, never the value), else 0
    if [ "$check" = 1 ]; then dr_leak_scan; return; fi
    [ "$text" = 1 ] || [ -n "$name" ] || usage "$USAGE (sanitize needs --source, or --text)"
    for o in "$name" "$reads"; do
        [ -z "$o" ] || [ "$o" = none ] || [[ "$o" =~ $DR_NAME_RE ]] || usage "$USAGE (the name '$o' is not a source name)"
    done
    [ "$reads" != none ] || reads=""
    dr_load
    case "$DR_STATE" in
        none) cat; return 0 ;;
        protected)
            tags="$(jq -cn --argjson a "$(dr_mark_tags "${name:-none}")" --argjson b "$( [ -n "$reads" ] && dr_mark_tags "$reads" --vendor-too || echo '[]')" '$a + $b | unique')"
            [ "$tags" != "[]" ] || { cat; return 0; } ;;
    esac
    if [ "$text" = 1 ]; then
        jq -Rr --argjson own "$own" "$DR_SANITIZE_JQ"' scrub($own)'
        return
    fi
    keep="$(jq -cn --argjson d "$DR_DOC" --arg n "$name" --arg r "$reads" --argjson bk "$DR_KEEP_BUILTIN" "$DR_KEEP_LIB"' keepfor($d; $n; $r)')" || die "could not read the allow-list" 1
    # a dropped line is counted, never echoed: DROPPED on stderr (exit 0) when some lines are items,
    # NO ITEM LINE (exit 1) when none is, so a broken adapter fails the fetch instead of giving 0 items
    jq -nrR --argjson keep "$keep" --argjson txt "$DR_TEXT_FIELDS" "$DR_SANITIZE_JQ"'
        # the adapter'"'"'s workflow line (references/ingest.md, "The board"): the login'"'"'s handle only in a
        # handle shape, and each status name only when the placeholders leave it as it is
        def metasan: ._meta | objects
          | {_meta: {me: (.me | if type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$") then . else null end),
                     statuses: [(.statuses // [])[] | objects | select((.name | type) == "string" and (.name | scrub([])) == .name)
                                | {name, group: (.group | if IN("not-started", "active", "done", "closed") then . else null end),
                                   order: (.order | if type == "number" then . else null end)}]}};
        [inputs | select(test("\\S"))] as $l
        | [$l[] | (fromjson? // null) | objects
           | (if has("_meta") then (try (metasan | tojson) catch null) else (try (san($keep; $txt) | tojson) catch null) end) | select(. != null)] as $ok
        | ($l | length) as $n | ($n - ($ok | length)) as $bad
        | if $n > 0 and ($ok | length) == 0 then
            "NO ITEM LINE: \($n) line(s), none of them a JSON object the sanitizer could read (one item each line)\n" | halt_error(1)
          else $ok[], (if $bad > 0 then "DROPPED: \($bad) of \($n) line(s): no JSON object, or one the sanitizer could not read\n" | halt_error(0) else empty end) end'
}

# scrub [--json]: the free-text step on every line of stdin, in every state (the text of a marked monitor
# read, a finding, a stream of a marked lane). --json: each line that is JSON keeps its shape, every
# string in it through the placeholders; a line that is no JSON is scrubbed as text.
cmd_scrub() {
    local json=0
    while [ $# -gt 0 ]; do
        case "$1" in
            --json) json=1; shift ;;
            *) usage "$USAGE" ;;
        esac
    done
    if [ "$json" = 1 ]; then
        # keys and values, at every depth (walk is bottom up). Two keys that become one placeholder add
        # their values when both are numbers (a bar category, a series), else the last one stays
        jq -rR "$DR_SANITIZE_JQ"' def skeys: reduce to_entries[] as $e ({}; ($e.key | scrub([])) as $k
                | if (.[$k] | type) == "number" and ($e.value | type) == "number" then .[$k] += $e.value else .[$k] = $e.value end);
            . as $l | (try (fromjson | walk(if type == "string" then scrub([]) elif type == "object" then skeys else . end) | tojson) catch ($l | scrub([])))'
    else
        jq -rR "$DR_SANITIZE_JQ"' scrub([])'
    fi
}

# ---- leak guards (phase 6): text of a marked lane that leaves for git or GitHub ----

# The trailers a commit may carry with a name and an address: they are exempt from the leak scan.
DR_TRAILER_RE='(co-authored-by|signed-off-by|reviewed-by|acked-by|tested-by|helped-by):[^<\n]*<[^>\n]*>'

# stdin -> one "PROTECTED TEXT line N: <kinds>" line per line with a PII shape (the placeholders of
# scrub), trailers aside; never the value itself. Exit 3 when there is one, else 0.
dr_leak_scan() {
    local out
    out="$(jq -rnR --arg tr "$DR_TRAILER_RE" "$DR_SANITIZE_JQ"' [inputs] | to_entries[] | (.key + 1) as $n
        | (.value | gsub($tr; ""; "i")) as $l | ($l | scrub([])) as $s | select($s != $l)
        | "PROTECTED TEXT line \($n): \([$s | match("\\[[a-z][a-z ]*\\]"; "g") | .string] | unique | join(", ") | if . == "" then "a PII shape" else . end)"')" ||
        { echo "PROTECTED TEXT: the leak scan could not read the text"; return 3; }
    [ -z "$out" ] || { printf '%s\n' "$out"; return 3; }
}

# ldir lane -> 0 and the tags when the lane has a data mark
dr_lane_marked() { local t; t="$(dr_lane_tags "$1" "$2")"; [ -n "$t" ] && printf '%s\n' "$t"; }

# leak-check --lane L [--repo DIR]: stdin, a text of lane L (a commit message, a pull request body);
# exit 3 with its PROTECTED TEXT lines when L is marked and the text holds a PII shape
cmd_leak_check() {
    local repo="" lane="" ld tags
    while [ $# -gt 0 ]; do
        case "$1" in
            --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
            --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$lane" ] || usage "$USAGE"
    ld="$(lane_dir "${repo:-$(pwd)}")" || exit 2
    tags="$(dr_lane_marked "$ld" "$lane")" || { cat >/dev/null; echo "NO MARK $lane"; return 0; }
    dr_leak_scan || { echo "lane $lane is marked ($tags): write the item id, never its text" >&2; exit 3; }
    echo "CLEAN $lane ($tags)"
}

# strict-check [--repo DIR]: orchestrator: strict in the confirmed rules (state protected), and a lane of
# the repository is marked: exit 6 with STRICT when this chat's verified profile does not cover its tags
# (start.sh runs it before the session starts). Names no lane.
cmd_strict_check() {
    local repo="" ld need j cv miss who
    while [ $# -gt 0 ]; do
        case "$1" in
            --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    dr_load
    [ "$DR_STATE" = protected ] || return 0
    [ "$(jq -r '.orchestrator // "blind"' <<<"$DR_DOC")" = strict ] || return 0
    ld="$( (lane_dir "${repo:-$(pwd)}") 2>/dev/null)" || return 0
    need="$(dr_marked_tags "$ld")"
    [ -n "$need" ] || return 0
    j="$(dr_status_json)" || { echo "STRICT: the data rules could not be read"; exit 6; }
    cv="$(dr_session_covers "$j")"
    miss="$(dr_uncovered "$need" "$cv")"
    [ -n "$miss" ] || return 0
    who="${HERDR_GRAPH_PROFILE:-}"
    if [ -n "$who" ]; then who="the profile $who (not verified, or it may not handle $miss)"; else who="no verified profile"; fi
    echo "STRICT: this chat runs on $who. It may not handle protected data ($miss), and a lane of this repository is marked. Start the orchestrator with an allowed profile (orchestrator: strict in the data rules)."
    exit 6
}

# purge --repo DIR --lane L: the stored items of a stopped ingest lane go (ingest.sh purge)
cmd_purge() {
    local repo="" lane=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
            --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$lane" ] || usage "$USAGE"
    exec bash "$HERE/ingest.sh" purge --repo "${repo:-$(pwd)}" --lane "$lane"
}

# new-lane --lane NAME [--repo DIR] [--pattern P] [--why REASON] [--words WORDS] [--gate CMD] (--why, --words: as
# lane.sh new, sanitized as the task text; pattern hotfix needs the words): a lane from task text on stdin (in a
# terminal: lines up to one that holds only a dot, or the end of the input). Unless the rules are
# none, the text goes through the placeholders before anything is stored; the idea is its first line.
cmd_new_lane() {
    local repo="" lane="" pattern=pair gate="" why="" words="" text="" l san idea tmp out
    while [ $# -gt 0 ]; do
        case "$1" in
            --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
            --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
            --pattern) need_value "$1" $#; pattern="$2"; shift 2 ;;
            --gate) need_value "$1" $#; gate="$2"; shift 2 ;;
            --why) need_value "$1" $#; why="$2"; shift 2 ;;
            --words) need_value "$1" $#; words="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$lane" ] || usage "$USAGE (new-lane needs --lane)"
    if dr_tty; then printf 'Type the task. End with a line that holds only a dot.\n' >&2; fi
    while IFS= read -r l || [ -n "$l" ]; do
        if dr_tty && [ "$l" = . ]; then break; fi
        text="$text$l"$'\n'
    done
    [ -n "${text//[[:space:]]/}" ] || usage "$USAGE (new-lane reads the task text on stdin; it got none)"
    dr_load
    if [ "$DR_STATE" = none ]; then san="$text"
    else san="$(printf '%s' "$text" | jq -Rr "$DR_SANITIZE_JQ"' scrub([])')" || die "the sanitizer failed: nothing is stored" 1
        why="$(printf '%s' "$why" | jq -Rr "$DR_SANITIZE_JQ"' scrub([])')" || die "the sanitizer failed: nothing is stored" 1
        words="$(printf '%s' "$words" | jq -Rr "$DR_SANITIZE_JQ"' scrub([])')" || die "the sanitizer failed: nothing is stored" 1
    fi
    idea="$(printf '%s\n' "$san" | grep -v '^[[:space:]]*$' | head -1 | tr -d '\000-\037' | cut -c1-120)"
    tmp="$(mktemp -d)" || die "could not make a temporary folder" 1
    # shellcheck disable=SC2064  # the folder is fixed now
    trap "rm -rf '${tmp:?}'" EXIT
    {
        printf '# Task\n\nThe user typed this task through data-rules.sh new-lane.'
        [ "$DR_STATE" = none ] || printf ' It was sanitized before it was stored: typed placeholders such as [email], [phone] and [person] stand for personal data.'
        # one newline before >>> in every state: $(...) strips the last newline, the text of none keeps it
        printf '\n\n<<<\n%s\n>>>\n' "${san%$'\n'}"
    } >"$tmp/brief.md"
    out="$(bash "$HERE/lane.sh" new --repo "${repo:-$(pwd)}" --lane "$lane" --pattern "$pattern" --idea "$idea" --brief "$tmp/brief.md" --input epic=none \
        --why "${why:-the user typed the task through new-lane}" ${words:+--words "$words"} ${gate:+--gate "$gate"} 2>&1)" \
        || die "NOT CREATED: $(head -1 <<<"$out")" 6
    printf 'NEW LANE %s: %s\n' "$lane" "$idea"
}

# ---- setup: the terminal dialog ----

dr_profile_add() { # the add dialog: appends one profile to DR_LIST (a JSON list of {name, label, profile})
    local n k e="{}" kv chk extra v
    dr_ask "Name of the new profile (lower-case letters, digits and -): "; n="$DR_LINE"
    [[ "$n" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { printf 'That is not a profile name. No profile is added.\n'; return 0; }
    jq -e --arg n "$n" 'any(.[]; .name == $n)' >/dev/null <<<"$DR_LIST" && { printf 'The list has %s already. No profile is added.\n' "$n"; return 0; }
    dr_ask "Kind (claude, codex or opencode): "; k="$DR_LINE"
    case "$k" in claude | codex | opencode) ;; *) printf 'That is not a kind. No profile is added.\n'; return 0 ;; esac
    dr_ask "Environment that selects it, as KEY=VALUE separated by spaces, or none: "
    if [ "$DR_LINE" != none ] && [ -n "$DR_LINE" ]; then
        for kv in $DR_LINE; do
            case "$kv" in [A-Z_]*=*) e="$(jq -c --arg k "${kv%%=*}" --arg v "${kv#*=}" '.[$k] = $v' <<<"$e")" ;;
                *) printf 'That is not KEY=VALUE: %s. No profile is added.\n' "$kv"; return 0 ;; esac
        done
        ! looks_secret "$DR_LINE" || { printf 'That looks like a secret. Keys come only from the environment, never from this file. No profile is added.\n'; return 0; }
    fi
    case "$k" in claude) chk=claude-auth extra=org_id ;; codex) chk=codex-login extra="" ;; opencode) chk=opencode-provider extra=provider ;; esac
    v="$(jq -cn --arg c "$chk" '{check: $c}')"
    if [ "$k" = opencode ]; then
        dr_ask "The provider its verify check compares (an opencode provider id, or any for any provider opencode can use): "
        v="$(jq -c --arg x "$DR_LINE" '.provider = $x' <<<"$v")"
    elif [ -n "$extra" ]; then
        dr_ask "The $extra its verify check compares: "
        v="$(jq -c --arg k "$extra" --arg x "$DR_LINE" '.[$k] = $x' <<<"$v")"
    fi
    DR_LIST="$(jq -c --arg n "$n" --arg k "$k" --argjson p "$(dr_entry "$k" "$e" "$v")" '. + [{name: $n, label: "\($k), added by you", profile: $p}]' <<<"$DR_LIST")"
}

dr_print_list() {
    jq -r 'to_entries[] | "  \(.key + 1)  \(.value.name)  \(.value.label)"' <<<"$DR_LIST"
}

dr_setup_base() { # dr_load first: what new rules keep: marks (they only add), profiles, the orchestrator
    # mode; declarations only from confirmed rules (a hand-added one is not confirmed by the setup)
    jq -c --arg st "$DR_STATE" '(. // {}) | {version: 1, orchestrator: (.orchestrator // "blind"), profiles: (.profiles // {}), marks: (.marks // {})}
        + (if $st == "none" or $st == "protected" then {declared: (.declared // {})} else {} end)' <<<"$DR_DOC"
}

# setup --none --words W: the answer none from a chat (the strictest rules: no profile may handle a
# tag), with the user's words, recorded via chat; never under AFK. Over confirmed rules it keeps
# every mark and declaration: a change that drops one is refused.
dr_setup_none() {
    local words="$1" new lost
    [ -n "$words" ] || { printf 'NO WORDS: the chat setup needs --words with the user'"'"'s own answer (none). Nothing is saved.\n'; exit 6; }
    ! dr_afk_on || { printf 'AFK: a change of the data rules through the chat waits for the user; AFK is on. Nothing is saved.\n'; exit 6; }
    dr_load
    case "$DR_STATE" in none | protected) ;; *)
        [ "$(jq -r '[(. // {}).declared // {} | .[]? | objects | keys[]] | length' <<<"$DR_DOC" 2>/dev/null)" = 0 ] \
            || printf 'The declarations of the file are not confirmed, so they are not kept: declare them again.\n' ;;
    esac
    new="$(dr_setup_base | jq -c '.answer = "none" | .profiles |= map_values(.may_handle = [])')" || die "could not read the rules" 1
    case "$DR_STATE" in none | protected)
        # a change of answer to none is stricter; any other weakening change (a mark or a declaration lost) is not
        lost="$(dr_weak_list "$new" | grep -v '^answer ')" || true
        if [ -n "$lost" ]; then
            printf '%s\n' "$lost" | sed 's/^/WEAKENING /'
            printf 'The chat setup may not drop a mark or a declaration. Nothing is saved.\n'
            exit 6
        fi ;;
    esac
    dr_write "$new" chat "$words"
    printf 'Saved. Data rules: none.\n'
}

cmd_setup() {
    local base kept st new line tags picks n ok i w names others anys marks none=0 words="" wset=0
    while [ $# -gt 0 ]; do
        case "$1" in
            --none) none=1; shift ;;
            --words) need_value "$1" $#; words="$2"; wset=1; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    if [ "$none" = 1 ]; then dr_setup_none "$words"; return 0; fi
    if [ "$wset" = 1 ]; then
        printf 'WEAKENING a setup from a chat that may let a profile handle protected data\n'
        printf 'A chat answers the setup only with none: data-rules.sh setup --none --words W. A setup that lets any profile handle protected data runs only in a terminal: bash %s/data-rules.sh setup. Nothing is saved.\n' "$HERE"
        exit 6
    fi
    dr_tty || { printf 'NOT A TERMINAL: setup runs only in a terminal (a Herdr popup pane or your own terminal): bash %s/data-rules.sh setup. The answer none may come from a chat: setup --none --words W. Nothing is saved.\n' "$HERE"; exit 6; }
    dr_load
    st="$DR_STATE"
    base="$(dr_setup_base)"
    kept="$(jq -r 'if (.declared // {} | [.[]? | objects | keys[]] | length) > 0 then "kept" else "" end' <<<"$DR_DOC" 2>/dev/null)"
    printf 'Data rules for this computer.\nThis setting is for this computer only. It is not in any repository.\n'
    [ -z "$kept" ] || case "$st" in none | protected) ;; *) printf 'The declarations of the file are not confirmed, so they are not kept: declare them again.\n' ;; esac
    printf '\nDo you handle PHI or PII, or must some tasks use a specific agent because of a BAA?\n'
    while :; do
        dr_ask "Type yes or no: "
        case "$DR_LINE" in yes | no) break ;; esac
    done
    if [ "$DR_LINE" = no ]; then
        printf '\nYou answered: no. No agent on this computer may handle PHI or PII.\n'
        dr_ask "To confirm, type: none
> "
        [ "$DR_LINE" = none ] || { printf 'The text is not the same. Nothing is saved. Try again.\n'; exit 6; }
        new="$(jq -c '.answer = "none" | .profiles |= map_values(.may_handle = [])' <<<"$base")"
        dr_write "$new" terminal none
        printf 'Saved. Data rules: none.\n'
        return 0
    fi
    # the profiles: the ones found on this computer, then the file's others
    DR_QUIET=1
    dr_detect_claude; dr_detect_codex; dr_detect_opencode
    DR_LIST="$(jq -c --argjson d "$DR_DETECTED" '(.profiles // {}) as $f
        | [$d[] | select(.profile != null) | {name, label: "\(.kind), \(.selector), account: \(.account)", profile: ($f[.name] // .profile)}] as $l
        | $l + [$f | to_entries[] | select(.key as $k | $l | all(.name != $k)) | {name: .key, label: "\(.value.kind), from the rule file", profile: .value}]' <<<"$base")"
    printf '\nI found these agent profiles on this computer:\n'
    dr_print_list
    printf 'To add a profile that is not in the list, type: add\n\n'
    i=0
    while :; do
        i=$((i + 1)); [ "$i" -le 10 ] || { printf 'No answer. Nothing is saved.\n'; exit 6; }
        dr_ask "Which profiles may handle protected data? Type the numbers, for example 2 3: "
        if [ "$DR_LINE" = add ]; then dr_profile_add; dr_print_list; continue; fi
        n="$(jq 'length' <<<"$DR_LIST")" picks="[]" ok=1
        for w in $(printf '%s' "$DR_LINE" | tr ',' ' '); do
            case "$w" in '' | *[!0-9]*) ok=0 ;; *) if [ "$w" -ge 1 ] && [ "$w" -le "$n" ]; then picks="$(jq -c --argjson i "$((w - 1))" '. + [$i] | unique' <<<"$picks")"; else ok=0; fi ;; esac
        done
        [ "$ok" = 1 ] && [ "$picks" != "[]" ] && break
        printf 'Type numbers from the list, or add.\n'
    done
    i=0
    while :; do
        i=$((i + 1)); [ "$i" -le 10 ] || { printf 'No answer. Nothing is saved.\n'; exit 6; }
        dr_ask "Which kinds of data may they handle? Type phi, pii, baa, or all: "
        tags="$(dr_tags_of_text "$DR_LINE")" && break
        printf 'Type phi, pii, baa, or all.\n'
    done
    names="$(jq -r --argjson p "$picks" '[to_entries[] | select(.key as $k | $p | index($k)) | .value.name] | .[]' <<<"$DR_LIST" | tr '\n' ' ')"
    others="$(jq -r --argjson p "$picks" '[to_entries[] | select(.key as $k | $p | index($k) | not) | .value.name] | join(", ")' <<<"$DR_LIST")"
    printf '\nSummary:\n'
    # shellcheck disable=SC2086  # profile names are single words
    printf '  May handle %s data: %s.\n' "$(dr_tag_words "$tags")" "$(printf '%s' "$names" | sed 's/ $//; s/ /, /g')"
    [ -z "$others" ] || printf '  May not handle protected data: %s.\n' "$others"
    # a profile with provider any runs on whatever provider opencode can use: the typed line names it
    anys="$(jq -r --argjson p "$picks" '[to_entries[] | select(.key as $k | $p | index($k))
        | select(.value.profile.kind == "opencode" and .value.profile.verify.provider == "any") | .value.name] | .[]' <<<"$DR_LIST" | tr '\n' ' ')"
    # shellcheck disable=SC2086
    [ -z "$anys" ] || printf '  %s may run on any provider opencode can use.\n' "$(dr_and $anys)"
    printf '  Tasks from a protected source or vendor start only on the allowed profiles.\n  If no allowed profile can start, the task waits and asks you.\n\n'
    # shellcheck disable=SC2086
    line="I confirm: $(dr_and $names) may handle $(dr_tag_words "$tags") data."
    # shellcheck disable=SC2086
    [ -z "$anys" ] || line="${line%.}, $(dr_and $anys) on any provider."
    printf 'To confirm, type this line exactly:\n%s\n' "$line"
    dr_ask "> "
    [ "$DR_LINE" = "$line" ] || { printf 'The text is not the same. Nothing is saved. Try again.\n'; exit 6; }
    new="$(jq -c --argjson l "$DR_LIST" --argjson p "$picks" --argjson t "$tags" \
        '.answer = "protected" | .profiles = ($l | to_entries | map({key: .value.name, value: (.value.profile + {may_handle: (if (.key as $k | $p | index($k)) then $t else [] end)})}) | from_entries)' <<<"$base")"
    dr_write "$new" terminal "$line"
    DR_SAVED=1
    printf 'Saved.\n\nNext: mark your protected sources and vendors.\n'
    marks="$DR_DOC"
    dr_setup_marks source "clickup, jira, github, other, none" " clickup jira github "
    dr_setup_marks vendor "datadog, sentry, other, none" " datadog sentry "
    if [ "$marks" != "$DR_DOC" ]; then dr_write "$marks" terminal "$line"; fi
    printf 'Saved. Run "data-rules.sh status" to see the rules.\n'
}

dr_setup_marks() { # kind offer known: asks for the marked names; adds them to $marks with $tags
    local kind="$1" w n h m b i=0 ok
    while :; do
        i=$((i + 1)); [ "$i" -le 10 ] || return 0
        if [ "$kind" = source ]; then dr_ask "Which sources have protected data? ($2): "; else dr_ask "Which vendors have protected data? ($2): "; fi
        ok=1
        for w in $(printf '%s' "$DR_LINE" | tr ',' ' '); do case "$3 other none " in *" $w "*) ;; *) ok=0 ;; esac; done
        [ "$ok" = 1 ] && break
        printf 'Type names from the list, other, or none.\n'
    done
    for w in $(printf '%s' "$DR_LINE" | tr ',' ' '); do
        n="$w" h="[]" m="[]"
        case "$w" in none) continue ;; other)
            dr_ask "Name of the other $kind: "; n="$DR_LINE"
            [[ "$n" =~ $DR_NAME_RE ]] || { printf 'That is not a name (lower-case letters, digits and . _ -). It is not marked.\n'; continue; }
            if [ "$kind" = vendor ]; then
                dr_ask "Hosts of $n, separated by spaces: "; h="$(printf '%s' "$DR_LINE" | jq -Rc 'split(" ") | map(select(length > 0))')"
                dr_ask "MCP server names of $n, separated by spaces, or none: "
                [ "$DR_LINE" = none ] || m="$(printf '%s' "$DR_LINE" | jq -Rc 'split(" ") | map(select(length > 0))')"
            fi ;;
        esac
        if [ "$kind" = source ]; then
            marks="$(jq -c --arg n "$n" --argjson t "$tags" '.marks.sources[$n] = ((.marks.sources[$n] // []) + $t | unique)' <<<"$marks")"
        else
            b="$(jq -c --arg n "$n" '.[$n] // {}' <<<"$BUILTIN_VENDORS")"
            marks="$(jq -c --arg n "$n" --argjson t "$tags" --argjson b "$b" --argjson h "$h" --argjson m "$m" '(.marks.vendors[$n] // {}) as $v
                | .marks.vendors[$n] = {tags: (($v.tags // []) + $t | unique),
                    match: ({hosts: ((($v.match.hosts // []) + ($b.hosts // []) + $h) | unique), mcp: ((($v.match.mcp // []) + ($b.mcp // []) + $m) | unique),
                             commands: ((($v.match.commands // []) + ($b.commands // [])) | unique)} | with_entries(select((.value | length) > 0)))}' <<<"$marks")"
        fi
    done
}

# ---- guard: the tool guard of every session (rules 3, 4 and 5 of references/data-rules.md) ----

# The hook input -> {kind, text, tool, paths}: kind write, shell, web, mcp or other; paths, the files a
# write tool names (file_path, filePath, path, notebook_path, and a patch's Add File, Update File,
# Delete File and Move to lines). OpenCode names its MCP
# tools <server>_<tool>: any tool not in its own list counts as MCP there.
DR_GUARD_CLASSIFY_JQ='
(.tool_name // .tool // "") as $t | (.tool_input // .args // {}) as $i | ($t | ascii_downcase) as $l
| {tool: $t, cwd: (.cwd // .directory // ""),
   kind: (if ($l | test("^(write|edit|multiedit|notebookedit|apply_patch|patch|str_replace_editor|create_file)$")) then "write"
          elif ($l | test("^(bash|shell|exec_command|local_shell|unified_exec|container\\.exec)$")) then "shell"
          elif ($l | test("^(webfetch|websearch|web_search|web_fetch|fetch)$")) then "web"
          elif ($l | startswith("mcp__")) then "mcp"
          elif ($l | test("^(read|grep|glob|ls|list|notebookread|view|view_image)$")) then "read"
          elif $client == "opencode" and ($l | test("^(read|glob|grep|list|todowrite|todoread|task|question|skill|lsp|invalid|multiedit|codesearch)$") | not) then "mcp"
          else "other" end),
   text: (if ($l | test("^(bash|shell|exec_command|local_shell|unified_exec|container\\.exec)$"))
          then ([($i.command // $i.cmd // "")] | flatten | map(tostring) | join(" ")) else ($i | tostring) end),
   paths: ([$i | objects | (.file_path, .filePath, .path, .notebook_path) | strings]
           + (if ($l | test("^(glob|ls|list)$")) then [$i | objects | .pattern | strings] else [] end)
           + [$i | .. | strings | match("(?m)^\\*\\*\\* (Add File|Update File|Delete File|Move to): *(.+?)[ \\r]*$"; "g") | .captures[1].string]),
   roots: (if ($l | test("^(glob)$")) then
             [($i | objects | .path // "" | strings) as $b | ($i | objects | .pattern // "" | strings) as $q
              | if ($q | startswith("/")) or $b == "" then $q else "\($b)/\($q)" end] + [$i | objects | .path // empty | strings]
           else [$i | objects | (.file_path, .filePath, .path, .notebook_path) | strings] end | map(select(length > 0)))}'

dr_deny() { # message: the guard denies the call (exit 2: Claude Code and Codex block it; OpenCode throws)
    printf 'DENIED by data rules: %s\n' "$1" >&2
    exit 2
}

dr_session_covers() { # the tags the session's verified profile covers, as JSON ("[]" when none)
    local p="${HERDR_GRAPH_PROFILE:-}" vf="${HERDR_GRAPH_VERIFY_FILE:-}" v=""
    [ "$DR_STATE" = protected ] && [ -n "$p" ] && [ -n "$vf" ] && [ -f "$vf" ] || { echo '[]'; return; }
    # the started agent's own verify check writes this file (phase 3): {"result": "VERIFIED", "profile": P}
    v="$(jq -r 'select(.result == "VERIFIED") | .profile // ""' "$vf" 2>/dev/null)"
    [ "$v" = "$p" ] || { echo '[]'; return; }
    jq -c --arg p "$p" '[.profiles[] | select(.name == $p and .allowed) | .may_handle[]]' <<<"$1"
}

dr_resolve() { # path -> the path with each link followed, in a real folder (old macOS has no readlink -f)
    local p="$1" n=0 l d
    while [ -L "$p" ] && [ "$n" -lt 40 ]; do
        l="$(readlink "$p")" || return 1
        case "$l" in /*) p="$l" ;; *) p="$(dirname "$p")/$l" ;; esac
        n=$((n + 1))
    done
    # a folder that does not exist yet keeps the path as written
    d="$(cd "$(dirname "$p")" 2>/dev/null && pwd -P)" || d="$(dirname "$p")"
    printf '%s/%s\n' "$d" "${p##*/}"
}
dr_lower() { printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]'; }
# path -> its file name in lower case, in the form Win32 opens: no trailing dots or spaces, no ::$DATA
dr_base() {
    local n
    n="$(dr_lower "${1##*/}")"
    n="${n%::\$data}"
    while [[ "$n" == *[.\ ] ]]; do n="${n%?}"; done
    printf '%s\n' "$n"
}
# path -> 0 when it is the rule file: by its name, also after its links, or its real path. In any
# case: on a disk that ignores case (macOS, Windows drives) DATA-RULES.yaml is the rule file. A
# Windows path (C:\Users\me\...) counts with its backslashes read as /.
dr_is_rule_file() {
    local p="$1" a
    p="${p//\\//}"
    if command -v cygpath >/dev/null 2>&1; then p="$(cygpath -u "$p" 2>/dev/null || printf '%s' "$p")"; fi
    case "$p" in \~/*) p="$HOME/${p#\~/}" ;; esac
    case "$(dr_base "$p")" in data-rules.yaml) return 0 ;; esac
    a="$(dr_resolve "$p")" || return 1
    case "$(dr_base "$a")" in data-rules.yaml) return 0 ;; esac
    [ "$(dr_lower "$a")" = "$(dr_lower "$(dr_resolve "$(dr_file)")")" ]
}

# jq ARGS... under a time limit of DR_PARSE_LIMIT seconds (timeout or gtimeout, when one is on the
# PATH): the guard parses a call twice (the pty rule, then rule 4), so both end before the 20 s hook
# limit. A jq that ends at the limit fails, and the guard denies the call: a hook that times out lets
# the call run.
DR_PARSE_LIMIT=8
dr_parse_jq() {
    if command -v timeout >/dev/null 2>&1; then timeout "$DR_PARSE_LIMIT" jq "$@"
    elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$DR_PARSE_LIMIT" jq "$@"
    else jq "$@"; fi
}

# Rule 5 for a shell call that runs data-rules.sh (references/data-rules.md, "The tool guard"), on the
# text without quotes and backslashes: under a pty wrapper it is denied in every case (a pty looks
# like the user's terminal to the script, so it could type the line); setup anywhere after it is
# denied; mark or declare anywhere after it is denied unless its own part of the call (split at
# | ; & and $( ) carries --words after data-rules.
# text -> 0 when a part of it runs a pty wrapper (ptyhit in DR_MATCH_LIB): behind every prefix that
# "The command word" skips, script, expect, unbuffer, empty, zpty, socat or ptyexec, or an interpreter
# (python, perl, ruby, node) whose part names pty, pexpect or ptyprocess. When jq cannot answer, the call
# is denied (the guard denies more, never less).
dr_pty_call() {
    local r
    r="$(dr_parse_jq -rn --arg text "$1" "$DR_MATCH_LIB"' ptyhit($text)' 2>/dev/null)" \
        || dr_deny "the guard could not read this call in time, so it may not run."
    [ "$r" != false ]
}

# norm -> 0 when the call is the chat setup of the answer none: no variable, command substitution or
# eval, and each part (split at | ; & and brackets) that holds the word setup runs data-rules with
# setup, --none and --words after it. The pty rule runs before this.
dr_chat_setup() {
    local seg rest found=0 b='[^A-Za-z0-9_-]' s='(^|[[:space:]])' e='([[:space:]]|$)'
    local dr='(^|[^A-Za-z0-9_.-])data-rules(\.sh)?($|[^A-Za-z0-9_.-])'
    case "$1" in *'$'* | *'`'*) return 1 ;; esac
    ! [[ "$1" =~ (^|$b)eval($|$b) ]] || return 1
    # shellcheck disable=SC2020  # tr: each of the seven characters becomes a new line
    while IFS= read -r seg; do
        [[ "$seg" =~ (^|$b)setup($|$b) ]] || continue
        [[ "$seg" =~ $dr ]] || return 1
        rest="${seg#*data-rules}"
        [[ "$rest" =~ ${s}setup$e ]] && [[ "$rest" =~ ${s}--none$e ]] && [[ "$rest" =~ ${s}--words$e ]] || return 1
        found=1
    done < <(printf '%s\n' "$1" | tr '|;&(){}' '\n\n\n\n\n\n\n')
    [ "$found" = 1 ]
}

# text -> the text without the bodies of quoted heredocs (<<'D' or <<"D": no expansion) that a line
# of its own, cat >FILE, cat >>FILE or tee [-a] FILE, writes to a file: that body is text, not a call.
# A heredoc with no end line, or any other heredoc, stays as it is.
dr_strip_heredocs() {
    local line out="" d="" f='[A-Za-z0-9_./~+@%:,=-]+' h r1 r2 r3 x
    h="<<-?[[:space:]]*('[A-Za-z_][A-Za-z0-9_]*'|\"[A-Za-z_][A-Za-z0-9_]*\")"
    r1="^[[:space:]]*cat[[:space:]]*>>?[[:space:]]*${f}[[:space:]]*${h}[[:space:]]*\$"
    r2="^[[:space:]]*cat[[:space:]]*${h}[[:space:]]*>>?[[:space:]]*${f}[[:space:]]*\$"
    r3="^[[:space:]]*tee[[:space:]]+(-a[[:space:]]+)?${f}[[:space:]]*${h}[[:space:]]*(>[[:space:]]*/dev/null[[:space:]]*)?\$"
    while IFS= read -r line || [ -n "$line" ]; do
        if [ -n "$d" ]; then
            x="$line"
            while [[ "$x" == $'\t'* ]]; do x="${x#?}"; done
            [ "$x" != "$d" ] || { d=""; out="$out$line"$'\n'; }
            continue
        fi
        out="$out$line"$'\n'
        if [[ "$line" =~ $r1 ]] || [[ "$line" =~ $r2 ]] || [[ "$line" =~ $r3 ]]; then
            d="${line#*<<}" d="${d#-}"
            while [[ "$d" == [[:space:]]* ]]; do d="${d#?}"; done
            d="${d#?}" d="${d%%[\'\"]*}"
        fi
    done <<<"$1"
    # no end line: the body may be a call after all
    if [ -n "$d" ]; then printf '%s' "$1"; else printf '%s' "${out%$'\n'}"; fi
}

# dr_lane_agent: true in a lane agent's session. The engine starts every lane agent with the mark
# HERDR_GRAPH_LANE_AGENT=1 (fetch.sh and reopen.sh too); an agent with a profile also has a verify file
dr_lane_agent() { [ -n "${HERDR_GRAPH_VERIFY_FILE:-}" ] || [ "${HERDR_GRAPH_LANE_AGENT:-}" = 1 ]; }
# dr_refuse_lane_agent CMD: the second check behind the guard: a lane agent's allow, deny, allow-fetch
# or handoff exits 6
dr_refuse_lane_agent() {
    ! dr_lane_agent || { printf 'LANE AGENT: a lane agent never runs data-rules.sh %s: the user decides a data request, and the engine hands it over.\n' "$1"; exit 6; }
}

# dr_guard_lane_agent CALL: the data-request writes a lane agent never runs, whatever names data-rules:
# a state write of a request (lane.sh data-request), a fetch step (fetch.sh with a subcommand), and a
# call that clears or sets the lane-agent mark (env -u, unset, an assignment)
dr_guard_lane_agent() {
    local norm seg m="a lane agent never writes a data request's state or runs its fetch: the user decides it, and the engine runs the fetch."
    dr_lane_agent || return 0
    norm="$(printf '%s' "$1" | tr -d "'\"\\\\")"
    case "$norm" in *HERDR_GRAPH_LANE_AGENT*)
        [[ ! "$norm" =~ (-u[[:space:]]*|--unset[=[:space:]]+|unset[[:space:]]+([^[:space:]]+[[:space:]]+)*)HERDR_GRAPH_LANE_AGENT ]] || dr_deny "a lane agent may not clear its lane-agent mark."
        [[ ! "$norm" =~ HERDR_GRAPH_LANE_AGENT= ]] || dr_deny "a lane agent may not set its lane-agent mark." ;;
    esac
    case "$norm" in *HERDR_GRAPH_DR_INTERNAL=*) dr_deny "$m" ;; esac
    # shellcheck disable=SC2020  # tr: each of the seven characters becomes a new line
    while IFS= read -r seg; do
        [[ ! "$seg" =~ (^|[^A-Za-z0-9_.-])lane(\.sh)?[[:space:]]+data-request($|[^A-Za-z0-9_-]) ]] || dr_deny "$m"
        [[ ! "$seg" =~ (^|[^A-Za-z0-9_.-])fetch\.sh[[:space:]]+(start|handoff|deliver|tick)($|[^A-Za-z0-9_-]) ]] || dr_deny "$m"
    done < <(printf '%s\n' "$norm" | tr '|;&`()$' '\n\n\n\n\n\n\n')
}

dr_guard_writes() {
    local norm seg rest seen=0 b='[^A-Za-z0-9_-]'
    local dr='(^|[^A-Za-z0-9_.-])data-rules(\.sh)?($|[^A-Za-z0-9_.-])'
    norm="$(printf '%s' "$1" | tr -d "'\"\\\\")"
    if ! [[ "$norm" =~ $dr ]]; then
        # no literal name: the guard cannot read a name built by the shell, so a pty wrapper with a
        # variable, a command substitution or eval may be data-rules.sh under another spelling
        if dr_pty_call "$norm" && { [[ "$norm" == *'$'* ]] || [[ "$norm" == *'`'* ]] || [[ "$norm" =~ (^|$b)eval($|$b) ]]; }; then
            dr_deny "a pty wrapper with a variable, a command substitution or eval may not run: the guard cannot see whether it runs data-rules.sh, and only the user types its confirmation."
        fi
        return 0
    fi
    if [[ "$norm" =~ (^|$b)(script|expect|unbuffer|empty|zpty|socat|pty|openpty|forkpty|ptyprocess|pexpect)($|$b) ]]; then
        dr_deny "data-rules.sh under a pty wrapper may not run: a pty looks like the user's terminal, and only the user types the confirmation."
    fi
    if [[ "$norm" =~ data-rules(\.sh)?([^A-Za-z0-9_.-]|[^A-Za-z0-9_.-].*$b)setup($|$b) ]] && ! dr_chat_setup "$norm"; then
        dr_deny "the setup of the data rules runs in the user's own terminal, never through an agent. Only the answer none may come from the chat: data-rules.sh setup --none --words \"<the user's words>\"."
    fi
    # shellcheck disable=SC2020  # tr: each of the seven characters becomes a new line
    while IFS= read -r seg; do
        rest="$seg"
        if [[ "$seg" =~ $dr ]]; then seen=1; rest="${seg#*data-rules}"; fi
        [ "$seen" = 1 ] || continue
        if [[ "$rest" =~ (^|$b)(mark|declare)($|$b) ]] && ! [[ "$rest" =~ (^|[[:space:]])--words([[:space:]]|=|$) ]]; then
            dr_deny "an agent changes the data rules only with the user's own words (--words), and only to make them stricter."
        fi
        # data requests: only the user decides one (the orchestrator relays their words); a lane agent
        # (dr_lane_agent) never allows, denies, sets a standing rule or hands over. Only the subcommand
        # (the first word after the name) counts, never a word inside a value (--what "the allow list")
        if [[ "$rest" =~ ^(\.sh)?[[:space:]]+(allow|deny|allow-fetch|handoff)([[:space:]]|$) ]]; then
            ! dr_lane_agent ||
                dr_deny "a lane agent never decides or hands over a data request: the user decides it, and the orchestrator hands it over."
            [[ "${BASH_REMATCH[2]}" == handoff ]] || [[ "$rest" =~ (^|[[:space:]])--words([[:space:]]|=|$) ]] ||
                dr_deny "a data request is decided only with the user's own words (--words)."
        fi
    done < <(printf '%s\n' "$norm" | tr '|;&`()$' '\n\n\n\n\n\n\n')
}

# ---- guard rules 1 and 2 (phase 6): the protected folder and the panes of a marked lane ----

# ldir lane -> the lane's data tags, comma separated ("" for no mark or no lane file)
dr_lane_tags() { [ -f "$1/$2.yaml" ] && yq -r '(.data.tags // []) | join(",")' "$1/$2.yaml" 2>/dev/null; }

# ldir -> the tags of every open lane of the folder with a data mark, comma separated, unique
dr_marked_tags() {
    local f
    for f in "$1"/*.yaml; do
        [ -f "$f" ] || continue
        yq -r 'select(((.state // "") | test("^(done|closed)$")) | not) | (.data.tags // [])[]' "$f" 2>/dev/null
    done | sort -u | paste -sd, -
}

# ldir path-after-protected -> the tags its lane needs: the lane named by its second part (<lane>,
# <lane>-<n>.md, <lane>.<ext>), else the tags of every marked lane (a glob, a folder, an unknown name)
dr_protected_need() {
    local ld="$1" rest="$2" comp l
    comp="$(printf '%s' "$rest" | cut -d/ -f2)"
    case "$comp" in *[!A-Za-z0-9._-]* | '') dr_marked_tags "$ld"; return ;; esac
    for l in "$comp" "${comp%.*}" "$(printf '%s' "${comp%.*}" | sed -E 's/-[0-9]+$//')"; do
        [ -n "$l" ] && [ -f "$ld/$l.yaml" ] && { dr_lane_tags "$ld" "$l"; return; }
    done
    dr_marked_tags "$ld"
}

# ldir pane-id -> the tags of the lane that owns the pane (an owned entry or its gate pane), or of every
# marked lane when the id is no plain id (a variable, a command substitution, nothing)
dr_pane_need() {
    local ld="$1" id="$2" f
    case "$id" in '' | -* | *'$'* | *'`'* | *'*'*) dr_marked_tags "$ld"; return ;; esac
    for f in "$ld"/*.yaml; do
        [ -f "$f" ] || continue
        I="$id" yq -e '([(.owned // [])[] | .pane // ""] + [.gate_pane // ""]) | map(select(. == strenv(I))) | length > 0' "$f" >/dev/null 2>&1 || continue
        yq -r '(.data.tags // []) | join(",")' "$f" 2>/dev/null
        return
    done
}

# need-tags covers-json -> the tags of need the session does not cover, comma separated
dr_uncovered() { jq -rn --arg n "$1" --argjson c "$2" '[$n | split(",")[] | select(length > 0) | select(. as $t | $c | index([$t]) | not)] | unique | join(", ")'; }

# a word of a shell call that names the protected folder (bash 3.2 reads no ( ) inside <(...) quotes)
DR_PROTECTED_WORD_RE='[^[:space:]&|;()<>=]*(herdr-graph/+protected|(^|/)protected/+(questions|tmp|ingest|streams|verify))[^[:space:]&|;()<>]*'

# path -> its folder part before the first glob character (* ? [ {): the root a glob searches
dr_glob_root() {
    local p="$1" a="$1"
    p="${p%%[*?[\{]*}"
    case "$p" in */) p="${p%/}" ;; */*) p="${p%/*}" ;; *) p="" ;; esac
    [ -n "$p" ] || case "$a" in /*) p="/" ;; esac
    printf '%s\n' "$p"
}

# absolute path -> the same with .. and every link resolved (a folder by cd; else the path's folder,
# its own link followed); a path that does not exist keeps its form
dr_real() {
    local p="$1"
    if [ -d "$p" ]; then (cd "$p" 2>/dev/null && pwd -P) && return 0; fi
    p="$(dr_resolve "$p" 2>/dev/null || printf '%s' "$p")"
    if [ -d "$p" ]; then (cd "$p" 2>/dev/null && pwd -P) && return 0; fi
    printf '%s\n' "$p"
}

# real-root cwd-lane-dir -> the protected folders the guard knows, as real paths: the one of the
# session's checkout, the one of the repository the root is in (also a root inside a git folder),
# and the home's (the state folder)
dr_known_prot() {
    local r="$1" ld="$2" d l
    {
        [ -z "$ld" ] || printf '%s\n' "$ld"
        d="$r"
        while [ -n "$d" ] && [ ! -d "$d" ]; do d="${d%/*}"; done
        [ -z "$d" ] || (lane_dir "$d") 2>/dev/null
        state_root
    } | while IFS= read -r l; do
        [ -n "$l" ] && [ -d "$l/protected" ] && (cd "$l/protected" 2>/dev/null && pwd -P)
    done | sort -u
}

# root cwd cwd-lane-dir covers who: rule 1 for one search root (a read tool's path or the folder it
# searches, a word of a recursive shell reader). At or inside a protected folder: dr_guard_path,
# for the path as written and as resolved (.., links). Above one (it holds it): the tags of every
# marked lane of that folder. A root the guard cannot read (a variable, a command substitution) is
# taken as / (fail closed).
dr_guard_root() {
    local p="$1" cwd="$2" ld="$3" cv="$4" who="$5" r x pr lr need miss shown="$1"
    local pre='(^|.*[^A-Za-z0-9_.-])'
    case "$p" in *'$'* | *'`'*) p="/" shown="$1 (a path the guard cannot read)" ;; esac
    case "$p" in /*) ;; *) p="$cwd/$p" ;; esac
    case "$p" in *[*?[\{]*) p="$(dr_glob_root "$p")" ;; esac
    r="$(dr_real "$p")"
    for x in "$p" "$r"; do
        [[ "$x" =~ ${pre}herdr-graph/+protected(/|$) ]] || [[ "$x" =~ ${pre}protected/+(questions|tmp|ingest|streams|verify)(/|$) ]] || continue
        dr_guard_path "$x" "$cwd" "$ld" "$cv" "$who"
    done
    lr="$(dr_lower "${r%/}")"
    while IFS= read -r pr; do
        [ -n "$pr" ] || continue
        case "$(dr_lower "$pr")/" in "$lr/"*) ;; *) continue ;; esac
        need="$(dr_marked_tags "${pr%/protected}")"
        miss="$(dr_uncovered "$need" "$cv")"
        [ -z "$miss" ] || dr_deny "this session runs on $who. It may not search, list or copy $shown: it holds the protected folder of a lane marked $miss ($pr). Name a folder that does not hold it, or an agent on an allowed profile reads it."
    done < <(dr_known_prot "$r" "$ld")
}

# call-json cwd -> 0 when a read tool's search root is at, inside or above a protected folder the guard
# knows (no rules read yet: the fast path of every read tool)
dr_read_touches() {
    local c="$1" cwd="$2" ld p r pr lr
    ld="$( (lane_dir "$cwd") 2>/dev/null)" || ld=""
    while IFS= read -r p; do
        case "$p" in *'$'* | *'`'*) return 0 ;; esac
        case "$p" in /*) ;; *) p="$cwd/$p" ;; esac
        case "$p" in *[*?[\{]*) p="$(dr_glob_root "$p")" ;; esac
        case "$p" in *protected*) return 0 ;; esac
        r="$(dr_real "$p")"
        case "$r" in *protected*) return 0 ;; esac
        lr="$(dr_lower "${r%/}")"
        while IFS= read -r pr; do
            [ -n "$pr" ] || continue
            case "$(dr_lower "$pr")/" in "$lr/"*) return 0 ;; esac
        done < <(dr_known_prot "$r" "$ld")
    done < <(jq -r 'if (.roots | length) > 0 then .roots[] else "." end' <<<"$c")
    return 1
}

# segment scwd -> the search roots of a recursive shell reader in one simple command, one a line
# (nothing for any other command): grep, egrep, fgrep, zgrep with -r, -R or --recursive; ls -R; cp
# with -r, -R or -a; rg, ag, ack, fd, find, tree, du, tar, zip, rsync, scp, mv. A reader that names no
# path reads its folder (scwd). The first word that is no option of a grep-like reader is its
# pattern, unless -e or -f gives it; find takes the words before its first expression.
dr_shell_roots() {
    local seg="$1" scwd="$2" w cmd i n rec=0 pat=0 hasp=0 out="" opt
    local -a ws
    read -ra ws <<<"$seg"
    n=${#ws[@]} i=0
    while [ "$i" -lt "$n" ]; do
        case "${ws[$i]}" in
            *=* ) [[ "${ws[$i]}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || break ;;
            sudo | env | command | nice | nohup | time | exec | builtin | xargs | doas) ;;
            *) break ;;
        esac
        i=$((i + 1))
    done
    [ "$i" -lt "$n" ] || return 0
    cmd="${ws[$i]##*/}" i=$((i + 1))
    case "$cmd" in
        rg | ag | ack | ack-grep) rec=1 pat=1 ;;
        grep | egrep | fgrep | zgrep) pat=1 ;;
        fd | fdfind | find | tree | du | tar | zip | rsync | scp | mv | 7z) rec=1 ;;
        ls | cp) ;;
        *) return 0 ;;
    esac
    local -a paths=()
    local after=0
    while [ "$i" -lt "$n" ]; do
        w="${ws[$i]}"
        i=$((i + 1))
        if [ "$after" = 0 ] && [ "$w" = "--" ]; then after=1; continue; fi
        if [ "$after" = 0 ] && [ "$cmd" = find ]; then
            case "$w" in -* | '(' | '!') after=2 ;; esac
        fi
        [ "$after" = 2 ] && continue
        if [ "$after" = 0 ]; then
            case "$w" in
                --recursive | --dereference-recursive | --directories=recurse | --archive) rec=1; continue ;;
                -e | -f | --regexp | --file | --regexp=* | --file=*) pat=0; case "$w" in *=*) ;; *) i=$((i + 1)) ;; esac; continue ;;
                --*) continue ;;
                -*)
                    opt="${w#-}"
                    case "$cmd" in
                        grep | egrep | fgrep | zgrep) case "$opt" in *[rR]*) rec=1 ;; esac; case "$opt" in *e* | *f*) pat=0 ;; esac ;;
                        ls) case "$opt" in *R*) rec=1 ;; esac ;;
                        cp) case "$opt" in *[rRa]*) rec=1 ;; esac ;;
                    esac
                    continue ;;
            esac
        fi
        if [ "$pat" = 1 ] && [ "$hasp" = 0 ]; then hasp=1; continue; fi
        paths+=("$w")
    done
    [ "$rec" = 1 ] || return 0
    if [ "${#paths[@]}" -eq 0 ]; then
        case "$cmd" in tar | zip | rsync | scp | mv | cp | 7z) return 0 ;; esac
        printf '%s\n' "$scwd"
        return 0
    fi
    for w in ${paths[@]+"${paths[@]}"}; do
        case "$w" in /* | *'$'* | *'`'*) out="$w" ;; *) out="$scwd/$w" ;; esac
        printf '%s\n' "$out"
    done
}

# A hook that runs past the client's limit (20 s) lets the call run. The parts of a call have no limit in
# number, and some need a process each. So a part that needs one after DR_GUARD_LIMIT seconds is refused:
# the last parse (DR_PARSE_LIMIT) still ends before the hook limit.
DR_GUARD_LIMIT=10
DR_GUARD_T0=0
dr_in_time() { [ $((SECONDS - DR_GUARD_T0)) -lt "$DR_GUARD_LIMIT" ] || dr_deny "the guard could not read this call in time, so it may not run."; }

# kind call-json covers-json who: deny a protected path or pane the session may not handle
dr_guard_protected() {
    local kind="$1" c="$2" cv="$3" who="$4" cwd ld p rest need miss norm seg id
    cwd="$(jq -r '.cwd // ""' <<<"$c")"
    [ -d "$cwd" ] || cwd="$PWD"
    ld="$( (lane_dir "$cwd") 2>/dev/null)" || ld=""
    local pre='(^|.*[^A-Za-z0-9_.-])'
    if [ "$kind" = shell ]; then
        norm="$(jq -r '.text' <<<"$c" | tr -d "'\"\\\\")"
        # rule 1: each word that names the protected folder of a lane folder, or protected/<area> alone
        while IFS= read -r p; do
            [ -n "$p" ] || continue
            dr_in_time
            dr_guard_path "$p" "$cwd" "$ld" "$cv" "$who"
        done < <(printf '%s\n' "$norm" | grep -oE "$DR_PROTECTED_WORD_RE" 2>/dev/null)
        # rule 1, a search root above or at the folder: each recursive reader of the call; a cd in
        # the call moves the folder its later parts read (a cd the guard cannot read: / , fail closed)
        local scwd="$cwd" root cdto
        # shellcheck disable=SC2020  # tr: each of the three characters becomes a new line
        while IFS= read -r seg; do
            seg="${seg#"${seg%%[![:space:]]*}"}"
            if [[ "$seg" =~ ^cd([[:space:]]+([^[:space:]]+))?[[:space:]]*$ ]]; then
                cdto="${BASH_REMATCH[2]}"
                case "$cdto" in '' | - | '~'* | *'$'* | *'`'*) scwd="/" ;; /*) scwd="$cdto" ;; *) scwd="$scwd/$cdto" ;; esac
                continue
            fi
            # no name of a reader of dr_shell_roots in the part: no root, and no process for it
            case "$seg" in *grep* | *rg* | *ag* | *ack* | *fd* | *find* | *tree* | *du* | *tar* | *zip* | *rsync* | *scp* | *mv* | *7z* | *ls* | *cp*) ;; *) continue ;; esac
            dr_in_time
            while IFS= read -r root; do
                [ -n "$root" ] || continue
                dr_in_time
                dr_guard_root "$root" "$cwd" "$ld" "$cv" "$who"
            done < <(dr_shell_roots "$seg" "$scwd")
        done < <(printf '%s\n' "$norm" | tr '|;&\n' '\n\n\n\n')
        [ -n "$ld" ] || return 0
        dr_guard_outbound "$c" "$cwd" "$ld"
        # rule 2: herdr pane read or listen (also through hx.sh) of a pane a marked lane owns
        # shellcheck disable=SC2020  # tr: each of the three characters becomes a new line
        while IFS= read -r seg; do
            [[ "$seg" =~ (^|[[:space:]/])(herdr|hx|hx\.sh)[[:space:]]+pane[[:space:]]+(read|listen)($|[[:space:]]+(.*)$) ]] || continue
            dr_in_time
            id="$(printf '%s' "${BASH_REMATCH[5]}" | tr ' ' '\n' | grep -v '^-' | head -1)"
            need="$(dr_pane_need "$ld" "$id")"
            miss="$(dr_uncovered "$need" "$cv")"
            [ -z "$miss" ] || dr_deny "this session runs on $who. It may not read the pane ${id:-(an id the guard cannot read)}: a lane marked $miss owns it, or may. An agent on an allowed profile reads it, or the user opens the pane."
        done < <(printf '%s\n' "$norm" | tr '|;&' '\n\n\n')
        return 0
    fi
    if [ "$kind" = read ]; then
        # a read tool: each search root (a Grep or Glob with none searches its folder)
        while IFS= read -r p; do
            [ -z "$p" ] || dr_guard_root "$p" "$cwd" "$ld" "$cv" "$who"
        done < <(jq -r 'if (.roots | length) > 0 then .roots[] else "." end' <<<"$c")
        return 0
    fi
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        case "$p" in /*) ;; *) p="$cwd/$p" ;; esac
        [[ "$p" =~ ${pre}herdr-graph/+protected(/|$) ]] || [[ "$p" =~ ${pre}protected/+(questions|tmp|ingest|streams|verify)(/|$) ]] ||
            [[ "$(dr_real "$p")" =~ ${pre}herdr-graph/+protected(/|$) ]] || continue
        dr_guard_path "$p" "$cwd" "$ld" "$cv" "$who"
    done < <(jq -r '.paths[]' <<<"$c")
}

# call-json cwd ldir: a commit (git commit, git tag) or GitHub text (gh pr|issue|release create, edit,
# comment, review) from the checkout of a marked lane (its branch) may hold no PII shape: the call's
# text and each file it names after -F, --file or --body-file are scanned (trailers exempt)
dr_guard_outbound() {
    local c="$1" cwd="$2" ld="$3" text br f lane tags hits files="" w prev=""
    text="$(jq -r '.text' <<<"$c")"
    [[ "$text" =~ (^|[^A-Za-z0-9_.-])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+(commit|tag)($|[[:space:]]) ]] ||
        [[ "$text" =~ (^|[^A-Za-z0-9_.-])gh[[:space:]]+(pr|issue|release)[[:space:]]+(create|edit|comment|review)($|[[:space:]]) ]] || return 0
    br="$(git -C "$cwd" rev-parse --abbrev-ref HEAD 2>/dev/null)" || return 0
    lane=""
    for f in "$ld"/*.yaml; do
        [ -f "$f" ] || continue
        [ "$(yq -r '.branch // ""' "$f" 2>/dev/null)" = "$br" ] || continue
        lane="$(basename "$f" .yaml)"
        break
    done
    [ -n "$lane" ] || return 0
    tags="$(dr_lane_marked "$ld" "$lane")" || return 0
    # the files the call reads its text from
    for w in $(printf '%s' "$text" | tr -d "'\"" | tr '=' ' '); do
        case "$prev" in -F | --file | --body-file) case "$w" in /*) f="$w" ;; *) f="$cwd/$w" ;; esac; [ -f "$f" ] && files="$files$f"$'\n' ;; esac
        prev="$w"
    done
    hits="$( { printf '%s\n' "$text"; while IFS= read -r f; do [ -z "$f" ] || head -c 65536 "$f"; done <<<"$files"; } | dr_leak_scan | cut -d: -f2- | sed 's/^ *//' | sort -u | paste -sd, -)"
    [ -z "$hits" ] || dr_deny "PROTECTED TEXT: this checkout is lane $lane, marked $tags. Its commits, pull requests and issues hold no personal data (found: $hits). Write the item id instead."
}

# path cwd cwd-lane-dir covers who: rule 1 for one path
dr_guard_path() {
    local p="$1" cwd="$2" ld="$3" cv="$4" who="$5" rest pd need miss
    case "$p" in /*) ;; *) p="$cwd/$p" ;; esac
    if [[ "$p" == *herdr-graph/protected* ]]; then
        pd="${p%%herdr-graph/protected*}herdr-graph" rest="${p#*herdr-graph/protected}"
    else
        pd="$ld" rest="/${p#*protected/}"
    fi
    [ -d "$pd" ] || pd="$ld"
    rest="${rest#/}"
    need="$( [ -n "$pd" ] && dr_protected_need "$pd" "$rest")"
    miss="$(dr_uncovered "$need" "$cv")"
    [ -z "$miss" ] || dr_deny "this session runs on $who. It may not use the protected folder of a lane marked $miss ($p). An agent on an allowed profile reads it."
}

# ---- the short check: a shell call that no rule can refuse (references/data-rules.md, "The short check") ----

# It only ever answers "harmless". Any other answer, an error, a time limit or an input it does not know
# means: run the complete check. It reads the call with the same jq code as the complete check (the
# classifier, ptyhit, hits, the checks of the rule file), in one process. A call is harmless when:
#   - the input is one JSON value, a shell call of at most DR_SHORT_MAX characters, all of them printable
#     ASCII, a tab or a new line;
#   - its text, without quotes and backslashes and in any case, holds no word that rules 1, 2 and 5 and
#     the lane-agent rules need for a refusal. This is wider than the rule in each case: the word alone,
#     anywhere, sends the call to the complete check;
#   - no word of it is a program that reads or moves a folder tree (dr_shell_roots), and grep, ls and cp
#     have no option that does;
#   - it holds no variable, no command substitution and no eval, or no part of it runs a pty wrapper (rule 5);
#   - rule 4 finds no marked host and no marked command, in each state the rule file can be in: its
#     answer, and unconfirmed (the built-in vendors too). So the hash of the file is not needed.
# A new refusal rule for shell calls needs its word here, and its cases in tests/_guardcases.sh.
DR_SHORT_MAX=16000
# jq with $client $d (the rule file, null with no file), $b $tags $checks, and the hook input
DR_SHORT_JQ='
def classify: '"$DR_GUARD_CLASSIFY_JQ"'
;
def problems: '"$DR_VALIDATE_JQ"'
;
def status($state): "" as $reason | "" as $code | "" as $file | $b as $builtin | '"$DR_STATUS_JQ"'
;
'"$DR_MATCH_LIB"'
def none_of(f): any(f; .) | not;
[inputs] | select(length == 1) | .[0] | classify | select(.kind == "shell") | .text as $text
| select(($text | length) <= $max and ($text | test("[^\\t\\n -~]") | not))
| ($text | gsub("[\"'"'"'\\\\]"; "")) as $norm | ($norm | ascii_downcase) as $low
| select(none_of(("data-rules", "data-request", "fetch.sh", "herdr_graph", "protected") as $x | $low | contains($x)))
| select($low | test("(herdr|hx|hx\\.sh)\\s+pane") | not)
| select($text | ascii_downcase | test("git(\\s+-c\\s+\\S+)?\\s+(commit|tag)|gh\\s+(pr|issue|release)\\s+(create|edit|comment|review)") | not)
| [$norm | splits("[|;&\\s]+")] as $words
| [($words[], ($norm | splits("[|;&\\s()<>{}$`=]+"))) | sub("^.*/"; "")] as $names
| select(none_of($names[] | IN("rg", "ag", "ack", "ack-grep", "fd", "fdfind", "find", "tree", "du", "tar", "zip", "rsync", "scp", "mv", "7z")))
| any($words[]; IN("--recursive", "--dereference-recursive", "--directories=recurse", "--archive")) as $long
| select(none_of(({"grep": "[rR]", "egrep": "[rR]", "fgrep": "[rR]", "zgrep": "[rR]", "ls": "R", "cp": "[rRa]"} | to_entries[]) as $r
    | any($names[]; . == $r.key) and ($long or any($words[]; test("^-[^-]") and test($r.value)))))
| select(($norm | test("[$`]|eval") | not) or [ptyhit($norm)] == [false])
| select($d == null or ([$d | problems] == []))
| [if $d == null then "missing" else "unconfirmed", $d.answer end | . as $st | $d | status($st) | table(.; $d; $b)] as $tables
# the hosts and commands of every table together, so that the text is parsed once
| (reduce ($tables[] | to_entries[]) as $e ({}; .[$e.key].hosts += $e.value.hosts | .[$e.key].commands += $e.value.commands)) as $all
| select(($tables | length) > 0 and [hits($all; $text)] == [[]])
| "harmless"'

# The pane of a prepared terminal (terminal.sh) belongs to the user: no agent types there, closes or moves it (nor
# closes the tab that it has when there is no room below the chat), and none reads it while its command runs, when the user can be at a password prompt. The program in it and the
# commands of the panel (exec, show, --panel) are not for an agent either. This is no data rule, but this hook is
# the one that sees each shell call in every client. It reads the words of the call as they are written: a call
# that hides them on purpose is not caught.
dr_terminal_guard() { # the tool input
    local f text open hit
    case "$1" in *herdr* | *hx.sh* | *terminal.sh*) ;; *) return 0 ;; esac
    f="$(state_root)/terminals.json"
    text="$(jq -r '.tool_input | if type == "object" then (.command // .cmd // "") else "" end | if type == "array" then map(tostring) | join(" ") else tostring end' <<<"$1" 2>/dev/null)" || return 0
    text="$(dr_strip_heredocs "$text")"
    open="$(jq -r '.terminals[]? | select(.state | IN("waiting", "running")) | (if .side == true then "waiting" else .state end) as $s | ((.pane, .terminal_id) | select(. != "" and . != null) | "\($s) \(.)"), (.tab // "" | select(. != "") | "tab \(.)")' "$f" 2>/dev/null)"
    # one part of the call a line (split at |, ;, & and brackets), with no quotes and backslashes
    hit="$(printf '%s\n' "$text" | tr -d "\"'\\" | tr '|;&()`{}' '[\n*]' | awk -v open="$open" '
        BEGIN { n = split(open, o, "\n"); for (i = 1; i <= n; i++) { split(o[i], p, " "); if (p[1] == "tab") { tabs[p[2]] = 1; tab = 1 } else if (p[2] != "") { state[p[2]] = p[1]; any = 1; if (p[1] == "running") run = 1 } } }
        {
            for (i = 1; i <= NF; i++) if ($i ~ /(^|\/)terminal\.sh$/ && (i == 1 || $(i - 1) ~ /^(bash|sh|exec|env|command)$/ || $(i - 1) ~ /=/)) {
                if ($(i + 1) ~ /^(exec|show)$/) { print "panel"; exit }
                for (j = i + 1; j <= NF; j++) if ($j == "--panel") { print "panel"; exit }
            }
            if (!any) next
            if (tab) for (i = 1; i < NF; i++) if ($i == "tab" && $(i + 1) == "close") for (j = i + 2; j <= NF; j++) {
                if ($j in tabs) { print "types"; exit }
                if ($j ~ /^\$/) { print "variable"; exit }
            }
            for (i = 1; i < NF; i++) if ($i ~ /^(pane|agent|terminal)$/) {
                v = $(i + 1)
                types = v ~ /^(send-keys|send-text|run|close|move|swap|input|rename|release-agent|prompt|start|attach|session)$/
                reads = v ~ /^(read|wait-output|wait)$/
                if (!types && !(reads && run)) continue
                first = 0
                for (j = i + 2; j <= NF; j++) {
                    w = $j
                    if (w ~ /^--(pane|target|to)=/) sub(/^[^=]*=/, "", w)
                    else if (w ~ /^-/) continue
                    else if ($(j - 1) !~ /^--(pane|target|to)$/) { if (first) continue; first = 1 }
                    if (w in state && (types || state[w] == "running")) { print types ? "types" : "reads"; exit }
                    if (w ~ /^\$/) { print "variable"; exit }
                }
            }
        }')"
    case "$hit" in
        panel) dr_deny "terminal.sh exec, show and --panel are for the user and the graph panel, never for an agent." ;;
        types) dr_deny "that pane is the user's (terminal.sh list). Only the user types there. To take the step back, or to end a side pane: terminal.sh close --id N." ;;
        reads) dr_deny "the user can be at a password prompt in that pane, so nothing reads it while the command runs. Its end comes as an event; then terminal.sh result --id N." ;;
        variable) dr_deny "a pane waits for the user (terminal.sh list), and the target of this Herdr call is a variable. Write the name of the pane, the tab or the agent in the call." ;;
    esac
}

# input client -> 0 when the short check proves the call harmless. Its time limit is short, so that the
# complete check after it still ends before the hook limit.
dr_guard_harmless() {
    local f="${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/data-rules.yaml" doc=null r
    # a session with a verify file has rules of its own (rule 5): the complete check
    [ -z "${HERDR_GRAPH_VERIFY_FILE:-}" ] || return 1
    # an input too long for it: no parse at all (a call of DR_SHORT_MAX characters, and its other fields)
    [ "${#1}" -le $((DR_SHORT_MAX * 2)) ] || return 1
    if [ -f "$f" ]; then
        doc="$(yq -o=json -I0 '.' "$f" 2>/dev/null)" && [ -n "$doc" ] || return 1
    fi
    r="$(DR_PARSE_LIMIT=2; dr_parse_jq -nr --arg client "$2" --argjson max "$DR_SHORT_MAX" --argjson d "$doc" --argjson b "$BUILTIN_VENDORS" \
        --argjson tags "$DR_TAGS" --argjson checks "$DR_CHECKS" "$DR_SHORT_JQ" <<<"$1" 2>/dev/null)" || return 1
    [ "$r" = harmless ]
}

cmd_guard() {
    local client=claude in c kind text tool j covers verdict who p msg r5
    while [ $# -gt 0 ]; do
        case "$1" in
            --client) need_value "$1" $#; client="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    DR_GUARD_T0=$SECONDS
    in="$(cat)"
    dr_terminal_guard "$in"
    # the pane of a guided set-up is the user's (src/setupguard.sh)
    msg="$(setup_guard "$in")"
    [ -z "$msg" ] || { printf 'DENIED: %s\n' "$msg" >&2; exit 2; }
    ! dr_guard_harmless "$in" "$client" || exit 0
    # the complete check
    c="$(jq -c --arg client "$client" "$DR_GUARD_CLASSIFY_JQ" <<<"$in" 2>/dev/null)" || c=""
    [ -n "$c" ] || dr_deny "the guard could not read this tool call, so it may not run."
    kind="$(jq -r '.kind' <<<"$c")"
    [ "$kind" != other ] || exit 0
    text="$(jq -r '.text' <<<"$c")" tool="$(jq -r '.tool' <<<"$c")"
    # a read tool matters only for rule 1: one whose search roots are not at, inside or above a
    # protected folder the guard knows passes at once
    if [ "$kind" = read ]; then
        local rcwd
        rcwd="$(jq -r '.cwd // ""' <<<"$c")"
        [ -d "$rcwd" ] || rcwd="$PWD"
        dr_read_touches "$c" "$rcwd" || exit 0
    fi
    # rule 5: no session writes the rule file; setup is the user's, in a terminal. A write tool counts
    # by the paths it writes (the file's name, or a path that resolves to the rule file), never by
    # its text; a shell call counts by its text (also a read that names the file).
    msg="this is a write to the data rules file. Only the user changes it, with data-rules.sh setup, mark or declare in a terminal."
    # the session's verify file: only the session's own verify check (data-rules.sh verify --self) writes it
    local vf="${HERDR_GRAPH_VERIFY_FILE:-}" vmsg="this call names the verify file of this session, or runs a verify check. Only its own verify check writes that file; read it with the client's read tool."
    if [ "$kind" = write ]; then
        while IFS= read -r p; do
            [ -z "$p" ] || ! dr_is_rule_file "$p" || dr_deny "$msg"
            [ -z "$p" ] || [ -z "$vf" ] || [ "$(dr_lower "$(dr_resolve "$p")")" != "$(dr_lower "$(dr_resolve "$vf")")" ] || dr_deny "$vmsg"
        done < <(jq -r '.paths[]' <<<"$c")
    elif [ "$kind" = shell ]; then
        # rule 5 reads a quoted heredoc that cat or tee writes to a file as text; with a pty wrapper
        # anywhere in the call it reads the whole call
        r5="$(dr_strip_heredocs "$text")"
        if [ "$r5" != "$text" ] && dr_pty_call "$(printf '%s' "$r5" | tr -d "'\"\\\\")"; then r5="$text"; fi
        [ -z "$vf" ] || case "$text" in *"$vf"* | *"${vf##*/}"*) dr_deny "$vmsg" ;; esac
        # the other spellings of it, read with quotes and backslashes removed: its variable, its folder
        # (protected/verify, also with backslashes) and a new verify check: a part of the call (split at
        # |, ;, &, a new line, $(, a backtick and brackets) where data-rules has verify as its next word
        if [ -n "$vf" ]; then
            local vt vseg vre='(^|[^a-z0-9_.-])data-rules(\.sh)?[[:space:]]+verify($|[^a-z0-9_-])'
            # a line continuation (a backslash before a new line) is joined first, as the shell does
            local nl=$'\n'
            vt="${text//\\$nl/}"
            vt="$(dr_lower "$(printf '%s' "$vt" | tr -d "'\"\\\\")")"
            # fail closed, in a part split at |, ;, & and a new line: the words verify --self (the only
            # form of a verify check), or the word verify after a variable (a word that starts with $)
            # or the end of a command substitution (a backtick, or a ) in a part with $(): either may
            # name the script
            local vself='(^|[[:space:]])verify[[:space:]]+--self($|[^a-z0-9_-])'
            local vsub='(^|[[:space:]])(\$[^[:space:]]*|[^[:space:]]*`)[[:space:]]+verify($|[^a-z0-9_.-])'
            local vpar='\)[[:space:]]+verify($|[^a-z0-9_.-])'
            # shellcheck disable=SC2020  # tr: each of the three characters becomes a new line
            while IFS= read -r vseg; do
                [[ ! "$vseg" =~ $vself ]] || dr_deny "$vmsg"
                [[ ! "$vseg" =~ $vsub ]] || dr_deny "$vmsg"
                case "$vseg" in *'$('*) [[ ! "$vseg" =~ $vpar ]] || dr_deny "$vmsg" ;; esac
            done < <(printf '%s\n' "$vt" | tr '|;&' '\n\n\n')
            case "$vt" in *herdr_graph_verify_file* | *protected/verify* | *protectedverify*) dr_deny "$vmsg" ;; esac
            # shellcheck disable=SC2020  # tr: each of the seven characters becomes a new line
            while IFS= read -r vseg; do
                [[ ! "$vseg" =~ $vre ]] || dr_deny "$vmsg"
            done < <(printf '%s\n' "$vt" | tr '|;&`()$' '\n\n\n\n\n\n\n')
        fi
        case "$(dr_lower "$r5")" in *data-rules.yaml*) dr_deny "$msg" ;; esac
        dr_guard_lane_agent "$r5"
        dr_guard_writes "$r5"
    fi
    dr_load
    j="$(dr_status_json)" || dr_deny "the guard could not read the data rules."
    covers="$(dr_session_covers "$j")"
    who="${HERDR_GRAPH_PROFILE:-}"
    if [ -n "$who" ] && [ "$covers" != "[]" ]; then who="the profile $who"; elif [ -n "$who" ]; then who="no verified profile (it names $who)"; else who="no verified profile"; fi
    # rules 1 and 2 (phase 6): the protected folder and the panes of a marked lane
    case "$kind" in read | write | shell) dr_guard_protected "$kind" "$c" "$covers" "$who" ;; esac
    verdict="$(dr_parse_jq -rn --argjson s "$j" --argjson d "$DR_DOC" --argjson b "$BUILTIN_VENDORS" --argjson cv "$covers" --arg kind "$kind" --arg text "$text" --arg tool "$tool" --argjson o "$DR_TAGS" "$DR_MATCH_LIB"'
        table($s; $d; $b) as $t
        | (if $kind == "mcp" then mcphits($t; $tool)
           elif $kind == "shell" then hits($t; $text)
           elif $kind == "web" then [$t | to_entries[] | select(any(.value.hosts[]; hosthit($text; .))) | .key]
           else [] end) as $h
        | [$h[] as $n | {n: $n, need: ($t[$n].tags - $cv)} | select((.need | length) > 0)
           | "\(.n) data (\(. as $x | [$o[] | select(. as $g | $x.need | index($g))] | if length == 1 then .[0] elif length == 2 then "\(.[0]) and \(.[1])" else "\(.[:-1] | join(", ")) and \(.[-1])" end))"]
        | join("; ")' 2>/dev/null)" || dr_deny "the guard could not check this call against the data rules."
    [ -n "$verdict" ] || exit 0
    case "$DR_STATE" in
        missing | unconfirmed)
            dr_deny "this session runs on $who. It may not reach $verdict. The data rules of this computer are not set (state $DR_STATE), so every built-in vendor counts as marked. Set the data rules first: /herdr-graph-engineering:data-rules" ;;
        *) dr_deny "this session runs on $who. It may not reach $verdict. An agent on an allowed profile reads it." ;;
    esac
}

# ---- pick: the profile an agent of a kind starts with (phase 3) ----

# The keys a profile's env may not hold: a key or a password comes only from the environment.
DR_SECRET_KEY_RE='(KEY|SECRET|TOKEN|PASSWORD|PASSWD|CREDENTIAL)'
# The keys the engine sets itself on every start.
DR_RESERVED_KEYS=" HERDR_GRAPH_PROFILE HERDR_GRAPH_VERIFY_FILE HERDR_GRAPH_LANE_AGENT XDG_CONFIG_HOME HOME "

dr_expand() { # env value -> the value with a leading ~ or ~/ and every $HOME / ${HOME} expanded; status 1
    # when it holds another variable, a command substitution or a line break (the script never guesses)
    local v="$1" out="" re='^\$HOME([^A-Za-z0-9_]|$)'
    # shellcheck disable=SC2088  # the ~ is matched as text here
    case "$v" in "~") v="$HOME" ;; "~/"*) v="$HOME/${v#\~/}" ;; "~"*) return 1 ;; esac
    v="${v//\$\{HOME\}/$HOME}"
    # $HOME only as a whole name: $HOMEBREW or $HOME_DIR stays a variable, so it is refused below
    while [ -n "$v" ]; do
        if [[ "$v" =~ $re ]]; then out="$out$HOME" v="${v:5}"
        else out="$out${v:0:1}" v="${v:1}"; fi
    done
    case "$out" in *'$'* | *'`'* | *$'\n'*) return 1 ;; esac
    printf '%s\n' "$out"
}

# dr_profile_lines NAME ENTRY-JSON -> PROFILE, ENV and ARG lines of a profile that may start, else
# one line with the reason it may not (status 1)
dr_profile_lines() {
    local n="$1" e="$2" k v x out a prov
    out="PROFILE $n"
    while IFS=$'\t' read -r k v; do
        [ -n "$k" ] || continue
        [[ "$k" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "$n: env key $k is not a variable name"; return 1; }
        case "$DR_RESERVED_KEYS" in *" $k "*) echo "$n: env key $k is set by the engine itself"; return 1 ;; esac
        if [[ "$(printf '%s' "$k" | tr '[:lower:]' '[:upper:]')" =~ $DR_SECRET_KEY_RE ]] || looks_secret "$v"; then
            echo "$n: env $k looks like a key: keys come only from the environment, never from the rule file"; return 1
        fi
        x="$(dr_expand "$v")" || { echo "$n: env $k holds a variable other than \$HOME, a command or a line break"; return 1; }
        out="$out"$'\n'"ENV $k=$x"
    done < <(jq -r '(.env // {}) | to_entries[] | [.key, .value] | @tsv' <<<"$e")
    while IFS= read -r a; do
        case "$a" in *[[:space:]]* | '') echo "$n: an arg holds a space or is empty"; return 1 ;; esac
        out="$out"$'\n'"ARG $a"
    done < <(jq -r '(.args // [])[]' <<<"$e")
    if [ "$(jq -r '.verify.check' <<<"$e")" = opencode-provider ]; then
        prov="$(jq -r '.verify.provider // ""' <<<"$e")"
        a="$(dr_model_arg "$e")"
        [ -n "$prov" ] || { echo "$n: its verify check names no provider"; return 1; }
        # provider any (chosen in the setup dialog): every provider opencode can use, so no mismatch
        [ "$prov" = any ] || [ -z "$a" ] || [ "${a%%/*}" = "$prov" ] || { echo "$n: its model $a is of provider ${a%%/*}, not $prov"; return 1; }
    fi
    printf '%s\n' "$out"
}

# pick --kind K --tags T: the profile an agent of kind K starts with for work marked T. With tags:
# the first profile of the file of that kind that is allowed (state protected, known check) and may
# handle every tag, and whose env and args may start (dr_profile_lines); none: NO ALLOWED PROFILE
# (exit 6). With no tags: the kind's default profile (no env, no args), else NO PROFILE (exit 0).
cmd_pick() {
    local kind="" tags="" tagsset=0 j name entry lines why=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --kind) need_value "$1" $#; kind="$2"; shift 2 ;;
            --tags) need_value "$1" $#; tags="$2"; tagsset=1; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    case "$kind" in claude | codex | opencode | agy) ;; *) usage "$USAGE (--kind is claude, codex, opencode or agy)" ;; esac
    [ "$tagsset" = 1 ] || usage "$USAGE"
    tags="$(dr_parse_tags "$tags")" || exit 2
    dr_load
    j="$(dr_status_json)" || die "could not build the status" 1
    if [ "$tags" = "[]" ]; then
        name="$(jq -r --arg k "$kind" '[($d.profiles // {}) | to_entries[] | select(.value.kind == $k and ((.value.env // {}) | length) == 0 and ((.value.args // []) | length) == 0) | .key][0] // ""' --argjson d "$DR_DOC" -n)"
        if [ -n "$name" ]; then printf 'PROFILE %s\n' "$name"; else printf 'NO PROFILE %s: the data rules have no default profile of kind %s (no env, no args)\n' "$kind" "$kind"; fi
        return 0
    fi
    local tw
    tw="$(jq -r 'join(",")' <<<"$tags")"
    # the hooks of this plugin do not run in agy, and a hook of agy that fails lets the call through
    [ "$kind" != agy ] || { printf 'NO ALLOWED PROFILE agy for %s: this plugin has no guard in agy, so agy never works on protected data\n' "$tw"; exit 6; }
    case "$DR_STATE" in
        none) printf 'NO ALLOWED PROFILE %s for %s: answer none: no profile on this computer may handle protected data\n' "$kind" "$tw"; exit 6 ;;
        protected) ;;
        *) printf 'NO ALLOWED PROFILE %s for %s: the data rules are not set (state %s), so no profile may handle %s\n' "$kind" "$tw" "$DR_STATE" "$tw"; exit 6 ;;
    esac
    while IFS=$'\t' read -r name entry; do
        [ -n "$name" ] || continue
        why="$(jq -r --arg n "$name" --argjson want "$tags" '.profiles[] | select(.name == $n)
            | if (.check_known | not) then "\($n): its verify check \(.check) is unknown"
              elif ($want - .may_handle | length) > 0 then "\($n) may not handle \($want - .may_handle | join(","))"
              else "" end' <<<"$j")"
        if [ -z "$why" ] && lines="$(dr_profile_lines "$name" "$entry")"; then printf '%s\n' "$lines"; return 0; fi
        [ -n "$why" ] || why="$lines"
        DR_WHY="${DR_WHY:-}${DR_WHY:+; }$why"
    done < <(jq -r --arg k "$kind" '(.profiles // {}) | to_entries[] | select(.value.kind == $k) | [.key, (.value | tojson)] | @tsv' <<<"$DR_DOC")
    printf 'NO ALLOWED PROFILE %s for %s: %s\n' "$kind" "$tw" "${DR_WHY:-no profile of kind $kind in the data rules}"
    exit 6
}

# ---- verify --self: the started agent checks its own profile (phase 3) ----

# The variables that select the account of a kind: one the profile does not set must be unset in
# the agent (a shell start file may export it).
dr_selectors() {
    case "$1" in
        claude) echo "CLAUDE_CONFIG_DIR CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX AWS_PROFILE AWS_REGION ANTHROPIC_VERTEX_PROJECT_ID CLOUD_ML_REGION" ;;
        codex) echo "CODEX_HOME" ;;
        opencode) echo "OPENCODE_CONFIG AWS_PROFILE" ;;
    esac
}

# dr_verify_check NAME ENTRY-JSON -> "RESULT<TAB>reason": the profile's check in this process's env
dr_verify_check() {
    local n="$1" e="$2" kind chk k v want have j out prov
    kind="$(jq -r '.kind' <<<"$e")" chk="$(jq -r '.verify.check' <<<"$e")"
    # the env of the profile, expanded as pick gives it, must be the agent's env
    while IFS=$'\t' read -r k v; do
        [ -n "$k" ] || continue
        want="$(dr_expand "$v")" || { printf 'UNKNOWN\tenv %s of %s cannot be expanded\n' "$k" "$n"; return; }
        have="${!k:-}"
        [ "$have" = "$want" ] || { printf 'MISMATCH\tenv %s is %s, not %s (a shell start file may change it)\n' "$k" "${have:-unset}" "$want"; return; }
    done < <(jq -r '(.env // {}) | to_entries[] | [.key, .value] | @tsv' <<<"$e")
    for k in $(dr_selectors "$kind"); do
        jq -e --arg k "$k" '(.env // {}) | has($k)' >/dev/null <<<"$e" && continue
        [ -z "${!k:-}" ] || { printf 'MISMATCH\tenv %s is set (%s), and profile %s does not set it\n' "$k" "${!k}" "$n"; return; }
    done
    case "$chk" in
        claude-auth | claude-bedrock | claude-vertex)
            [ -z "${ANTHROPIC_API_KEY:-}" ] || { printf 'MISMATCH\tANTHROPIC_API_KEY is set: it overrides the login of the profile\n'; return; }
            j="$(run_limit 20 claude auth status --json 2>/dev/null </dev/null)"
            jq -e 'type == "object"' >/dev/null 2>&1 <<<"$j" || { printf 'UNKNOWN\tclaude auth status --json gave no answer\n'; return; } ;;
    esac
    case "$chk" in
        claude-auth)
            want="$(jq -r '.verify.org_id // ""' <<<"$e")"
            [ -n "$want" ] || { printf 'UNKNOWN\tprofile %s names no org_id to compare\n' "$n"; return; }
            [ "$(jq -r '.loggedIn' <<<"$j")" = true ] || { printf 'MISMATCH\tclaude is not logged in\n'; return; }
            have="$(jq -r '.apiProvider // "firstParty"' <<<"$j")"
            [ "$have" = firstParty ] || { printf 'MISMATCH\tclaude runs on provider %s, not the login\n' "$have"; return; }
            have="$(dr_claude_org "$j")"
            [ -n "$have" ] || { printf 'UNKNOWN\tclaude auth status shows no organization id\n'; return; }
            [ "$have" = "$want" ] || { printf 'MISMATCH\tclaude is logged in to organization %s, not %s\n' "$have" "$want"; return; }
            printf 'VERIFIED\torganization %s\n' "$have" ;;
        claude-bedrock | claude-vertex)
            local flag pv rv pk rk prv
            if [ "$chk" = claude-bedrock ]; then flag=CLAUDE_CODE_USE_BEDROCK pk=AWS_PROFILE rk=AWS_REGION pv=aws_profile rv=region prv=bedrock
            else flag=CLAUDE_CODE_USE_VERTEX pk=ANTHROPIC_VERTEX_PROJECT_ID rk=CLOUD_ML_REGION pv=project rv=region prv=vertex; fi
            [ "${!flag:-}" = 1 ] || { printf 'MISMATCH\t%s is not 1\n' "$flag"; return; }
            want="$(jq -r --arg x "$pv" '.verify[$x] // ""' <<<"$e")"
            [ -z "$want" ] || [ "${!pk:-}" = "$want" ] || { printf 'MISMATCH\t%s is %s, not %s\n' "$pk" "${!pk:-unset}" "$want"; return; }
            want="$(jq -r --arg x "$rv" '.verify[$x] // ""' <<<"$e")"
            [ -z "$want" ] || [ "${!rk:-}" = "$want" ] || { printf 'MISMATCH\t%s is %s, not %s\n' "$rk" "${!rk:-unset}" "$want"; return; }
            have="$(jq -r '.apiProvider // ""' <<<"$j")"
            [ "$have" = "$prv" ] || { printf 'MISMATCH\tclaude runs on provider %s, not %s\n' "${have:-unknown}" "$prv"; return; }
            printf 'VERIFIED\tprovider %s\n' "$prv" ;;
        codex-login)
            out="$(run_limit 20 codex login status 2>&1 </dev/null | grep -v '^WARNING')"
            case "$out" in
                *"Not logged in"*) printf 'MISMATCH\tcodex is not logged in\n' ;;
                *"Logged in"*) printf 'VERIFIED\tcodex is logged in\n' ;;
                # codex-cli 0.173 and later: "API key configured - <masked key>" for an API-key login
                *"API key configured"*) printf 'VERIFIED\tcodex has an API key configured\n' ;;
                '') printf 'UNKNOWN\tcodex login status gave no answer\n' ;;
                *) printf 'UNKNOWN\tcodex login status gave an answer this check does not know\n' ;;
            esac ;;
        opencode-provider)
            prov="$(jq -r '.verify.provider // ""' <<<"$e")"
            [ -n "$prov" ] || { printf 'UNKNOWN\tprofile %s names no provider\n' "$n"; return; }
            local li mp m p r last=""
            out="$(run_limit 30 opencode providers list 2>/dev/null </dev/null)"
            li="$(dr_oc_names "$out" | while IFS= read -r p; do dr_oc_slug "$p"; echo; done)"
            # the providers list names the stored logins; the models list adds the providers whose
            # credentials come from the environment or an SDK
            if [ "$prov" != any ] && grep -qx -- "$prov" <<<"$li"; then printf 'VERIFIED\tprovider %s is logged in\n' "$prov"; return; fi
            mp="$(dr_oc_model_providers)"
            [ -n "$out$mp" ] || { printf 'UNKNOWN\topencode providers list gave no answer\n'; return; }
            if [ "$prov" != any ]; then dr_oc_provider_result "$prov" "$li" "$mp"; return; fi
            # any: the provider of the profile's model, else the first provider opencode can use
            m="$(dr_model_arg "$e")"
            if [ -n "$m" ]; then dr_oc_provider_result "${m%%/*}" "$li" "$mp"; return; fi
            while IFS= read -r p; do
                [ -n "$p" ] || continue
                r="$(dr_oc_provider_result "$p" "$li" "$mp")"
                case "$r" in VERIFIED*) printf 'VERIFIED\tany provider: %s\n' "${r#*$'\t'}"; return ;; esac
                case "$last" in UNKNOWN*) ;; *) last="$r" ;; esac
            done < <(printf '%s\n%s\n' "$li" "$mp" | sort -u)
            [ -n "$last" ] || last="MISMATCH"$'\t'"opencode has no provider it can use"
            printf '%s\n' "$last" ;;
        *) printf 'UNKNOWN\tverify check %s is unknown\n' "$chk" ;;
    esac
}

# verify --self: the SessionStart hook of a lane agent (Claude Code, Codex) and the OpenCode plugin's
# load. With HERDR_GRAPH_PROFILE and HERDR_GRAPH_VERIFY_FILE (the engine sets both at start), it runs
# the profile's verify check in this process's env and writes {result, profile, check, reason, at}
# to the verify file (mode 600): VERIFIED, MISMATCH or UNKNOWN. It prints nothing (a hook's stdout
# reaches the chat) and always exits 0; outside a lane agent it does nothing.
cmd_verify() {
    local p="${HERDR_GRAPH_PROFILE:-}" vf="${HERDR_GRAPH_VERIFY_FILE:-}" e="" r res why chk="" dir tmp
    [ "${1:-}" = --self ] && [ $# -eq 1 ] || usage "$USAGE"
    [ -n "$p" ] && [ -n "$vf" ] || return 0
    # the check's own calls (opencode, aws, claude, codex) run without the two variables: opencode
    # loads its plugin, which would start this self check again, nested, and overwrite the file
    unset HERDR_GRAPH_PROFILE HERDR_GRAPH_VERIFY_FILE
    dr_load
    if [ "$DR_STATE" != protected ]; then res=UNKNOWN why="the data rules are not set (state $DR_STATE)"
    else
        e="$(jq -c --arg p "$p" '(.profiles // {})[$p] // empty' <<<"$DR_DOC")"
        if [ -z "$e" ]; then res=UNKNOWN why="profile $p is not in the data rules"
        else
            chk="$(jq -r '.verify.check' <<<"$e")"
            r="$(dr_verify_check "$p" "$e")"
            res="${r%%$'\t'*}" why="${r#*$'\t'}"
        fi
    fi
    dir="$(dirname "$vf")"
    mkdir -p "$dir" 2>/dev/null && chmod 700 "$dir" 2>/dev/null
    tmp="$(mktemp "$dir/.verify.XXXXXX" 2>/dev/null)" || return 0
    chmod 600 "$tmp"
    jq -cn --arg r "$res" --arg p "$p" --arg c "$chk" --arg w "$why" --arg at "$(now)" \
        '{result: $r, profile: $p, check: $c, reason: $w, at: $at}' >"$tmp" 2>/dev/null || { rm -f "$tmp"; return 0; }
    mv -f "$tmp" "$vf" 2>/dev/null || rm -f "$tmp"
    return 0
}

# needs --session S: the state line for the orchestrator (start.sh, the SessionStart hook). In state
# missing or unconfirmed it adds one NEEDS YOU item "Set the data rules" (once); once the rules are
# set, it removes that item.
cmd_needs() {
    local s="" have line text
    while [ $# -gt 0 ]; do
        case "$1" in
            --session) need_value "$1" $#; s="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$s" ] || usage "$USAGE"
    dr_load
    have="$(session_json "$s" | jq -r '[(.needs // [])[] | select((.title // "") == "Set the data rules") | .id] | first // ""' 2>/dev/null)"
    case "$DR_STATE" in
        none | protected)
            printf 'DATA RULES %s\n' "$DR_STATE"
            [ -z "$have" ] || bash "$HERE/session.sh" del --session "$s" --list needs --id "$have" >/dev/null 2>&1 || true
            return 0 ;;
        unconfirmed) [ "$DR_REASON_CODE" = never ] && line="The data rules were never confirmed. Confirm them." || line="The data rules changed. Confirm them again." ;;
        *) line="Set the data rules for this computer." ;;
    esac
    printf 'DATA RULES %s: %s Run: /herdr-graph-engineering:data-rules\n' "$DR_STATE" "$line"
    text="$line Until then no ingest lane, no monitor read of an outside system and no agent call to a built-in vendor (Datadog, Sentry, ClickUp, Jira) runs. Type the command below; the setup itself runs in a terminal."
    [ -n "$have" ] || bash "$HERE/session.sh" add --session "$s" --list needs --person access --title "Set the data rules" --text "$text" \
        --prompt "/herdr-graph-engineering:data-rules" >/dev/null 2>&1 || true
}

# ---- data requests (references/data-rules.md, "Data requests") ----
# A lane whose profile may not read a marked source asks for the data. The request is one NEEDS YOU
# question of kind data-request; only the user decides it (allow, deny). On allow a fetcher agent on an
# allowed profile fetches, anonymizes (fetch-write) and the orchestrator hands the inbox file over
# (fetch.sh). The lane file records each request (.data_requests): ids, names, states and the checked
# request text, never fetched data. What the requesting agent is told waits in .tell until fetch.sh
# deliver sends it.

DR_REQ_ID_RE='^[a-z0-9][a-z0-9-]*-dr[0-9]+$'

dr_trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; printf '%s' "${s%"${s##*[![:space:]]}"}"; }

# dr_req_lane REPO LANE: sets DR_LFILE and DR_LJ (the lane file and its JSON); exit 6 when there is none
dr_req_lane() {
    DR_LFILE="$(lane_file "$1" "$2" 2>/dev/null)" || die "NO LANE: $2" 6
    [ -f "$DR_LFILE" ] || die "NO LANE: $2 (no lane file)" 6
    DR_LJ="$(read_json "$DR_LFILE")" || die "could not read lane $2" 1
}

# dr_req_write REPO LANE JSON TEXT: the request's fields into the lane file (lane.sh data-request)
dr_req_write() {
    HERDR_GRAPH_DR_INTERNAL=1 bash "$HERE/lane.sh" data-request --repo "$1" --lane "$2" --request "$3" --text "$4" >/dev/null ||
        die "the data request could not be recorded in lane $2" 1
}

# dr_req_audit REPO LANE NODE WHAT: one decide.sh record of class data-request, ids only
dr_req_audit() {
    local owner
    owner="$(jq -r '.owner // ""' <<<"$DR_LJ" 2>/dev/null)"
    bash "$HERE/decide.sh" add --class data-request --by data-rules --repo "$1" --lane "$2" ${3:+--node "$3"} \
        --session "$(lane_session "" "$owner")" --what "$4" --why "data rules: data request" --reversible no \
        --undo "none: an audit line" >/dev/null 2>&1 || true
}

# dr_req_tags SOURCE -> the tags of a source or vendor in force, as JSON (dr_load first)
dr_req_tags() { dr_mark_tags "$1" --vendor-too; }

# dr_fetch_profile TAGS-CSV -> "<profile> <kind>" of the first allowed profile (claude, codex, opencode), or nothing
dr_fetch_profile() {
    local k out
    for k in claude codex opencode; do
        out="$(bash "$HERE/data-rules.sh" pick --kind "$k" --tags "$1" 2>/dev/null)" || continue
        out="$(awk '$1 == "PROFILE" {print $2; exit}' <<<"$out")"
        [ -z "$out" ] || { printf '%s %s\n' "$out" "$k"; return 0; }
    done
    return 1
}

# dr_req_rules SOURCE -> the anonymizer rules that apply, one line (dr_load first)
dr_req_rules() {
    local keep
    keep="$(jq -rn --argjson d "$DR_DOC" --arg n "$1" --argjson bk "$DR_KEEP_BUILTIN" "$DR_KEEP_LIB"' keepfor($d; $n; "") | join(", ")')"
    printf 'the intake sanitizer (data-rules.sh sanitize): allow-list %s; typed placeholders in the free text; an item that still holds a dropped value is refused' "$keep"
}

# request --lane L [--node N] (--source S --what W --why Y | --line "NEED DATA: S | W | Y") [--repo DIR]
cmd_request() {
    local repo="" lane="" node="" src="" what="" why="" line="" act="" lj tags tw run key prev id n prof pkind rules text q scan owner
    repo="$(pwd)"
    while [ $# -gt 0 ]; do
        case "$1" in
            --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
            --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
            --node) need_value "$1" $#; node="$2"; shift 2 ;;
            --source) need_value "$1" $#; src="$2"; shift 2 ;;
            --what) need_value "$1" $#; what="$2"; shift 2 ;;
            --why) need_value "$1" $#; why="$2"; shift 2 ;;
            --line) need_value "$1" $#; line="$2"; shift 2 ;;
            --action-json) need_value "$1" $#; act="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$lane" ] || usage "$USAGE (request needs --lane)"
    if [ -n "$line" ]; then
        line="$(dr_trim "${line#*NEED DATA:}")"
        case "$line" in *' | '*' | '*) ;; *) usage "$USAGE (the line is NEED DATA: <source or vendor> | <what> | <why>)" ;; esac
        src="$(dr_trim "${line%% | *}")" line="${line#* | }"
        what="$(dr_trim "${line%% | *}")" why="$(dr_trim "${line#* | }")"
    fi
    [ -n "$src" ] && [ -n "$what" ] && [ -n "$why" ] || usage "$USAGE (request needs --source, --what and --why, or --line)"
    [[ "$src" =~ $DR_NAME_RE ]] || usage "$USAGE (the source '$src' is not a source or vendor name: lower-case letters, digits and . _ - /)"
    repo="$(repo_or_home "$repo")"
    dr_req_lane "$repo" "$lane"; lj="$DR_LJ"
    [ -z "$node" ] || jq -e --arg n "$node" '(.graph // {}) | has($n)' >/dev/null <<<"$lj" || die "NO NODE: $node in lane $lane" 6
    run="$(jq -r --arg n "$node" '.nodes[$n].run // ""' <<<"$lj")"
    key="$(printf '%s|%s|%s|%s|%s' "$node" "$run" "$src" "$what" "$why" | dr_sha)"
    # the same ask of the same run is the same request (the engine reads it again on each tick)
    prev="$(jq -r --arg k "$key" '[(.data_requests // [])[] | select(.key == $k)][0] // empty | "\(.id) \(.state)"' <<<"$lj")"
    if [ -n "$prev" ]; then printf 'DATA REQUEST %s %s (already recorded)\n' "${prev% *}" "${prev#* }"; return 0; fi
    n="$(jq -r '((.data_requests // []) | length) + 1' <<<"$lj")"
    id="$lane-dr$n"
    dr_load
    case "$DR_STATE" in
        missing | unconfirmed)
            printf 'NOT CONFIRMED: Set the data rules first (state %s: %s). Run: /herdr-graph-engineering:data-rules. Nothing is asked.\n' "$DR_STATE" "$DR_REASON"
            exit 3 ;;
    esac
    # the request text holds no protected value: the same scan as a question or a commit of a marked lane
    if scan="$(printf '%s\n%s\n%s\n' "$src" "$what" "$why" | dr_leak_scan)" && ! looks_secret "$what $why"; then :; else
        dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --arg n "$node" --arg r "$run" --arg s "$src" --arg k "$key" --arg at "$(now)" \
            '{id: $id, node: $n, run: $r, source: $s, key: $k, state: "refused", reason: "protected text", at: $at,
              tell: "Your data request was refused: its text holds a protected value. Name the source, ids and fields only, never client data, then ask again."}')" \
            "data request $id refused: its text holds a protected value"
        dr_req_audit "$repo" "$lane" "$node" "data request $id refused: protected text"
        printf 'PROTECTED TEXT: data request %s holds a protected value (%s); name ids and fields only. Nothing is asked.\n' "$id" \
            "$(awk '{sub(/^PROTECTED TEXT line [0-9]*: /, ""); printf "%s%s", (NR > 1 ? ", " : ""), $0}' <<<"${scan:-a key}")"
        exit 6
    fi
    tags="$(dr_req_tags "$src")" tw="$(jq -r 'join(",")' <<<"$tags")"
    if [ "$DR_STATE" = none ] || [ "$tags" = "[]" ]; then
        local why_direct="rules none: read the source directly"
        [ "$DR_STATE" = none ] || why_direct="$src has no mark: read the source directly"
        dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --arg n "$node" --arg r "$run" --arg s "$src" --arg w "$what" --arg y "$why" --arg k "$key" --arg at "$(now)" --arg t "$why_direct" \
            '{id: $id, node: $n, run: $r, source: $s, what: $w, why: $y, key: $k, state: "direct", at: $at, tell: "Data request \($id): \($t)."}')" \
            "data request $id ($src): $why_direct"
        dr_req_audit "$repo" "$lane" "$node" "data request $id: $why_direct"
        printf 'DATA DIRECT %s: %s\n' "$id" "$why_direct"
        return 0
    fi
    prof="$(dr_fetch_profile "$tw")" || prof=""
    pkind="${prof#* }" prof="${prof%% *}"
    rules="$(dr_req_rules "$src")"
    owner="$(jq -r '.owner // ""' <<<"$lj")"
    # a lifecycle's write the user allowed in a terminal (allow-lifecycle), while the lifecycle file
    # writes the same: allowed at once, no question
    local lcn=""
    [ -z "$act" ] || lcn="$(jq -r '.lifecycle // ""' <<<"$act")"
    if [ -n "$lcn" ] && dr_lifecycle_ok "$src" "$lcn" "$(jq -r .kind <<<"$act")" "$(jq -r .value <<<"$act")"; then
        dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --arg n "$node" --arg r "$run" --arg s "$src" --arg w "$what" --arg y "$why" --arg k "$key" --arg at "$(now)" \
            --argjson t "$tags" --arg p "$prof" --arg pk "$pkind" --arg ru "$rules" --arg by "lifecycle $lcn" --argjson a "$act" \
            '{id: $id, node: $n, run: $r, source: $s, what: $w, why: $y, key: $k, tags: $t, profile: $p, kind: $pk, rules: $ru, at: $at,
              state: "allowed", by: $by, decided_at: $at, action: $a}')" \
            "data request $id ($src, $tw) allowed by the lifecycle rule $lcn: a write the user allowed in a terminal"
        dr_req_audit "$repo" "$lane" "$node" "data request $id allowed by the lifecycle rule $lcn for $src"
        dr_req_noprofile "$repo" "$lane" "$id" "$prof" "$src" "$tw" || exit 6
        printf 'DATA REQUEST %s allowed by the lifecycle rule %s for %s; next: fetch.sh start --repo %s --lane %s --id %s\n' "$id" "$lcn" "$src" "$repo" "$lane" "$id"
        return 0
    fi
    # a standing rule of the user for this lane and this source: allowed at once, no question
    # a write upstream (--action-json, from protected-request) is never allowed by a standing rule: each one waits
    if [ -z "$act" ] && jq -e --arg l "$lane" --arg s "$src" '((.fetch_allow // {})[$l] // {})[$s] != null' >/dev/null 2>&1 <<<"$DR_DOC"; then
        dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --arg n "$node" --arg r "$run" --arg s "$src" --arg w "$what" --arg y "$why" --arg k "$key" --arg at "$(now)" \
            --argjson t "$tags" --arg p "$prof" --arg pk "$pkind" --arg ru "$rules" \
            '{id: $id, node: $n, run: $r, source: $s, what: $w, why: $y, key: $k, tags: $t, profile: $p, kind: $pk, rules: $ru, at: $at,
              state: "allowed", by: "standing rule", decided_at: $at}')" \
            "data request $id ($src, $tw) allowed by the user's standing rule for this lane and source"
        dr_req_audit "$repo" "$lane" "$node" "data request $id allowed by the standing rule for $lane and $src"
        dr_req_noprofile "$repo" "$lane" "$id" "$prof" "$src" "$tw" || exit 6
        printf 'DATA REQUEST %s allowed by the standing rule for %s and %s; next: fetch.sh start --repo %s --lane %s --id %s\n' "$id" "$lane" "$src" "$repo" "$lane" "$id"
        return 0
    fi
    [ -z "$act" ] || text="WRITE to $src: $(jq -r '"\(.kind) on \(.item): \(.value)"' <<<"$act"). The fetch agent makes this one change upstream, nothing else, and writes back only its outcome.
"
    text="${text:-}Data request $id: lane $lane${node:+, node $node} asks for data from $src ($tw).
What: $what
Why: $why
Fetch profile: ${prof:-none: no allowed profile may read $src, so an allow ends with NO PROFILE}
Anonymizer: $rules.
Allow once starts a fetch agent on that profile in its own tab; the lane gets only the anonymized result. Deny tells the lane. Decide with the user's words: data-rules.sh allow|deny --lane $lane --id $id --words \"<their words>\"."
    dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --arg n "$node" --arg r "$run" --arg s "$src" --arg w "$what" --arg y "$why" --arg k "$key" --arg at "$(now)" \
        --argjson t "$tags" --arg p "$prof" --arg pk "$pkind" --arg ru "$rules" \
        '{id: $id, node: $n, run: $r, source: $s, what: $w, why: $y, key: $k, tags: $t, profile: $p, kind: $pk, rules: $ru, at: $at, state: "asked"}')" \
        "data request $id: $src ($tw) for ${node:-the lane}; it waits for the user"
    q="$(bash "$HERE/lane.sh" ask --repo "$repo" --lane "$lane" ${node:+--node "$node"} --person secret --kind data-request --source "$id" --title "Data request $id: $src" \
        --text "$text" --option "Allow once (Recommended)" --option "Deny" 2>&1)" || die "the data request question could not be recorded: $(head -1 <<<"$q")" 1
    q="$(awk '/^QUESTION/ {print $2; exit}' <<<"$q")"
    dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --arg q "$q" '{id: $id, question: ($q | tonumber? // null)}')" "data request $id is question $q"
    [ -z "$act" ] || dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --argjson a "$act" '{id: $id, action: $a}')" "data request $id is a write upstream: $(jq -r .kind <<<"$act")"
    dr_req_audit "$repo" "$lane" "$node" "data request $id: $src ($tw) asked; question $q"
    printf 'DATA REQUEST %s asked: %s (%s) for %s/%s; %s\n' "$id" "$src" "$tw" "$lane" "${node:--}" "$([ -n "$q" ] && echo "NEEDS YOU question $q" || echo "a digest line; the lane works without the data")"
}

# protected-request --source S --what W --why Y [--workspace WS] [--repo DIR]: the orchestrator's own
# request for protected data, with no lane of its own (references/data-rules.md, "Protected requests").
# It makes a protected lane (pattern protected), marks it with the tags of S, gives it the workspace of
# the orchestrator (the fetch agent's tab opens there), and raises the data request on its node. Nothing
# to ask: DATA DIRECT (exit 0) or NO PROFILE (exit 6), and no lane.
cmd_protected_request() {
    local repo="" src="" what="" why="" pws="${HERDR_WORKSPACE_ID:-}" tags tw prof n lane out scan akind="" aitem="" avalue="" vars=() act="" tpl kv lcn="" lcl="" lcok=0
    repo="$(pwd)"
    while [ $# -gt 0 ]; do
        case "$1" in
            --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
            --source) need_value "$1" $#; src="$2"; shift 2 ;;
            --what) need_value "$1" $#; what="$2"; shift 2 ;;
            --why) need_value "$1" $#; why="$2"; shift 2 ;;
            --workspace) need_value "$1" $#; pws="$2"; shift 2 ;;
            --action) need_value "$1" $#; akind="$2"; shift 2 ;;
            --item) need_value "$1" $#; aitem="$2"; shift 2 ;;
            --value) need_value "$1" $#; avalue="$2"; shift 2 ;;
            --var) need_value "$1" $#; vars+=("$2"); shift 2 ;;
            --lifecycle) need_value "$1" $#; lcn="$2"; shift 2 ;;
            --lane) need_value "$1" $#; lcl="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    # a lifecycle's write (lifecycle.sh): one status of the lifecycle on a task the lane works on
    if [ -n "$lcn" ]; then
        [[ "$lcn" =~ ^[a-z0-9][a-z0-9_-]{0,47}$ ]] || usage "$USAGE (--lifecycle is a lifecycle name)"
        [ -n "$lcl" ] && [ -n "$akind" ] || usage "$USAGE (--lifecycle needs --lane and --action)"
    fi
    # a write upstream ("Protected writes"): one allow-listed action on one item; a comment only from a
    # template of the user (${XDG_CONFIG_HOME:-~/.config}/herdr-graph/action-templates/NAME.md)
    if [ -n "$akind" ]; then
        case "$akind" in status | label | comment) ;; *) usage "$USAGE (--action is status, label or comment)" ;; esac
        [ -n "$aitem" ] && [ -n "$avalue" ] || usage "$USAGE (--action needs --item and --value)"
        [[ "$aitem" =~ ^[A-Za-z0-9][A-Za-z0-9_.:/#-]*$ ]] || usage "$USAGE (--item is an id: letters, digits and _ . : / # -)"
        if [ "$akind" = comment ]; then
            case "$avalue" in template:*) ;; *) usage "$USAGE (a comment comes only from a template: --value template:NAME, with --var KEY=VALUE for its {KEY} fields)" ;; esac
            tpl="${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/action-templates/${avalue#template:}.md"
            [[ "${avalue#template:}" =~ ^[a-z0-9][a-z0-9_-]*$ ]] && [ -f "$tpl" ] || { printf 'NO TEMPLATE %s: no file %s. Nothing is asked.\n' "${avalue#template:}" "$tpl"; exit 6; }
        fi
        [ -n "$what" ] || what="write: $akind on $aitem"
    fi
    [ -n "$src" ] && [ -n "$what" ] && [ -n "$why" ] || usage "$USAGE (protected-request needs --source, --what and --why)"
    [[ "$src" =~ $DR_NAME_RE ]] || usage "$USAGE (the source '$src' is not a source or vendor name)"
    repo="$(repo_or_home "$repo")"
    dr_load
    case "$DR_STATE" in
        missing | unconfirmed) printf 'NOT CONFIRMED: Set the data rules first (state %s). Run: /herdr-graph-engineering:data-rules. Nothing is asked.\n' "$DR_STATE"; exit 3 ;;
    esac
    if scan="$(printf '%s\n' "$src" "$what" "$why" "$aitem" "$avalue" ${vars[@]+"${vars[@]}"} | dr_leak_scan)" && ! looks_secret "$what $why $avalue ${vars[*]-}"; then :; else
        printf 'PROTECTED TEXT: the request holds a protected value (%s); name ids and fields only. Nothing is asked and no lane is made.\n' \
            "$(awk '{sub(/^PROTECTED TEXT line [0-9]*: /, ""); printf "%s%s", (NR > 1 ? ", " : ""), $0}' <<<"${scan:-a key}")"
        exit 6
    fi
    tags="$(dr_req_tags "$src")" tw="$(jq -r 'join(",")' <<<"$tags")"
    if [ "$DR_STATE" = none ] || [ "$tags" = "[]" ]; then
        if [ "$DR_STATE" = none ]; then printf 'DATA DIRECT %s: rules none: read it directly. No lane is made.\n' "$src"
        else printf 'DATA DIRECT %s: it has no mark: read it directly. No lane is made.\n' "$src"; fi
        return 0
    fi
    prof="$(dr_fetch_profile "$tw")" || prof=""
    [ -n "$prof" ] || { printf 'NO PROFILE %s (%s): no allowed profile may read it, so nothing is asked and no lane is made. Allow a profile for %s (/herdr-graph-engineering:data-rules, in a terminal).\n' "$src" "$tw" "$tw"; exit 6; }
    if [ -n "$lcn" ]; then
        bash "$HERE/lifecycle.sh" items --repo "$repo" --lane "$lcl" 2>/dev/null | grep -qxF "$src"$'\t'"$aitem" ||
            { printf 'NOT LINKED %s: lane %s does not work on %s task %s (an ingest lane fed it, or ingest.sh link). Nothing is asked.\n' "$aitem" "$lcl" "$src" "$aitem"; exit 6; }
        ! dr_lifecycle_ok "$src" "$lcn" "$akind" "$avalue" || lcok=1
    fi
    if [ -n "$akind" ]; then
        # only an action kind the user allowed for this source, in a terminal (allow-action), or a
        # status of a lifecycle the user allowed in a terminal (allow-lifecycle)
        [ "$lcok" = 1 ] || jq -e --arg s "$src" --arg k "$akind" '((.actions // {})[$s] // []) | index($k) != null' >/dev/null 2>&1 <<<"$DR_DOC" || {
            printf 'ACTION NOT ALLOWED %s on %s: the data rules allow no %s writes to %s. The user allows them in a terminal: data-rules.sh allow-action --source %s --action %s. Nothing is asked.\n' \
                "$akind" "$src" "$akind" "$src" "$src" "$akind"; exit 6; }
        if [ "$akind" = comment ]; then
            avalue="$(cat "$tpl")"
            for kv in ${vars[@]+"${vars[@]}"}; do
                case "$kv" in *=*) ;; *) usage "$USAGE (--var is KEY=VALUE)" ;; esac
                avalue="${avalue//\{${kv%%=*}\}/${kv#*=}}"
            done
            case "$avalue" in *'{'[a-z]*'}'*) printf 'TEMPLATE FIELDS LEFT: the template %s still has a {field}; give it with --var KEY=VALUE. Nothing is asked.\n' "$tpl"; exit 6 ;; esac
        fi
        act="$(jq -cn --arg k "$akind" --arg i "$aitem" --arg v "$avalue" --arg l "$lcn" '{kind: $k, item: $i, value: $v} + (if $l != "" then {lifecycle: $l} else {} end)')"
    fi
    n=1
    while [ -f "$(lane_dir "$repo")/protected-$(slug "$src" | cut -c1-12)-$n.yaml" ] || [ -f "$(lane_dir "$repo")/closed/protected-$(slug "$src" | cut -c1-12)-$n.yaml" ]; do n=$((n + 1)); done
    lane="protected-$(slug "$src" | cut -c1-12)-$n"
    out="$(HERDR_GRAPH_DR_INTERNAL=1 bash "$HERE/lane.sh" new --repo "$repo" --lane "$lane" --pattern protected --input epic=none --idea "Protected request to $src: $what" \
        --why "a request to a protected source" --input "source=$src" --input "what=$what" --input "why=$why" ${pws:+--workspace "$pws"} 2>&1)" || die "NOT CREATED: $(head -1 <<<"$out")" 6
    bash "$HERE/lane.sh" mark --repo "$repo" --lane "$lane" --tags "$tw" --from "protected request to $src" >/dev/null || die "the lane $lane could not be marked" 1
    # the node waits for the request: the engine never asks it as a human node
    bash "$HERE/lane.sh" node --repo "$repo" --lane "$lane" --node request --status running --note "waits for data request $lane-dr1" >/dev/null 2>&1 || true
    out="$(bash "$HERE/data-rules.sh" request --repo "$repo" --lane "$lane" --node request --source "$src" --what "$what" --why "$why" ${act:+--action-json "$act"} 2>&1)" ||
        { printf '%s\n' "$out"; exit 6; }
    case "$out" in
        *"allowed by the standing rule"*) printf 'PROTECTED REQUEST %s %s-dr1 allowed by the standing rule; the engine starts its fetch\n' "$lane" "$lane" ;;
        *"allowed by the lifecycle rule"*) printf 'PROTECTED REQUEST %s %s-dr1 allowed by the lifecycle rule (%s); the engine starts its fetch\n' "$lane" "$lane" "$lcn" ;;
        *"asked"*) printf 'PROTECTED REQUEST %s %s-dr1 asked: it waits for the user in NEEDS YOU\n' "$lane" "$lane" ;;
        *) printf 'PROTECTED REQUEST %s: %s\n' "$lane" "$(head -1 <<<"$out")" ;;
    esac
}

# dr_req_noprofile REPO LANE ID PROFILE SOURCE TAGS: no allowed profile: the request fails with NO PROFILE
# (the lane is told, the user is told by the output); status 1
dr_req_noprofile() {
    [ -z "$4" ] || return 0
    dr_req_write "$1" "$2" "$(jq -cn --arg id "$3" --arg at "$(now)" --arg s "$5" \
        '{id: $id, state: "failed", reason: "NO PROFILE", failed_at: $at,
          tell: "Data request \($id) failed: NO PROFILE. No agent profile on this computer may read \($s). Nothing was fetched; the user is told."}')" \
        "data request $3 failed: NO PROFILE (no allowed profile may read $5)"
    dr_req_audit "$1" "$2" "" "data request $3 failed: NO PROFILE"
    printf 'NO PROFILE %s: no allowed profile may read %s (%s); nothing is fetched. Tell the user: allow a profile for %s (/herdr-graph-engineering:data-rules, in a terminal).\n' "$3" "$5" "$6" "$6"
    return 1
}

# allow|deny --lane L --id ID --words W [--repo DIR]: the user's decision on a data request, with their words
cmd_decide_request() {
    local how="$1" repo="" lane="" id="" words="" st q src tags tw prof pkind scan owner
    shift
    repo="$(pwd)"
    while [ $# -gt 0 ]; do
        case "$1" in
            --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
            --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
            --id) need_value "$1" $#; id="$2"; shift 2 ;;
            --words) need_value "$1" $#; words="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$lane" ] && [ -n "$id" ] || usage "$USAGE ($how needs --lane and --id)"
    [[ "$id" =~ $DR_REQ_ID_RE ]] || usage "$USAGE (the id '$id' is no data request id, <lane>-dr<n>)"
    [ -n "$words" ] || { printf 'NO WORDS: a data request is decided only with the user'"'"'s own words: --words "<their words>". Nothing is decided.\n'; exit 6; }
    ! looks_secret "$words" || die "SECRET: that looks like a token, key or password; it is never stored" 2
    scan="$(printf '%s\n' "$words" | dr_leak_scan)" || { printf 'PROTECTED TEXT: the words hold a protected value; record them without it. Nothing is decided.\n'; exit 6; }
    ! dr_afk_on || { printf 'FOR THE USER: a data request waits for the user; AFK is on. Nothing is decided.\n'; exit 6; }
    repo="$(repo_or_home "$repo")"
    dr_req_lane "$repo" "$lane"
    st="$(jq -r --arg i "$id" '[(.data_requests // [])[] | select(.id == $i) | .state][0] // ""' <<<"$DR_LJ")"
    [ -n "$st" ] || die "NO REQUEST: $id is no data request of lane $lane" 6
    [ "$st" = asked ] || { printf 'NOT OPEN: data request %s is %s; nothing is decided.\n' "$id" "$st"; exit 6; }
    q="$(jq -r --arg i "$id" '[(.questions // [])[] | select(.kind == "data-request" and .source == $i and .answer == null) | .id][0] // ""' <<<"$DR_LJ")"
    src="$(jq -r --arg i "$id" '.data_requests[] | select(.id == $i) | .source' <<<"$DR_LJ")"
    owner="$(jq -r '.owner // ""' <<<"$DR_LJ")"
    if [ -n "$q" ]; then
        HERDR_GRAPH_DATA_DECIDE=1 bash "$HERE/lane.sh" answer --repo "$repo" --lane "$lane" --id "$q" --by user \
            --text "$(if [ "$how" = allow ]; then echo "Allow once"; else echo "Deny"; fi): $words" >/dev/null ||
            die "the answer to question $q could not be recorded; nothing is decided" 1
    fi
    if [ "$how" = deny ]; then
        dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --arg w "$words" --arg at "$(now)" \
            '{id: $id, state: "denied", words: $w, decided_at: $at, tell: "Data request \($id) was denied by the user. Nothing was fetched. Go on without that data, or ask the user what to do."}')" \
            "data request $id denied by the user: $words"
        dr_req_audit "$repo" "$lane" "" "data request $id denied by the user: $words"
        printf 'DENIED %s: denied by the user; the lane is told (fetch.sh deliver)\n' "$id"
        return 0
    fi
    dr_load
    tags="$(dr_req_tags "$src")" tw="$(jq -r 'join(",")' <<<"$tags")"
    prof="$(dr_fetch_profile "$tw")" || prof=""
    pkind="${prof#* }" prof="${prof%% *}"
    dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --arg w "$words" --arg at "$(now)" --arg p "$prof" --arg pk "$pkind" --argjson t "$tags" \
        '{id: $id, state: "allowed", by: "user", words: $w, decided_at: $at, profile: $p, kind: $pk, tags: $t}')" \
        "data request $id allowed once by the user: $words"
    dr_req_audit "$repo" "$lane" "" "data request $id allowed once by the user: $words"
    dr_req_noprofile "$repo" "$lane" "$id" "$prof" "$src" "$tw" || exit 6
    printf 'ALLOWED %s: profile %s (%s) fetches; next: fetch.sh start --repo %s --lane %s --id %s\n' "$id" "$prof" "$pkind" "$repo" "$lane" "$id"
}

# allow-fetch --lane L --source S --words W: the user's standing rule: every data request of lane L for
# source S is allowed without a question. Only the user's own command makes one (never under AFK).
cmd_allow_fetch() {
    local lane="" src="" words="" new
    while [ $# -gt 0 ]; do
        case "$1" in
            --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
            --source) need_value "$1" $#; src="$2"; shift 2 ;;
            --words) need_value "$1" $#; words="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$lane" ] && [ -n "$src" ] || usage "$USAGE (allow-fetch needs --lane and --source)"
    [ "$(slug "$lane")" = "$lane" ] || usage "$USAGE (the lane '$lane' is no lane name)"
    [[ "$src" =~ $DR_NAME_RE ]] || usage "$USAGE (the source '$src' is not a source or vendor name)"
    [ -z "$words" ] || ! looks_secret "$words" || die "SECRET: that looks like a token, key or password; it is never stored" 2
    [ -z "$words" ] || printf '%s\n' "$words" | dr_leak_scan >/dev/null || { printf 'PROTECTED TEXT: the words hold a protected value. Nothing is saved.\n'; exit 6; }
    dr_load
    dr_need_confirmed
    new="$(jq -c --arg l "$lane" --arg s "$src" --arg w "${words:-typed in a terminal}" --arg at "$(now)" \
        '.fetch_allow[$l][$s] = {words: $w, at: $at}' <<<"$DR_DOC")"
    dr_commit "$new" "" "$words" "a standing fetch of $src for lane $lane"
    printf 'STANDING FETCH %s %s: each data request of lane %s for %s is allowed without a question\n' "$lane" "$src" "$lane" "$src"
}

# allow-action --source S --action status|label|comment [--remove]: the kinds of write upstream the
# orchestrator may ask for on S ("Protected writes"). A new kind is weakening: the user's typed line in
# a terminal only, never a chat's words. --remove is stricter. Each write still waits for the user.
cmd_allow_action() {
    local src="" kind="" words="" remove=0 new
    while [ $# -gt 0 ]; do
        case "$1" in
            --source) need_value "$1" $#; src="$2"; shift 2 ;;
            --action) need_value "$1" $#; kind="$2"; shift 2 ;;
            --words) need_value "$1" $#; words="$2"; shift 2 ;;
            --remove) remove=1; shift ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$src" ] && [ -n "$kind" ] || usage "$USAGE (allow-action needs --source and --action)"
    [[ "$src" =~ $DR_NAME_RE ]] || usage "$USAGE (the source '$src' is not a source or vendor name)"
    case "$kind" in status | label | comment) ;; *) usage "$USAGE (--action is status, label or comment)" ;; esac
    dr_load
    dr_need_confirmed
    if [ "$remove" = 1 ]; then
        new="$(jq -c --arg s "$src" --arg k "$kind" '.actions[$s] = ((.actions[$s] // []) - [$k]) | if .actions[$s] == [] then del(.actions[$s]) else . end' <<<"$DR_DOC")"
        dr_commit "$new" "" "$words" "no $kind writes to $src"
    else
        new="$(jq -c --arg s "$src" --arg k "$kind" '.actions[$s] = (((.actions[$s] // []) + [$k]) | unique)' <<<"$DR_DOC")"
        dr_commit "$new" "I confirm: the orchestrator may ask for $kind writes to $src, each one after my allow." "$words" "$kind writes to $src"
    fi
}

# dr_lifecycle_ok SOURCE NAME KIND VALUE: 0 when the user allowed lifecycle NAME's writes to SOURCE in a
# terminal (allow-lifecycle), the lifecycle file still writes the same (its hash), and VALUE is one of them
dr_lifecycle_ok() {
    local stored cur
    [ "$3" = status ] || return 1
    stored="$(jq -r --arg s "$1" --arg n "$2" '((.lifecycle_writes // {})[$s] // {})[$n].sha // ""' <<<"$DR_DOC")"
    [ -n "$stored" ] || return 1
    cur="$(bash "$HERE/lifecycle.sh" writes "$2" --source "$1" --sha 2>/dev/null)" || return 1
    [ "$cur" = "$stored" ] || return 1
    bash "$HERE/lifecycle.sh" writes "$2" --source "$1" 2>/dev/null | jq -e --arg v "$4" 'any(.[]; .kind == "status" and .value == $v)' >/dev/null
}

# allow-lifecycle --source S --lifecycle NAME [--remove]: the status writes of lifecycle NAME to S go
# without a question each, while the lifecycle file writes the same (its hash is kept). Weakening: the
# user's typed line in a terminal only. --remove is stricter.
cmd_allow_lifecycle() {
    local src="" name="" words="" remove=0 new h list
    while [ $# -gt 0 ]; do
        case "$1" in
            --source) need_value "$1" $#; src="$2"; shift 2 ;;
            --lifecycle) need_value "$1" $#; name="$2"; shift 2 ;;
            --words) need_value "$1" $#; words="$2"; shift 2 ;;
            --remove) remove=1; shift ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$src" ] && [ -n "$name" ] || usage "$USAGE (allow-lifecycle needs --source and --lifecycle)"
    [[ "$src" =~ $DR_NAME_RE ]] || usage "$USAGE (the source '$src' is not a source or vendor name)"
    [[ "$name" =~ ^[a-z0-9][a-z0-9_-]{0,47}$ ]] || usage "$USAGE (--lifecycle is a lifecycle name)"
    dr_load
    dr_need_confirmed
    if [ "$remove" = 1 ]; then
        new="$(jq -c --arg s "$src" --arg n "$name" 'del(.lifecycle_writes[$s][$n]) | if (.lifecycle_writes[$s] // {}) == {} then del(.lifecycle_writes[$s]) else . end | if (.lifecycle_writes // {}) == {} then del(.lifecycle_writes) else . end' <<<"$DR_DOC")"
        dr_commit "$new" "" "$words" "no lifecycle $name writes to $src"
        return 0
    fi
    h="$(bash "$HERE/lifecycle.sh" writes "$name" --source "$src" --sha 2>&1)" || { printf '%s\n' "$h"; exit 6; }
    list="$(bash "$HERE/lifecycle.sh" writes "$name" --source "$src" | jq -r '[.[].value] | join(", ")')"
    [ -n "$list" ] || { printf 'NOTHING TO ALLOW: lifecycle %s writes no status to %s (its tracker)\n' "$name" "$src"; exit 6; }
    printf 'Lifecycle %s writes these statuses to %s, each on a task one of its lanes works on: %s\n' "$name" "$src" "$list"
    new="$(jq -c --arg s "$src" --arg n "$name" --arg h "$h" --arg at "$(now)" '.lifecycle_writes[$s][$n] = {sha: $h, at: $at}' <<<"$DR_DOC")"
    dr_commit "$new" "I confirm: lifecycle $name may set its statuses on $src tasks without asking me each time." "$words" "lifecycle $name writes to $src"
}

# dr_tokens: text on stdin -> its words of 4 characters or more and its pairs of words, lower case,
# one per line, unique: what the hand-off check looks for (a raw value of a fetch, as a hash)
dr_tokens() {
    awk '{ line = tolower($0); n = split(line, a, /[^a-z0-9@._+-]+/); prev = ""
           for (i = 1; i <= n; i++) { t = a[i]; gsub(/^[._+-]+|[._+-]+$/, "", t); if (t == "") continue
               if (length(t) >= 4) print t; if (prev != "") print prev " " t; prev = t } }' | LC_ALL=C sort -u
}
# dr_hash_lines DIR: lines on stdin -> the sha256 of each, one per line, in any order; every line, no
# cap. One file per line in a mktemp folder under DIR (the protected fetch folder: the lines may be raw
# words), hashed by one sha256sum (shasum) run per xargs batch, then the folder goes
dr_hash_lines() {
    local t n hcmd=(sha256sum)
    command -v sha256sum >/dev/null 2>&1 || hcmd=(shasum -a 256)
    t="$(umask 077 && mktemp -d "$1/hash.XXXXXX")" || return 1
    n="$(awk -v d="$t" '{ f = sprintf("%s/%08d", d, NR); printf "%s", $0 > f; close(f) } END { print NR + 0 }')"
    [ "${n:-0}" -eq 0 ] || (cd "$t" && find . -type f -name '[0-9]*' -exec ${hcmd[@]+"${hcmd[@]}"} {} +) | awk '{ print $1 }'
    rm -rf "${t:?}"
}

# dr_req_get ID FIELD -> a field of request ID of the lane read by dr_req_lane
dr_req_get() { jq -r --arg i "$1" --arg f "$2" '[(.data_requests // [])[] | select(.id == $i) | .[$f] // ""][0] // "" | if type == "string" then . else tojson end' <<<"$DR_LJ"; }

# fetch-write --lane L --id ID [--format json|md] [--repo DIR]: the fetch agent's raw data on stdin (JSON
# lines, one record each; md: text). It goes through the sanitizer in memory; only the result, with
# its header, is written to <lane folder>/inbox/<id>.json|md (600). The hashes of the raw words the
# result does not hold go to protected/fetch/<id>/ (700/600) for the hand-off check.
cmd_fetch_write() {
    local repo="" lane="" id="" fmt=json st src tags tw prof raw san items hdr dropped places refused ib dir pdir tmp
    repo="$(pwd)"
    while [ $# -gt 0 ]; do
        case "$1" in
            --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
            --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
            --id) need_value "$1" $#; id="$2"; shift 2 ;;
            --format) need_value "$1" $#; fmt="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$lane" ] && [ -n "$id" ] || usage "$USAGE (fetch-write needs --lane and --id)"
    [[ "$id" =~ $DR_REQ_ID_RE ]] || usage "$USAGE (the id '$id' is no data request id)"
    case "$fmt" in json | md) ;; *) usage "$USAGE (--format is json or md)" ;; esac
    repo="$(repo_or_home "$repo")"
    dr_req_lane "$repo" "$lane"
    st="$(dr_req_get "$id" state)" src="$(dr_req_get "$id" source)"
    [ -n "$st" ] || die "NO REQUEST: $id is no data request of lane $lane" 6
    case "$st" in allowed | fetching) ;; *) printf 'NOT ALLOWED: data request %s is %s; only an allowed request is fetched. Nothing is written.\n' "$id" "$st"; exit 6 ;; esac
    dr_load
    [ "$DR_STATE" = protected ] || { printf 'NOT ALLOWED: the data rules are %s; nothing is written.\n' "$DR_STATE"; exit 6; }
    tags="$(dr_req_tags "$src")" tw="$(jq -r 'join(",")' <<<"$tags")"
    prof="${HERDR_GRAPH_PROFILE:-}"
    if [ -z "$prof" ] || ! bash "$HERE/data-rules.sh" check --profile "$prof" --tags "${tw:-none}" >/dev/null 2>&1; then
        printf 'NOT ALLOWED: this session (profile %s) may not read %s (%s); only the fetch agent on an allowed profile writes. Nothing is written.\n' "${prof:-none}" "$src" "$tw"
        exit 6
    fi
    # the raw data stays in this process (a variable): never a file
    raw="$(cat)"
    [ -n "$raw" ] || { printf 'NO DATA: nothing on stdin; nothing is written.\n'; exit 6; }
    if [ "$fmt" = json ]; then
        san="$(printf '%s\n' "$raw" | bash "$HERE/data-rules.sh" sanitize --source "$src" 2>/dev/null)" ||
            { printf 'NOT WRITTEN: the sanitizer could not read the data (JSON lines, one record each).\n'; exit 6; }
        items="$(printf '%s\n' "$san" | jq -sc '.')" || { printf 'NOT WRITTEN: the sanitizer output does not parse.\n'; exit 6; }
        dropped="$(printf '%s\n' "$raw" | jq -sc --argjson s "$items" '[.[] | objects | keys[]] | unique - ([$s[] | keys[]] | unique) - ["sanitized", "refused"]' 2>/dev/null)" || dropped='[]'
        refused="$(jq -c '[.[] | select(.refused == true) | .id | tostring]' <<<"$items")"
        places="$(jq -c '[.. | strings | match("\\[[a-z][a-z ]*\\]"; "g").string] | unique - ["[refused by sanitizer]"]' <<<"$items")"
    else
        san="$(printf '%s\n' "$raw" | bash "$HERE/data-rules.sh" sanitize --text --source "$src" 2>/dev/null)" ||
            { printf 'NOT WRITTEN: the sanitizer could not read the text.\n'; exit 6; }
        items="$(jq -Rsc '.' <<<"$san")" dropped='[]' refused='[]'
        places="$(jq -Rsc '[match("\\[[a-z][a-z ]*\\]"; "g").string] | unique' <<<"$san")"
    fi
    # the refusal check on the result: anything left with a PII shape is never written
    if ! printf '%s\n' "$san" | dr_leak_scan >/dev/null; then
        dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --arg at "$(now)" '{id: $id, state: "failed", reason: "the anonymized result still held a PII shape", failed_at: $at,
            tell: "Data request \($id) failed: the anonymized result did not pass the check. Nothing is handed over."}')" "data request $id failed: the anonymized result still held a PII shape"
        printf 'NOT WRITTEN: the anonymized result of %s still holds a PII shape; nothing is written.\n' "$id"; exit 6
    fi
    hdr="$(jq -cn --arg s "$src" --arg id "$id" --arg at "$(now)" --argjson d "$dropped" --argjson p "$places" --argjson r "$refused" \
        '{source: $s, request: $id, at: $at, fields_dropped: $d, placeholders: $p, refused: $r}')"
    dir="$(lane_dir "$repo")/inbox" pdir="$(lane_dir "$repo")/protected/fetch/$id"
    (umask 077 && mkdir -p "$dir" "$pdir" && chmod 700 "$dir" "$(lane_dir "$repo")/protected" "$(dirname "$pdir")" "$pdir") || die "could not make the inbox folder" 1
    # the hashes of the raw words that the result does not hold (leaf values of the records; md: the text)
    local rawtok outtok
    if [ "$fmt" = json ]; then
        rawtok="$(printf '%s\n' "$raw" | jq -r '.. | scalars | tostring' 2>/dev/null | dr_tokens)"
        outtok="$(jq -r '.. | scalars | tostring' <<<"$items" | dr_tokens)"
    else
        rawtok="$(printf '%s\n' "$raw" | dr_tokens)" outtok="$(printf '%s\n' "$san" | dr_tokens)"
    fi
    (umask 077 && LC_ALL=C comm -23 <(printf '%s\n' "$rawtok") <(printf '%s\n' "$outtok") | dr_hash_lines "$pdir" >"$pdir/raw.sha.tmp" && mv "$pdir/raw.sha.tmp" "$pdir/raw.sha") || die "could not write the hash list" 1
    raw=""
    ib="$dir/$id.$fmt"
    tmp="$(umask 077 && mktemp "$dir/.$id.XXXXXX")" || die "could not write in the inbox" 1
    if [ "$fmt" = json ]; then
        jq -n --argjson h "$hdr" --argjson i "$items" '{header: $h, items: $i}' >"$tmp"
    else
        { jq -r '"# Data request \(.request)", "", "- source: \(.source)", "- request: \(.request)", "- at: \(.at)",
                 "- placeholders used: \(.placeholders | join(", ") | if . == "" then "none" else . end)", "", "---", ""' <<<"$hdr"
          printf '%s\n' "$san"; } >"$tmp"
    fi
    if ! chmod 600 "$tmp" || ! mv -f "$tmp" "$ib"; then rm -f "$tmp"; die "could not write $ib" 1; fi
    dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --arg f "$ib" --arg at "$(now)" --argjson h "$hdr" '{id: $id, state: "written", inbox: $f, written_at: $at, header: ($h | del(.source, .request))}')" \
        "data request $id: the anonymized result is in the inbox ($(jq -r '.refused | length' <<<"$hdr") refused)"
    dr_req_audit "$repo" "$lane" "" "data request $id fetched and anonymized to the inbox"
    printf 'WRITTEN %s %s\n' "$id" "$ib"
}

# handoff --lane L --id ID [--repo DIR]: the orchestrator's check of a written inbox file before the lane
# gets it: the file is there, it passes sanitize --check, and it holds no raw word of the fetch (the
# hashes of fetch-write). Pass: HANDOFF <id> <file>, the lane is told the path and the header (.tell)
# and the protected fetch folder goes. Fail: the file goes, the request fails (exit 6).
cmd_handoff() {
    local repo="" lane="" id="" st ib pdir body hits hdr why=""
    repo="$(pwd)"
    while [ $# -gt 0 ]; do
        case "$1" in
            --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
            --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
            --id) need_value "$1" $#; id="$2"; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    [ -n "$lane" ] && [ -n "$id" ] || usage "$USAGE (handoff needs --lane and --id)"
    [[ "$id" =~ $DR_REQ_ID_RE ]] || usage "$USAGE (the id '$id' is no data request id)"
    repo="$(repo_or_home "$repo")"
    dr_req_lane "$repo" "$lane"
    st="$(dr_req_get "$id" state)" ib="$(dr_req_get "$id" inbox)"
    [ -n "$st" ] || die "NO REQUEST: $id is no data request of lane $lane" 6
    [ "$st" = written ] || { printf 'NOT WRITTEN: data request %s is %s; nothing is handed over.\n' "$id" "$st"; exit 6; }
    pdir="$(lane_dir "$repo")/protected/fetch/$id"
    case "$ib" in "$(lane_dir "$repo")/inbox/$id.json" | "$(lane_dir "$repo")/inbox/$id.md") ;; *) why="the inbox path is not the request's" ;; esac
    [ -n "$why" ] || [ -f "$ib" ] || why="no inbox file"
    if [ -z "$why" ]; then
        case "$ib" in
            *.json) body="$(jq -r '.items | .. | scalars | tostring' "$ib" 2>/dev/null)" || why="the inbox file does not parse"
                    hdr="$(jq -c '.header' "$ib" 2>/dev/null)" ;;
            *) body="$(awk 'f {print} /^---$/ {f = 1}' "$ib")"
               hdr="$(jq -cn --arg s "$(dr_req_get "$id" source)" --arg id "$id" --argjson h "$(dr_req_get "$id" header)" '$h + {source: $s, request: $id}')" ;;
        esac
    fi
    [ -n "$why" ] || printf '%s\n' "$body" | dr_leak_scan >/dev/null || why="PROTECTED TEXT: it still holds a PII shape"
    if [ -z "$why" ]; then
        [ -f "$pdir/raw.sha" ] || why="the hash list of the fetch is missing"
    fi
    if [ -z "$why" ]; then
        hits="$(printf '%s\n' "$body" | dr_tokens | dr_hash_lines "$pdir" | grep -cFx -f "$pdir/raw.sha" 2>/dev/null)"
        [ "${hits:-0}" -eq 0 ] || why="RAW VALUE: it holds $hits raw word(s) of the fetch"
    fi
    if [ -n "$why" ]; then
        rm -f "${ib:?}"
        rm -rf "${pdir:?}"
        dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --arg w "$why" --arg at "$(now)" '{id: $id, state: "failed", reason: $w, failed_at: $at, inbox: "",
            tell: "Data request \($id) failed: the anonymized result did not pass the check of the orchestrator. Nothing is handed over; the user is told."}')" \
            "data request $id failed at the hand-off: ${why%%:*}"
        dr_req_audit "$repo" "$lane" "" "data request $id failed at the hand-off: ${why%%:*}"
        printf 'NOT HANDED OVER %s: %s; the file is removed. Tell the user.\n' "$id" "$why"
        exit 6
    fi
    rm -rf "${pdir:?}"
    dr_req_write "$repo" "$lane" "$(jq -cn --arg id "$id" --arg f "$ib" --arg at "$(now)" --argjson h "$hdr" \
        '{id: $id, state: "handed-over", handed_at: $at,
          tell: ("Data request \($id): the anonymized data from \($h.source) is in \($f). Read only that file. Header: request \($id), at \($h.at), "
                 + "fields dropped: \(($h.fields_dropped // []) | join(", ") | if . == "" then "none" else . end), "
                 + "placeholders used: \(($h.placeholders // []) | join(", ") | if . == "" then "none" else . end), "
                 + "refused items: \(($h.refused // []) | join(", ") | if . == "" then "none" else . end). Go on with your task.")}')" \
        "data request $id handed over: $ib"
    dr_req_audit "$repo" "$lane" "" "data request $id handed over"
    printf 'HANDOFF %s %s\n' "$id" "$ib"
}

case "${1:-}" in
    fetch-write) shift; cmd_fetch_write "$@" ;;
    handoff) dr_refuse_lane_agent "$1"; shift; cmd_handoff "$@" ;;
    request) shift; cmd_request "$@" ;;
    protected-request) shift; cmd_protected_request "$@" ;;
    allow) dr_refuse_lane_agent "$1"; shift; cmd_decide_request allow "$@" ;;
    deny) dr_refuse_lane_agent "$1"; shift; cmd_decide_request deny "$@" ;;
    allow-fetch) dr_refuse_lane_agent "$1"; shift; cmd_allow_fetch "$@" ;;
    allow-action) dr_refuse_lane_agent "$1"; shift; cmd_allow_action "$@" ;;
    allow-lifecycle) dr_refuse_lane_agent "$1"; shift; cmd_allow_lifecycle "$@" ;;
    needs) shift; cmd_needs "$@" ;;
    pick) shift; cmd_pick "$@" ;;
    verify) shift; cmd_verify "$@" ;;
    guard) shift; cmd_guard "$@" ;;
    setup) shift; cmd_setup "$@" ;;
    mark) shift; cmd_mark "$@" ;;
    declare) shift; cmd_declare "$@" ;;
    weakening) shift; cmd_weakening "$@" ;;
    status) shift; cmd_status "$@" ;;
    profiles) shift; cmd_profiles "$@" ;;
    check) shift; cmd_check "$@" ;;
    hash) shift; cmd_hash "$@" ;;
    keep) shift; cmd_keep "$@" ;;
    sanitize) shift; cmd_sanitize "$@" ;;
    scrub) shift; cmd_scrub "$@" ;;
    leak-check) shift; cmd_leak_check "$@" ;;
    strict-check) shift; cmd_strict_check "$@" ;;
    purge) shift; cmd_purge "$@" ;;
    new-lane) shift; cmd_new_lane "$@" ;;
    *) usage "$USAGE" ;;
esac

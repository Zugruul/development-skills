#!/usr/bin/env bash
# section-engineparity.sh -- sourced by run-tests.sh; do not run standalone.
# The golden check of the Rust move: each ported command runs once through its bash body
# (HERDR_GRAPH_ENGINE=bash) and once through the Rust binary (HERDR_GRAPH_ENGINE=rust) on the same
# input; stdout, stderr and the exit code must be byte-equal. The bash body is the reference.
# It needs a built binary (HERDR_GRAPH_BIN, else engine/target/release/herdr-graph): without one it
# says SKIP and checks only the fallback to bash (build it: scripts/engine-preflight.sh build). CI
# builds it first.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/scripts/src/bin.sh
P_BIN="$(bash -c '. "$1/scripts/src/bin.sh" && bin_path' _ "$PLUGIN")"
if [ -z "$P_BIN" ]; then
    echo "SKIP engineparity: no engine binary (scripts/engine-preflight.sh build, or HERDR_GRAPH_BIN)"
    out="$(HERDR_GRAPH_ENGINE=auto bash "$PLUGIN/scripts/wait.sh" --timeout 5 --file "$PLUGIN" 2>&1)"; rc=$?
    check_rc "no binary, HERDR_GRAPH_ENGINE=auto: the bash body runs (exit 0)" 0 "$rc"
    check_eq "no binary, HERDR_GRAPH_ENGINE=auto: its output alone" "DONE file $PLUGIN" "$out"
else
    P_TMP="$(mktemp -d)"
    : >"$P_TMP/here"
    printf 'line one\nALL PASS\n' >"$P_TMP/log"
    sleep 300 &
    P_PID=$!

    # parity NAME SCRIPT ARGS...: the same call through bash and through the binary
    parity() {
        local name="$1" script="$2" b_out b_err b_rc r_out r_err r_rc
        shift 2
        HERDR_GRAPH_ENGINE=bash bash "$PLUGIN/scripts/$script" "$@" >"$P_TMP/b.out" 2>"$P_TMP/b.err"; b_rc=$?
        HERDR_GRAPH_ENGINE=rust HERDR_GRAPH_BIN="$P_BIN" bash "$PLUGIN/scripts/$script" "$@" >"$P_TMP/r.out" 2>"$P_TMP/r.err"; r_rc=$?
        b_out="$(cat "$P_TMP/b.out")" b_err="$(cat "$P_TMP/b.err")" r_out="$(cat "$P_TMP/r.out")" r_err="$(cat "$P_TMP/r.err")"
        check_rc "$name: the same exit code" "$b_rc" "$r_rc"
        check_eq "$name: the same stdout" "$b_out" "$r_out"
        check_eq "$name: the same stderr" "$b_err" "$r_err"
        cmp -s "$P_TMP/b.out" "$P_TMP/r.out" && cmp -s "$P_TMP/b.err" "$P_TMP/r.err"
        check_rc "$name: byte-equal (final newline included)" 0 "$?"
    }
    # parity_out NAME SCRIPT ARGS...: as parity, stdout and the exit code only: bash prints its own
    # arithmetic error lines (with its script path and line number) on stderr, a listed difference
    parity_out() {
        local name="$1" script="$2" b_rc r_rc
        shift 2
        HERDR_GRAPH_ENGINE=bash bash "$PLUGIN/scripts/$script" "$@" >"$P_TMP/b.out" 2>/dev/null; b_rc=$?
        HERDR_GRAPH_ENGINE=rust HERDR_GRAPH_BIN="$P_BIN" bash "$PLUGIN/scripts/$script" "$@" >"$P_TMP/r.out" 2>/dev/null; r_rc=$?
        check_rc "$name: the same exit code" "$b_rc" "$r_rc"
        check_eq "$name: the same stdout" "$(cat "$P_TMP/b.out")" "$(cat "$P_TMP/r.out")"
        cmp -s "$P_TMP/b.out" "$P_TMP/r.out"
        check_rc "$name: stdout byte-equal" 0 "$?"
    }

    echo "== parity: wait.sh usage and refusals =="
    parity "wait: no arguments" wait.sh
    parity "wait: a flag without its value" wait.sh --timeout
    parity "wait: no --timeout" wait.sh --file "$P_TMP/here"
    parity "wait: a timeout that is not whole seconds" wait.sh --timeout 1.5 --file "$P_TMP/here"
    parity "wait: an empty timeout" wait.sh --timeout "" --file "$P_TMP/here"
    parity "wait: nothing to wait on" wait.sh --timeout 5
    parity "wait: an unknown flag" wait.sh --timeout 5 --file "$P_TMP/here" --verbose yes
    parity "wait: --every 0" wait.sh --timeout 5 --every 0 --file "$P_TMP/here"
    parity "wait: --every not a number" wait.sh --timeout 5 --every x --file "$P_TMP/here"
    parity "wait: a pid that is not a number" wait.sh --timeout 5 --pid 12a
    parity "wait: an empty file name" wait.sh --timeout 5 --file ""

    echo "== parity: wait.sh conditions that hold =="
    parity "wait: a file that exists" wait.sh --timeout 5 --file "$P_TMP/here"
    parity "wait: a folder counts as there" wait.sh --timeout 5 --file "$P_TMP"
    parity "wait: a file that holds the text" wait.sh --timeout 5 --file "$P_TMP/log" --contains "ALL PASS"
    parity "wait: an empty --contains waits for the file only" wait.sh --timeout 5 --file "$P_TMP/here" --contains ""
    parity "wait: a file that is gone" wait.sh --timeout 5 --gone "$P_TMP/none"
    parity "wait: --gone wins over --file" wait.sh --timeout 5 --file "$P_TMP/none" --gone "$P_TMP/none"
    parity "wait: --pid wins over --file" wait.sh --timeout 5 --file "$P_TMP/here" --pid 999999999
    parity "wait: a pid that does not run" wait.sh --timeout 5 --pid 999999999
    parity "wait: the last value of a flag counts" wait.sh --timeout 5 --file "$P_TMP/none" --file "$P_TMP/here"
    parity "wait: a leading zero" wait.sh --timeout 010 --file "$P_TMP/here"

    echo "== parity: wait.sh conditions that never hold stop at the limit =="
    parity "wait: --timeout 0" wait.sh --timeout 0 --file "$P_TMP/none"
    parity "wait: a missing file" wait.sh --timeout 1 --every 1 --file "$P_TMP/none"
    parity "wait: a file without the text" wait.sh --timeout 1 --every 1 --file "$P_TMP/log" --contains "NEVER"
    parity "wait: a folder never holds text" wait.sh --timeout 1 --every 1 --file "$P_TMP" --contains "x"
    parity "wait: a file that stays" wait.sh --timeout 1 --every 1 --gone "$P_TMP/here"
    parity "wait: a pid that runs on" wait.sh --timeout 1 --every 1 --pid "$P_PID"

    echo "== parity: wait.sh numbers that bash arithmetic reads in its own way =="
    parity_out "wait: --timeout 08, a missing file (bash: exit 1, no stdout)" wait.sh --timeout 08 --file "$P_TMP/none"
    parity_out "wait: --timeout 08, a file that exists" wait.sh --timeout 08 --file "$P_TMP/here"
    parity_out "wait: --every 09, a missing file (bash: TIMEOUT at once)" wait.sh --timeout 2 --every 09 --file "$P_TMP/none"
    parity "wait: --every 09, a file that exists" wait.sh --timeout 2 --every 09 --file "$P_TMP/here"
    parity "wait: --timeout 2^64 - 1 wraps to -1" wait.sh --timeout 18446744073709551615 --file "$P_TMP/none"
    P_START=$SECONDS
    HERDR_GRAPH_ENGINE=rust HERDR_GRAPH_BIN="$P_BIN" bash "$PLUGIN/scripts/wait.sh" --timeout 6 --every 09 --file "$P_TMP/none" >/dev/null 2>&1
    check_rc "wait: --every 09 stops after the first look, as bash does (under 3 s)" 0 "$(( SECONDS - P_START < 3 ? 0 : 1 ))"

    echo "== parity: wait.sh on paths and pids at the edge =="
    ln -s "$P_TMP/none" "$P_TMP/dangling"
    parity "wait: a broken symlink is not there" wait.sh --timeout 0 --file "$P_TMP/dangling"
    parity "wait: a broken symlink counts as gone" wait.sh --timeout 5 --gone "$P_TMP/dangling"
    ln -s "$P_TMP/log" "$P_TMP/link"
    parity "wait: --contains reads through a symlink" wait.sh --timeout 5 --file "$P_TMP/link" --contains "ALL PASS"
    printf 'ALL PASS\n' >"$P_TMP/locked"
    chmod 000 "$P_TMP/locked"
    if [ -r "$P_TMP/locked" ]; then
        echo "SKIP wait: an unreadable file (this user reads every file)"
    else
        parity "wait: an unreadable file never holds the text" wait.sh --timeout 0 --file "$P_TMP/locked" --contains "ALL PASS"
        parity "wait: an unreadable file is there" wait.sh --timeout 5 --file "$P_TMP/locked"
    fi
    chmod 600 "$P_TMP/locked"
    parity "wait: --contains text that starts with a dash" wait.sh --timeout 0 --file "$P_TMP/log" --contains "-e ALL"
    parity "wait: --contains text with a newline matches either line" wait.sh --timeout 5 --file "$P_TMP/log" --contains $'NEVER\nline one'
    parity "wait: --contains on an empty file" wait.sh --timeout 0 --file "$P_TMP/here" --contains $'x\n'
    : >"$P_TMP/name"$'\xff'
    parity "wait: a path that is not UTF-8" wait.sh --timeout 5 --file "$P_TMP/name"$'\xff'
    parity "wait: a missing path that is not UTF-8" wait.sh --timeout 0 --file "$P_TMP/none"$'\xff'
    parity "wait: --pid 0 (the process group runs)" wait.sh --timeout 0 --pid 0
    parity "wait: --pid with leading zeros" wait.sh --timeout 0 --pid "0$P_PID"
    parity "wait: --pid past the pid range" wait.sh --timeout 0 --pid 99999999999999999999
    # a zombie: its parent never reaps it, so kill -0 still finds it, in bash and in the binary. The
    # wait is for a whole line ($'\n': any line), not only the file: perl opens it before it writes
    perl -e 'my $c = fork; exit 0 unless $c; open my $f, ">", shift or die; print $f "$c\n"; close $f; sleep 10' "$P_TMP/zombie" &
    P_ZP=$!
    bash "$PLUGIN/scripts/wait.sh" --timeout 5 --every 1 --file "$P_TMP/zombie" --contains $'\n' >/dev/null 2>&1
    check_eq "wait: the zombie's pid is known" "1" "$(grep -c '^[0-9][0-9]*$' "$P_TMP/zombie")"
    parity "wait: a zombie pid still runs" wait.sh --timeout 1 --every 1 --pid "$(cat "$P_TMP/zombie")"
    kill "$P_ZP" 2>/dev/null
    wait "$P_ZP" 2>/dev/null

    echo "== parity: wait.sh into a reader that went away =="
    # closed ENGINE PIPE [make]: the exit code of wait.sh whose stdout reader closed its stdin
    # first, with SIGPIPE at its default action (PIPE default) or ignored (PIPE ignore: a caller such
    # as the macOS CI runner leaves it so). perl sets SIGPIPE, as bash cannot undo an ignore that it
    # started with. With make, the reader makes the file only after it closed, so the DONE line
    # always meets a closed pipe; without it, the wait times out and the TIMEOUT line meets it.
    closed() {
        local later="$P_TMP/later.$1.$2" make="" limit=1
        rm -f "$later"
        [ -z "${3:-}" ] || make="$later" limit=10
        perl -e '$SIG{PIPE} = shift eq "ignore" ? "IGNORE" : "DEFAULT"; exec @ARGV or exit 127' "$2" \
            bash -c 'HERDR_GRAPH_ENGINE="$1" HERDR_GRAPH_BIN="$2" bash "$3/scripts/wait.sh" --timeout "$5" --every 1 --file "$4" 2>/dev/null | (exec 0<&-; [ -z "$6" ] || : >"$6"; sleep 3); echo "${PIPESTATUS[0]}"' \
            _ "$1" "$P_BIN" "$PLUGIN" "$later" "$limit" "$make"
    }
    if command -v perl >/dev/null 2>&1; then
        b_rc="$(closed bash default make)" r_rc="$(closed rust default make)"
        check_eq "wait into a closed pipe: bash dies of SIGPIPE (141)" 141 "$b_rc"
        check_eq "wait into a closed pipe: the same exit code" "$b_rc" "$r_rc"
        b_rc="$(closed bash ignore make)" r_rc="$(closed rust ignore make)"
        check_eq "wait into a closed pipe, SIGPIPE ignored: bash goes on to exit 0" 0 "$b_rc"
        check_eq "wait into a closed pipe, SIGPIPE ignored: the same exit code" "$b_rc" "$r_rc"
        b_rc="$(closed bash ignore)" r_rc="$(closed rust ignore)"
        check_eq "wait TIMEOUT into a closed pipe, SIGPIPE ignored: bash goes on to exit 124" 124 "$b_rc"
        check_eq "wait TIMEOUT into a closed pipe, SIGPIPE ignored: the same exit code" "$b_rc" "$r_rc"
    else
        echo "SKIP wait into a closed pipe: no perl to set SIGPIPE"
    fi
    unset -f closed

    echo "== parity: wait.sh with a closed stdout or stderr =="
    # the Rust runtime opens /dev/null on a closed fd 0, 1 or 2 when it starts; bash writes to the
    # closed fd and fails: the exit code stays equal (bash's write error line is a listed difference)
    # shut ENGINE REDIRECT ARGS...: the exit code of wait.sh with the fd that REDIRECT closes
    shut() {
        local engine="$1" redirect="$2"
        shift 2
        HERDR_GRAPH_ENGINE="$engine" HERDR_GRAPH_BIN="$P_BIN" bash -c 'r="$1"; shift; case "$r" in out) exec >&- ;; err) exec 2>&- ;; esac; exec bash "$@"' _ "$redirect" "$PLUGIN/scripts/wait.sh" "$@" >/dev/null 2>&1
        echo "$?"
    }
    check_eq "wait, closed stdout, DONE: the same exit code" "$(shut bash out --timeout 1 --file "$P_TMP/here")" "$(shut rust out --timeout 1 --file "$P_TMP/here")"
    check_eq "wait, closed stdout, TIMEOUT: the same exit code" "$(shut bash out --timeout 0 --file "$P_TMP/none")" "$(shut rust out --timeout 0 --file "$P_TMP/none")"
    check_eq "wait, closed stderr, usage: the same exit code" "$(shut bash err --timeout x)" "$(shut rust err --timeout x)"
    unset -f shut

    echo "== wait: the pid check without kill in PATH (the binary alone: wait.sh needs PATH) =="
    out="$(env PATH=/nonexistent "$P_BIN" wait --timeout 1 --every 1 --pid "$P_PID" 2>&1)"; rc=$?
    check_rc "no kill in PATH, a pid that runs: exit 124" 124 "$rc"
    check_eq "no kill in PATH, a pid that runs: the TIMEOUT line" "TIMEOUT wait.sh: pid $P_PID still runs after 1 s" "$out"
    out="$(env PATH=/nonexistent "$P_BIN" wait --timeout 1 --every 1 --pid 999999999 2>&1)"; rc=$?
    check_rc "no kill in PATH, a pid that does not run: exit 0 (from /bin/kill)" 0 "$rc"
    check_eq "no kill in PATH, a pid that does not run: DONE" "DONE pid 999999999" "$out"
    # pid 1 of another user: kill -0 fails (permission denied), so bash reads it as not running
    if ! kill -0 1 2>/dev/null; then
        out="$(env PATH=/nonexistent "$P_BIN" wait --timeout 1 --every 1 --pid 1 2>&1)"; rc=$?
        check_rc "no kill in PATH, another user's pid: exit 0, as kill -0 says" 0 "$rc"
        check_eq "no kill in PATH, another user's pid: DONE" "DONE pid 1" "$out"
    fi

    echo "== parity: the binary's own commands =="
    out="$("$P_BIN" version 2>&1)"; rc=$?
    check_rc "herdr-graph version: exit 0" 0 "$rc"
    check "herdr-graph version: names itself" "herdr-graph " "$out"
    out="$("$P_BIN" commands 2>&1)"
    # shellcheck source=plugins/herdr-graph-engineering/scripts/src/bin.sh
    check_eq "herdr-graph commands: the ported list of bin.sh" "$(bash -c '. "$1/scripts/src/bin.sh" && printf "%s\n" $BIN_PORTED' _ "$PLUGIN")" "$out"
    out="$("$P_BIN" frobnicate 2>&1)"; rc=$?
    check_rc "herdr-graph frobnicate: exit 2" 2 "$rc"
    check "herdr-graph frobnicate: says so" "herdr-graph: unknown command frobnicate" "$out"
    out="$("$P_BIN" 2>&1)"; rc=$?
    check_rc "herdr-graph alone: exit 2" 2 "$rc"
    check "herdr-graph alone: usage" "usage: herdr-graph" "$out"

    echo "== parity: epics, lanes, ticks and Herdr's lists write the same bytes =="
    # the same story once per engine, in the same folder: epics, lanes with an epic and a priority, a
    # queued lane of a parked epic, an undo, and ticks that write the view, view-epics.json and the
    # lists. Every file and every request to the stub Herdr is compared. Only the clock is masked
    # (times, and the ids made of a time and a pid)
    P_W="$P_TMP/w"
    # w SCRIPT ARGS...: one script in the world, with the engine P_ENGINE
    w() {
        local s="$1"
        shift
        (cd "$P_W/shop" && env -u HERDR_CONFIG_PATH -u HERDR_GRAPH_ENGINE_BASH PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$P_W" GH_STUB_DIR="$P_W" \
            HERDR_SOCKET_PATH="$P_W/s.sock" XDG_STATE_HOME="$P_W/state" XDG_CONFIG_HOME="$P_W/config" HERDR_GRAPH_JSON_CACHE="$P_W/jcache" \
            HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 NO_COLOR=1 HERDR_GRAPH_ENGINE="$P_ENGINE" HERDR_GRAPH_BIN="$P_BIN" \
            bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1)
    }
    # wagent KEY NAME PANE SPACE SESSION: a live Claude Code agent in the stub Herdr; NAME "-": it has no name
    wagent() {
        jq -c --arg k "$1" --arg n "$2" --arg p "$3" --arg w "$4" --arg s "$5" '.agents[$k] = {name: (if $n == "-" then null else $n end), pane_id: $p, workspace_id: $w,
            agent: "claude", agent_status: "working", state_change_seq: 3, cwd: "/w/\($k)", screen: "x", agent_session: {value: $s}}' "$P_W/state.json" >"$P_W/state.new" && mv "$P_W/state.new" "$P_W/state.json"
    }
    # story ENGINE: plays the story and keeps its files, masked, in $P_TMP/story.ENGINE
    story() {
        local P_ENGINE="$1" keep="$P_TMP/story.$1" srv="" f l
        rm -rf "${P_W:?}" "${keep:?}"
        mkdir -p "$P_W/shop" "$P_W/config/herdr" "$keep"
        git init -q -b main "$P_W/shop"
        GIT_AUTHOR_DATE=2026-01-01T00:00:00Z GIT_COMMITTER_DATE=2026-01-01T00:00:00Z git -C "$P_W/shop" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
        jq -cn --arg t "$P_W" '{agents: {}, workspaces: [["wS", "shop", false], ["wS2", "two", true], ["wS1", "one", true]
            | {workspace_id: .[0], label: .[1], agent_status: "idle", worktree: {repo_key: "\($t)/shop/.git", repo_name: "shop", repo_root: "\($t)/shop", checkout_path: "\($t)/wt/\(.[1])", is_linked_worktree: .[2]}}]}' >"$P_W/state.json"
        : >"$P_W/calls.log"
        : >"$P_W/socket.log"
        if command -v perl >/dev/null 2>&1; then
            HERDR_STUB_DIR="$P_W" perl -MIO::Socket::UNIX -e 'chdir $ARGV[0] or die; my $l = IO::Socket::UNIX->new(Local => "s.sock", Listen => 20) or die "listen: $!";
                while (my $c = $l->accept) { my $q = <$c>; next unless defined $q; chomp $q; open(my $p, "-|", "bash", $ARGV[1], $q) or next; { local $/; print $c scalar <$p>; } close $p; close $c; }' \
                "$P_W" "$FIX/stub-herdr/socket.sh" >/dev/null 2>&1 &
            srv=$!
            bash "$PLUGIN/scripts/wait.sh" --timeout 5 --every 1 --file "$P_W/s.sock" >/dev/null 2>&1
        fi
        {
            w herdr-lists config | sed -n '/^\[ui\.sidebar\.spaces\]/,/^# end/p' >"$P_W/cfg"
            mv "$P_W/cfg" "$P_W/config/herdr/config.toml"
            w epic make initiative --name "Sell more"
            w epic make epic --name "Fast checkout" --done "A buyer pays in one step" --initiative sell-more
            w epic make epic --name "New look" --done "Each page has the new style"
            w lane new --lane one --pattern solo --idea "work on one" --gate true --owner graph --input epic=fast-checkout
            w lane new --lane two --pattern solo --idea "work on two" --gate true
            w lane new --lane later --pattern solo --idea "work later" --gate true --queued --after user --branch feat/later --brief "$P_TMP/log" --input "epic=New look"
            for l in one two; do w lane set --lane "$l" --key workspace --value "wS$([ "$l" = one ] && echo 1 || echo 2)"; done
            w lane set --lane two --key epic --value "New look"
            w lane set --lane two --key priority --value high
            w engine tick --repo "$P_W/shop" --no-gh
            w epic park new-look
            w engine tick --repo "$P_W/shop" --no-gh
            w epic undo
            w epic rename fast-checkout --name "One-step checkout"
            w lane set --lane one --key epic --value nope
            w lane pause --lane two --value pause --text "waits for the design"
            w engine tick --repo "$P_W/shop" --no-gh
            # the orchestrator, and an agent that the user closes and resumes: Herdr shows it with no name
            wagent graph graph wS:p1 wS sess-graph
            w session set --key pane --value wS:p1
            w session set --key orchestrator --value graph
            wagent one claude-one wS1:p1 wS1 sess-one
            w lane own --lane one --kind agent --id claude-one --pane wS1:p1
            w lane node --lane one --node impl --status running --agent claude-one
            w engine tick --repo "$P_W/shop" --no-gh
            jq -c 'del(.agents.one)' "$P_W/state.json" >"$P_W/state.new" && mv "$P_W/state.new" "$P_W/state.json"
            w notify reconcile --session graph
            cp "$P_W/state/herdr-graph/sessions/graph.events.json" "$P_W/gone.json"
            wagent one - wS1:p1 wS1 sess-one
            w notify reconcile --session graph
            cp "$P_W/state/herdr-graph/sessions/graph.events.json" "$P_W/back.json"
            w herdr-lists startup
            w epic show --all
        } >"$P_W/said" 2>&1
        [ -z "$srv" ] || { kill "$srv"; wait "$srv"; } 2>/dev/null
        for f in said state.json calls.log socket.log gone.json back.json state/herdr-graph/epics/epics.yaml state/herdr-graph/epics/epics.json state/herdr-graph/epics/history.jsonl \
            shop/.git/herdr-graph/{one,two,later}.yaml shop/.git/herdr-graph/{view,view-panel,view-epics}.json; do
            sed -E -e 's/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z/TIME/g' -e 's/(^|[^0-9])1[0-9]{9}(-[0-9]+)?/\11111111111/g' "$P_W/$f" >"$keep/${f##*/}" 2>/dev/null
        done
    }
    story bash
    story rust
    for f in said state.json calls.log socket.log gone.json back.json epics.yaml epics.json history.jsonl one.yaml two.yaml later.yaml view.json view-panel.json view-epics.json; do
        [ "$f" != socket.log ] || command -v perl >/dev/null 2>&1 || continue
        check "the story wrote $f" "some" "$([ -s "$P_TMP/story.bash/$f" ] && echo some || echo nothing)"
        check_eq "$f: the same bytes in both modes" "" "$(diff "$P_TMP/story.bash/$f" "$P_TMP/story.rust/$f" 2>&1 | head -5)"
    done
    check "the lane file holds its epic" "epic: new-look" "$(cat "$P_TMP/story.rust/two.yaml")"
    check_eq "the view holds the epic and the priority" "new-look high" "$(jq -r '[.. | objects | select(.lane? == "two" and has("priority"))][0] | "\(.epic) \(.priority)"' "$P_TMP/story.rust/view.json")"
    check_eq "a paused lane: its reason, and no name of who paused it (the pane is no orchestrator's)" "waits for the design -" "$(yq -o=json '.' "$P_W/shop/.git/herdr-graph/two.yaml" | jq -r '"\(.paused.text) \(.paused.by // "-")"')"
    check "the lists pass wrote to Herdr" "report-metadata" "$(cat "$P_TMP/story.rust/calls.log")"
    check "the agent that was closed is gone" "gone" "$(jq -r '[.open[] | select(.lane == "one") | .reason] | join(" ")' "$P_TMP/story.rust/gone.json")"
    check_eq "resumed: it has its recorded name again" "claude-one" "$(jq -r '.agents.one.name // "none"' "$P_TMP/story.rust/state.json")"
    check_eq "resumed: its gone event is closed" "" "$(jq -r '.open[] | select(.lane == "one" and .reason == "gone") | .reason' "$P_TMP/story.rust/back.json")"
    if command -v perl >/dev/null 2>&1; then
        check_eq "the agents list: the orchestrator has the first rank and its text" "0-graph orchestrator" "$(jq -r '.agents.graph.tokens | "\(.graph_rank) \(.task_step)"' "$P_TMP/story.rust/state.json")"
    fi
    unset -f w wagent story

    kill "$P_PID" 2>/dev/null
    wait "$P_PID" 2>/dev/null
    rm -rf "${P_TMP:?}"
    unset -f parity parity_out
fi

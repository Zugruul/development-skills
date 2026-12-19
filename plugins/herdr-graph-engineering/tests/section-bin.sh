#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: code for bash -c
# section-bin.sh -- sourced by run-tests.sh; do not run standalone.
# The engine switch (scripts/src/bin.sh, plan revision 3 of the Rust move): a ported script runs
# the Rust binary herdr-graph only when HERDR_GRAPH_ENGINE is auto or rust and a binary resolves;
# the bash body is the default and the fallback. A fake binary stands in for the real one here, so
# the section needs no Rust toolchain; section-engineparity.sh compares the real binary.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

B_TMP="$(mktemp -d)"
mkdir -p "$B_TMP/bin"
cat >"$B_TMP/bin/herdr-graph" <<'EOF'
#!/usr/bin/env bash
printf 'FAKE ENGINE %s\n' "$*"
exit 7
EOF
chmod +x "$B_TMP/bin/herdr-graph"
: >"$B_TMP/done"
# bw ENV... -- runs wait.sh on a file that exists, with only the switch variables given
bw() {
    local envs=()
    while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done
    env -u HERDR_GRAPH_ENGINE -u HERDR_GRAPH_BIN -u HERDR_GRAPH_ENGINE_BASH ${envs[@]+"${envs[@]}"} \
        bash "$PLUGIN/scripts/wait.sh" --timeout 5 --file "$B_TMP/done" 2>&1
}

echo "== bin: the bash engine is the default =="
out="$(bw --)"; rc=$?
check_rc "no switch: the bash body runs" 0 "$rc"
check_eq "no switch: the bash output" "DONE file $B_TMP/done" "$out"
out="$(bw HERDR_GRAPH_BIN="$B_TMP/bin/herdr-graph" --)"; rc=$?
check_eq "a binary alone does not switch: the bash output" "DONE file $B_TMP/done" "$out"
out="$(bw HERDR_GRAPH_ENGINE=bash HERDR_GRAPH_BIN="$B_TMP/bin/herdr-graph" --)"; rc=$?
check_eq "HERDR_GRAPH_ENGINE=bash: the bash output" "DONE file $B_TMP/done" "$out"

echo "== bin: auto runs the binary when it resolves, else bash =="
out="$(bw HERDR_GRAPH_ENGINE=auto HERDR_GRAPH_BIN="$B_TMP/bin/herdr-graph" --)"; rc=$?
check_rc "auto with a binary: its exit code" 7 "$rc"
check_eq "auto with a binary: the command and every argument" "FAKE ENGINE wait --timeout 5 --file $B_TMP/done" "$out"
out="$(bw HERDR_GRAPH_ENGINE=auto HERDR_GRAPH_BIN="$B_TMP/bin/none" --)"; rc=$?
check_rc "auto, HERDR_GRAPH_BIN missing: the bash body" 0 "$rc"
check_eq "auto, HERDR_GRAPH_BIN missing: quiet, the bash output" "DONE file $B_TMP/done" "$out"

echo "== bin: rust runs the binary, or fails with one clear line =="
out="$(bw HERDR_GRAPH_ENGINE=rust HERDR_GRAPH_BIN="$B_TMP/bin/herdr-graph" --)"; rc=$?
check_rc "rust with a binary: its exit code" 7 "$rc"
out="$(bw HERDR_GRAPH_ENGINE=rust HERDR_GRAPH_BIN="$B_TMP/bin/none" --)"; rc=$?
check_rc "rust, no binary: exit 127" 127 "$rc"
check "rust, no binary: names the switch" "HERDR_GRAPH_ENGINE=rust" "$out"
check "rust, no binary: names the build command" "engine-preflight.sh build" "$out"
check_absent "rust, no binary: the bash body does not run" "DONE file" "$out"

echo "== bin: a binary that resolves but cannot run =="
# an ELF header, then garbage: exec fails with "Exec format error"
printf '\177ELF\002\001\001\000garbage, not a program\n' >"$B_TMP/bin/broken"
chmod +x "$B_TMP/bin/broken"
out="$(bw HERDR_GRAPH_ENGINE=auto HERDR_GRAPH_BIN="$B_TMP/bin/broken" --)"; rc=$?
check_rc "auto, a binary that cannot run: the bash body" 0 "$rc"
check "auto, a binary that cannot run: the bash output" "DONE file $B_TMP/done" "$out"
out="$(bw HERDR_GRAPH_ENGINE=rust HERDR_GRAPH_BIN="$B_TMP/bin/broken" --)"; rc=$?
check_rc "rust, a binary that cannot run: exit 126" 126 "$rc"
check "rust, a binary that cannot run: one line says so" "herdr-graph: HERDR_GRAPH_ENGINE=rust but $B_TMP/bin/broken cannot run (exec failed)" "$out"
check_absent "rust, a binary that cannot run: the bash body does not run" "DONE file" "$out"

echo "== bin: the binary learns how the caller left SIGPIPE =="
# bash cannot trap a signal that was ignored when it started, and keeps it ignored; the Rust runtime
# ignores SIGPIPE in every case, so bin_exec tells the binary in HERDR_GRAPH_SIGPIPE
printf '#!/usr/bin/env bash\nprintf "SIGPIPE %%s\\n" "${HERDR_GRAPH_SIGPIPE-unset}"\n' >"$B_TMP/bin/sigpipe"
chmod +x "$B_TMP/bin/sigpipe"
# bp default|ignore ENV...: bw with SIGPIPE at its default action or ignored (perl sets it, as bash
# cannot undo an ignore that it started with)
bp() {
    local pipe="$1"
    shift
    perl -e '$SIG{PIPE} = shift eq "ignore" ? "IGNORE" : "DEFAULT"; exec @ARGV or exit 127' "$pipe" \
        env -u HERDR_GRAPH_ENGINE -u HERDR_GRAPH_BIN -u HERDR_GRAPH_ENGINE_BASH "$@" \
        bash "$PLUGIN/scripts/wait.sh" --timeout 5 --file "$B_TMP/done" 2>&1
}
if command -v perl >/dev/null 2>&1; then
    out="$(bp default HERDR_GRAPH_ENGINE=rust HERDR_GRAPH_BIN="$B_TMP/bin/sigpipe")"
    check_eq "SIGPIPE at its default action: HERDR_GRAPH_SIGPIPE=default" "SIGPIPE default" "$out"
    out="$(bp ignore HERDR_GRAPH_ENGINE=rust HERDR_GRAPH_BIN="$B_TMP/bin/sigpipe")"
    check_eq "SIGPIPE ignored by the caller: HERDR_GRAPH_SIGPIPE=ignore" "SIGPIPE ignore" "$out"
    out="$(bp default HERDR_GRAPH_ENGINE=auto HERDR_GRAPH_BIN="$B_TMP/bin/sigpipe" HERDR_GRAPH_SIGPIPE=ignore)"
    check_eq "a stale HERDR_GRAPH_SIGPIPE of the caller is replaced" "SIGPIPE default" "$out"
    out="$(bp ignore HERDR_GRAPH_ENGINE=auto HERDR_GRAPH_BIN="$B_TMP/bin/none")"
    check_eq "auto falls back to bash: the bash body runs" "DONE file $B_TMP/done" "$out"
else
    echo "SKIP bin SIGPIPE: no perl to set SIGPIPE"
fi
unset -f bp

echo "== bin: one command back to bash =="
out="$(bw HERDR_GRAPH_ENGINE=rust HERDR_GRAPH_BIN="$B_TMP/bin/herdr-graph" HERDR_GRAPH_ENGINE_BASH="lane wait" --)"; rc=$?
check_rc "HERDR_GRAPH_ENGINE_BASH names wait: the bash body" 0 "$rc"
check_eq "HERDR_GRAPH_ENGINE_BASH names wait: the bash output" "DONE file $B_TMP/done" "$out"
out="$(bw HERDR_GRAPH_ENGINE=rust HERDR_GRAPH_BIN="$B_TMP/bin/herdr-graph" HERDR_GRAPH_ENGINE_BASH="waiting" --)"; rc=$?
check_rc "HERDR_GRAPH_ENGINE_BASH matches whole names only" 7 "$rc"

echo "== bin: an unknown switch value runs bash and says so =="
out="$(bw HERDR_GRAPH_ENGINE=fast HERDR_GRAPH_BIN="$B_TMP/bin/herdr-graph" --)"; rc=$?
check_rc "HERDR_GRAPH_ENGINE=fast: the bash body" 0 "$rc"
check "HERDR_GRAPH_ENGINE=fast: one line says why" "HERDR_GRAPH_ENGINE=fast is not auto, rust or bash" "$out"

echo "== bin: a command that is not ported never reaches the binary =="
# shellcheck source=plugins/herdr-graph-engineering/scripts/src/bin.sh
out="$(HERDR_GRAPH_ENGINE=rust HERDR_GRAPH_BIN="$B_TMP/bin/herdr-graph" bash -c '. "$1/scripts/src/bin.sh" && bin_exec lane show && echo BASH BODY' _ "$PLUGIN" 2>&1)"; rc=$?
check_rc "rust, unported lane: the bash body" 0 "$rc"
check_eq "rust, unported lane: the bash output" "BASH BODY" "$out"

echo "== bin: the binary resolves from the plugin's own build =="
B_PLUG="$B_TMP/plugin"
mkdir -p "$B_PLUG/scripts/src" "$B_PLUG/engine/target/release"
cp "$PLUGIN/scripts/src/bin.sh" "$B_PLUG/scripts/src/"
cp "$B_TMP/bin/herdr-graph" "$B_PLUG/engine/target/release/herdr-graph"
out="$(env -u HERDR_GRAPH_BIN HERDR_GRAPH_ENGINE=auto bash -c '. "$1/scripts/src/bin.sh" && bin_exec wait --x' _ "$B_PLUG" 2>&1)"; rc=$?
check_rc "auto, engine/target/release/herdr-graph: runs it" 7 "$rc"
check_eq "auto, engine/target/release/herdr-graph: the command" "FAKE ENGINE wait --x" "$out"
out="$(env -u HERDR_GRAPH_BIN bash -c '. "$1/scripts/src/bin.sh" && bin_path' _ "$B_PLUG" 2>&1)"; rc=$?
check_eq "bin_path names the build" "$B_PLUG/engine/target/release/herdr-graph" "$out"
rm -f "$B_PLUG/engine/target/release/herdr-graph"
out="$(env -u HERDR_GRAPH_BIN bash -c '. "$1/scripts/src/bin.sh" && bin_path' _ "$B_PLUG" 2>&1)"; rc=$?
check_rc "bin_path, no build: exit 1" 1 "$rc"

echo "== bin: the ported list and the shims agree =="
# shellcheck source=plugins/herdr-graph-engineering/scripts/src/bin.sh
ported="$(bash -c '. "$1/scripts/src/bin.sh" && echo $BIN_PORTED' _ "$PLUGIN")"
for c in $ported; do
    check "ported $c: $c.sh starts with the bin.sh line" "bin_exec $c \"\$@\"" "$(head -20 "$PLUGIN/scripts/$c.sh")"
done
for f in "$PLUGIN"/scripts/*.sh; do
    grep -q '^[^#]*bin_exec ' "$f" || continue
    c="$(basename "$f" .sh)"
    check "shim $c.sh: in BIN_PORTED" " $c " " $ported "
done
check "the Rust command table lists the same commands" "$(tr ' ' '\n' <<<"$ported" | sort | tr '\n' ' ')" \
    "$(grep -o '("[a-z-]*", [a-z_]*::run)' "$PLUGIN/engine/crates/cli/src/commands.rs" | cut -d'"' -f2 | sort | tr '\n' ' ')"

echo "== bin: bash 3.2, no unsafe Rust =="
check_absent "bin.sh: no associative arrays" "declare -A" "$(cat "$PLUGIN/scripts/src/bin.sh")"
check "every crate forbids unsafe code" "unsafe_code = \"forbid\"" "$(cat "$PLUGIN/engine/Cargo.toml")"
check_eq "no unsafe keyword in the engine sources" "" "$(grep -rnw 'unsafe' "$PLUGIN/engine/crates" --include='*.rs' | grep -v '^[^:]*:[0-9]*: *//')"

rm -rf "${B_TMP:?}"
unset -f bw

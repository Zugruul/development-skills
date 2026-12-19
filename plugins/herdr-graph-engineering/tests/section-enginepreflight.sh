#!/usr/bin/env bash
# section-enginepreflight.sh -- sourced by run-tests.sh; do not run standalone.
# engine-preflight.sh: the Rust toolchain check, the install into the user's home (rustup, no sudo)
# and the build of the engine binary. Stubs stand in for rustup, cargo, rustc and curl: the section
# never downloads and never builds, and it runs on a copy of the plugin's scripts.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

E_TMP="$(mktemp -d)"
E_PLUG="$E_TMP/plugin"
mkdir -p "$E_PLUG/scripts/src" "$E_PLUG/engine/crates/cli/src" "$E_TMP/stub" "$E_TMP/log"
cp "$PLUGIN/scripts/engine-preflight.sh" "$E_PLUG/scripts/"
cp "$PLUGIN/scripts/src/bin.sh" "$E_PLUG/scripts/src/"
cp "$PLUGIN/engine/rust-toolchain.toml" "$E_PLUG/engine/"
: >"$E_PLUG/engine/Cargo.toml"
: >"$E_PLUG/engine/crates/cli/src/main.rs"
E_CHANNEL="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$PLUGIN/engine/rust-toolchain.toml")"
check "rust-toolchain.toml pins a release (not stable or nightly)" "." "$E_CHANNEL"
check "rust-toolchain.toml asks for clippy and rustfmt" "clippy" "$(grep components "$PLUGIN/engine/rust-toolchain.toml")"

# a stub rustup: knows the pinned toolchain when E_STATE/toolchain exists; logs every call
cat >"$E_TMP/stub/rustup" <<'EOF'
#!/usr/bin/env bash
printf 'rustup %s\n' "$*" >>"$E_LOG/calls"
case "$1" in
    toolchain)
        case "$2" in
            list) [ -f "$E_STATE/toolchain" ] && printf '%s-x86_64-unknown-linux-gnu (active)\n' "$E_CHANNEL"; exit 0 ;;
            install) : >"$E_STATE/toolchain"; : >"$E_STATE/components"; exit 0 ;;
        esac ;;
    component) [ -f "$E_STATE/components" ] && printf 'cargo-x86_64-unknown-linux-gnu\nclippy-x86_64-unknown-linux-gnu\nrustfmt-x86_64-unknown-linux-gnu\n'; exit 0 ;;
    run)
        shift 2
        if [ "$1" = cargo ] && [ "${2:-}" = build ]; then
            printf 'jobs=%s\n' "${CARGO_BUILD_JOBS:-}" >>"$E_LOG/calls"
            [ -f "$E_STATE/build-fails" ] && { echo "error: could not compile" >&2; exit 101; }
            mkdir -p target/release && printf '#!/bin/sh\necho built\n' >target/release/herdr-graph && chmod +x target/release/herdr-graph
            exit 0
        fi
        printf '%s 9.9.9\n' "$1"; exit 0 ;;
esac
exit 0
EOF
chmod +x "$E_TMP/stub/rustup"
# a stub curl: the rustup installer it prints puts the stub rustup into CARGO_HOME/bin
cat >"$E_TMP/stub/curl" <<'EOF'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >>"$E_LOG/calls"
printf 'printf "sh %%s\\n" "$*" >>"%s/calls"; mkdir -p "$CARGO_HOME/bin"; cp "%s" "$CARGO_HOME/bin/rustup"\n' "$E_LOG" "$E_STUB_RUSTUP"
EOF
chmod +x "$E_TMP/stub/curl"
export E_LOG="$E_TMP/log" E_STATE="$E_TMP/state" E_CHANNEL E_STUB_RUSTUP="$E_TMP/stub/rustup"
mkdir -p "$E_STATE"
ep() { env -u HERDR_GRAPH_BIN bash "$E_PLUG/scripts/engine-preflight.sh" "$@" 2>&1; }

echo "== engine-preflight: no toolchain: a clear message, exit 3, bash keeps working =="
out="$(CARGO_HOME="$E_TMP/cargo" GRAPH_RUSTUP=/nonexistent/rustup GRAPH_CARGO=/nonexistent/cargo GRAPH_RUSTC=/nonexistent/rustc ep check)"; rc=$?
check_rc "check, nothing installed: exit 3" 3 "$rc"
check "check: rustup missing" "RUST rustup missing" "$out"
check "check: names the install command" "engine-preflight.sh install" "$out"
check "check: says the bash engine keeps working" "the bash engine keeps working" "$out"
check "check: no binary" "ENGINE binary missing" "$out"
out="$(CARGO_HOME="$E_TMP/cargo" GRAPH_RUSTUP=/nonexistent/rustup GRAPH_CARGO=/nonexistent/cargo GRAPH_RUSTC=/nonexistent/rustc ep build)"; rc=$?
check_rc "build, nothing installed: exit 3" 3 "$rc"
check_absent "build, nothing installed: no binary" "BUILT" "$out"

echo "== engine-preflight: install puts rustup and the pinned toolchain into the home, no sudo =="
out="$(CARGO_HOME="$E_TMP/cargo" GRAPH_RUSTUP=/nonexistent/rustup GRAPH_CURL="$E_TMP/stub/curl" ep install)"; rc=$?
check_rc "install: exit 0" 0 "$rc"
calls="$(cat "$E_LOG/calls")"
check "install: fetches rustup over https only" "curl --proto =https --tlsv1.2 -sSf https://sh.rustup.rs" "$calls"
check "install: rustup-init without a profile change and without a default toolchain" "sh -y --no-modify-path --profile minimal --default-toolchain none" "$calls"
check "install: the pinned toolchain with clippy and rustfmt" "rustup toolchain install $E_CHANNEL --profile minimal --component clippy --component rustfmt" "$calls"
check_absent "install: never sudo" "sudo" "$calls"
# shellcheck disable=SC2016  # a literal $SUDO in the pattern
check_eq "the script runs no sudo" "" "$(grep -nE '(^|[;&|(] *)(sudo|"?\$SUDO"?) ' "$PLUGIN/scripts/engine-preflight.sh")"
check "install: ends with the check" "PREFLIGHT OK rust" "$out"

echo "== engine-preflight: a ready toolchain =="
: >"$E_LOG/calls"
out="$(GRAPH_RUSTUP="$E_TMP/stub/rustup" ep check)"; rc=$?
check_rc "check, toolchain ready: exit 0" 0 "$rc"
check "check: the pinned toolchain" "RUST toolchain $E_CHANNEL installed" "$out"
check "check: clippy" "RUST clippy ok" "$out"
check "check: rustfmt" "RUST rustfmt ok" "$out"
check "check: the switch's default" "ENGINE switch HERDR_GRAPH_ENGINE=bash (default)" "$(env -u HERDR_GRAPH_ENGINE -u HERDR_GRAPH_BIN GRAPH_RUSTUP="$E_TMP/stub/rustup" bash "$E_PLUG/scripts/engine-preflight.sh" check 2>&1)"
rm -f "$E_STATE/components"
out="$(GRAPH_RUSTUP="$E_TMP/stub/rustup" ep check)"; rc=$?
check_rc "check, no clippy or rustfmt: exit 3" 3 "$rc"
check "check: clippy missing" "RUST clippy missing" "$out"
: >"$E_STATE/components"

echo "== engine-preflight: build =="
: >"$E_LOG/calls"
out="$(GRAPH_RUSTUP="$E_TMP/stub/rustup" ep build)"; rc=$?
check_rc "build: exit 0" 0 "$rc"
check "build: names the binary" "BUILT $E_PLUG/engine/target/release/herdr-graph" "$out"
check "build: cargo build --release --locked with the pinned toolchain" "rustup run $E_CHANNEL cargo build --release --locked" "$(cat "$E_LOG/calls")"
check "build: 4 jobs by default (this host runs hot)" "jobs=4" "$(cat "$E_LOG/calls")"
: >"$E_LOG/calls"
out="$(GRAPH_RUSTUP="$E_TMP/stub/rustup" ep build --jobs 2)"; rc=$?
check "build --jobs 2: 2 jobs" "jobs=2" "$(cat "$E_LOG/calls")"
out="$(GRAPH_RUSTUP="$E_TMP/stub/rustup" ep path)"; rc=$?
check_rc "path: exit 0" 0 "$rc"
check_eq "path: the built binary" "$E_PLUG/engine/target/release/herdr-graph" "$out"
out="$(GRAPH_RUSTUP="$E_TMP/stub/rustup" ep check)"; rc=$?
check "check: the binary is fresh" "ENGINE binary $E_PLUG/engine/target/release/herdr-graph fresh" "$out"
touch_at 1577836800 "$E_PLUG/engine/target/release/herdr-graph"
out="$(GRAPH_RUSTUP="$E_TMP/stub/rustup" ep check)"; rc=$?
check "check: sources newer than the binary: stale" "ENGINE binary $E_PLUG/engine/target/release/herdr-graph stale" "$out"
: >"$E_STATE/build-fails"
out="$(GRAPH_RUSTUP="$E_TMP/stub/rustup" ep build)"; rc=$?
check_rc "build fails: exit 1" 1 "$rc"
check "build fails: one line, the bash engine keeps working" "FAILED engine build" "$out"
check "build fails: shows cargo's error" "could not compile" "$out"

echo "== engine-preflight: usage =="
out="$(ep frobnicate)"; rc=$?
check_rc "an unknown command: exit 2" 2 "$rc"
check "usage line" "usage: engine-preflight.sh" "$out"

rm -rf "${E_TMP:?}"
unset -f ep
unset E_LOG E_STATE E_CHANNEL E_STUB_RUSTUP

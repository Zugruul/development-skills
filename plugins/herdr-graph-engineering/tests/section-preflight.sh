#!/usr/bin/env bash
# section-preflight.sh -- sourced by run-tests.sh; do not run standalone.
# preflight.sh (start.sh runs it): the tools the installed plugins need (socat for the ui-design
# hub). A missing tool is installed only where nothing can prompt (brew without sudo, sudo -n
# apt-get), else one NEEDS YOU item with the exact command. Stub brew, apt-get and sudo.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== preflight: tools the installed plugins need =="

P_TMP="$(mktemp -d)"
P_BIN="$P_TMP/bin" && mkdir -p "$P_BIN"
# brew and apt-get: log the call and its environment, then "install" socat (exit $STUB_RC)
for t in brew apt-get; do
    cat >"$P_BIN/$t" <<EOF
#!/bin/sh
echo "$t \$* NONINTERACTIVE=\${NONINTERACTIVE:-} DEBIAN_FRONTEND=\${DEBIAN_FRONTEND:-}" >>"$P_TMP/calls.log"
[ "\${STUB_RC:-0}" -eq 0 ] || exit "\$STUB_RC"
printf '#!/bin/sh\nexit 0\n' >"$P_BIN/socat" && chmod +x "$P_BIN/socat"
EOF
done
# sudo: logs every call; "sudo -n true" succeeds only with SUDO_NOPASS=1; "sudo -n cmd" runs cmd
cat >"$P_BIN/sudo" <<EOF
#!/bin/sh
echo "sudo \$*" >>"$P_TMP/calls.log"
[ "\$1" = -n ] || { echo "sudo: a password is required" >&2; exit 1; }
shift
[ "\${SUDO_NOPASS:-0}" -eq 1 ] || { echo "sudo: a password is required" >&2; exit 1; }
exec "\$@"
EOF
chmod +x "$P_BIN"/*
pf() { # run preflight.sh with the stubs; socat missing unless the test makes it
    : >"$P_TMP/calls.log"
    GRAPH_SOCAT="$P_BIN/socat" GRAPH_BREW="${P_BREW:-/nonexistent/brew}" GRAPH_APT_GET="${P_APT:-/nonexistent/apt-get}" \
        GRAPH_SUDO="$P_BIN/sudo" bash "${P_SCRIPT:-$PLUGIN/scripts/preflight.sh}" --session pf 2>&1
}
needs() { bash "$PLUGIN/scripts/session.sh" show --json --session pf 2>/dev/null | jq -r '[.needs[]? | select(.title == "Install socat for the ui-design hub")] | length'; }
# start.sh writes the session before it runs the preflight
bash "$PLUGIN/scripts/session.sh" set --session pf --key scratch --value "$P_TMP" >/dev/null

printf '#!/bin/sh\nexit 0\n' >"$P_BIN/socat"; chmod +x "$P_BIN/socat"
out="$(pf)"; rc=$?
check_rc "socat present: exit 0" 0 "$rc"
check "socat present: OK, with the plugin that needs it" "PREFLIGHT OK socat (ui-design)" "$out"
check_absent "no install call" "install" "$(cat "$P_TMP/calls.log")"

rm -f "$P_BIN/socat"
out="$(P_BREW="$P_BIN/brew" P_APT="$P_BIN/apt-get" pf)"; rc=$?
check_rc "socat missing, brew present: exit 0" 0 "$rc"
check "brew installs it without sudo, non-interactive" "brew install socat NONINTERACTIVE=1" "$(cat "$P_TMP/calls.log")"
check_absent "no sudo next to brew" "sudo" "$(cat "$P_TMP/calls.log")"
check "and says so" "PREFLIGHT INSTALLED socat (ui-design): brew install socat" "$out"

rm -f "$P_BIN/socat"
out="$(SUDO_NOPASS=1 P_APT="$P_BIN/apt-get" pf)"
check "no brew, a password-free sudo: sudo -n apt-get install -y" "sudo -n env DEBIAN_FRONTEND=noninteractive $P_BIN/apt-get install -y socat" "$(cat "$P_TMP/calls.log")"
check "apt-get runs non-interactive" "apt-get install -y socat NONINTERACTIVE= DEBIAN_FRONTEND=noninteractive" "$(cat "$P_TMP/calls.log")"
check "and says so" "PREFLIGHT INSTALLED socat (ui-design): sudo -n apt-get install -y socat" "$out"
check_rc "no NEEDS YOU item after an install" 0 "$(needs)"

rm -f "$P_BIN/socat"
out="$(P_APT="$P_BIN/apt-get" pf)"; rc=$?
check_rc "sudo needs a password: still exit 0 (the start goes on)" 0 "$rc"
check "sudo is only asked with -n" "sudo -n true" "$(cat "$P_TMP/calls.log")"
check_absent "apt-get never runs" "apt-get install" "$(cat "$P_TMP/calls.log")"
check_absent "never a sudo without -n" "sudo apt-get" "$(cat "$P_TMP/calls.log")"
check "a NEEDS YOU item with the exact command" "PREFLIGHT NEEDS YOU socat (ui-design): sudo apt-get install -y socat" "$out"
check_rc "one NEEDS YOU item" 1 "$(needs)"
check "its text has the exact command" "sudo apt-get install -y socat" "$(bash "$PLUGIN/scripts/session.sh" show --json --session pf | jq -r '.needs[-1].text')"
pf >/dev/null
check_rc "a second start adds no second item" 1 "$(needs)"
bash "$PLUGIN/scripts/session.sh" del --list needs --id "$(bash "$PLUGIN/scripts/session.sh" show --json --session pf | jq -r '.needs[-1].id')" --session pf >/dev/null

out="$(STUB_RC=1 P_BREW="$P_BIN/brew" pf)"
check "brew fails: NEEDS YOU with the brew command" "PREFLIGHT NEEDS YOU socat (ui-design): brew install socat" "$out"
bash "$PLUGIN/scripts/session.sh" del --list needs --id "$(bash "$PLUGIN/scripts/session.sh" show --json --session pf | jq -r '.needs[-1].id')" --session pf >/dev/null

out="$(pf)"
check "no brew and no apt-get: NEEDS YOU names both commands" "brew install socat" "$out"
check "and the apt-get one" "sudo apt-get install -y socat" "$out"

# ui-design is installed when it sits beside this plugin (the repository, a linked install) or a
# client lists it; a copy of this plugin alone needs no socat
mkdir -p "$P_TMP/alone/plugins" && cp -R "$PLUGIN" "$P_TMP/alone/plugins/herdr-graph-engineering"
out="$(P_SCRIPT="$P_TMP/alone/plugins/herdr-graph-engineering/scripts/preflight.sh" pf)"
check "no ui-design installed: socat is not checked" "PREFLIGHT OK (no installed plugin needs an extra tool)" "$out"
check_absent "and not installed" "install" "$(cat "$P_TMP/calls.log")"
mkdir -p "$P_TMP/claude/plugins"
printf '{"version": 2, "plugins": {"ui-design@development-skills": []}}\n' >"$P_TMP/claude/plugins/installed_plugins.json"
printf '#!/bin/sh\nexit 0\n' >"$P_BIN/socat"; chmod +x "$P_BIN/socat"
out="$(CLAUDE_CONFIG_DIR="$P_TMP/claude" P_SCRIPT="$P_TMP/alone/plugins/herdr-graph-engineering/scripts/preflight.sh" pf)"
check "ui-design installed in Claude Code: socat is checked" "PREFLIGHT OK socat (ui-design)" "$out"

# shellcheck disable=SC2016  # the literal text in start.sh
check "start.sh runs the preflight" 'preflight.sh" --session "$session"' "$(cat "$PLUGIN/scripts/start.sh")"

rm -rf "${P_TMP:?}"
unset -f pf needs

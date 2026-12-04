#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal code and patterns
# section-herdrbin.sh -- sourced by run-tests.sh; do not run standalone.
# Where the herdr binary comes from (herdr_bin in scripts/src/herdr.sh), in one place, cached per
# process: HERDR_BIN, then herdr or herdr.exe on PATH, then HERDR_BIN_PATH (Herdr sets it), then
# the install folders (~/.local/bin; on Windows %LOCALAPPDATA%\Programs\Herdr\bin and the newest
# %USERPROFILE%\.herdr\packages\standalone\releases\*). Windows paths are converted (cygpath, else
# wslpath, else C:\x -> /c/x); CRLF in herdr's output is dropped. A missing binary names what was
# searched and the fix per OS. All hermetic: fakes in scratch folders, a scratch HOME.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== herdrbin: find the herdr binary on Linux, macOS, WSL and Windows (Git Bash) =="

HB_T="$(mktemp -d "${TMPDIR:-/tmp}/herdrbin-test.XXXXXX")"
# A tools folder with what the scripts need, and no herdr, cygpath or wslpath (a Windows path then
# takes the plain C:\x -> /c/x conversion).
mkdir -p "$HB_T/tools" "$HB_T/home"
for t in bash sh env jq cat tr sed grep head ls dirname basename mktemp rm sort pwd uname printf wc cut; do
    p="$(command -v "$t" 2>/dev/null)" && [ -x "$p" ] && ln -sf "$p" "$HB_T/tools/$t"
done
hb_fake() { # path label [crlf]: a fake herdr that names itself, its arguments, and answers check.sh
    mkdir -p "$(dirname "$1")"
    cat >"$1" <<EOF
#!/usr/bin/env bash
nl='\n'; [ "${3:-}" = crlf ] && nl='\r\n'
case "\$1" in
    --version) printf "herdr 9.9.9\$nl" ;;
    agent) printf "{\"result\":{\"agent\":{\"name\":\"me-$2\"}}}\$nl" ;;
    *) printf "FAKE=$2\$nl"; for a in "\$@"; do printf "ARG %s\$nl" "\$a"; done ;;
esac
EOF
    chmod +x "$1"
}
hb_run() { # env assignments... -- shell code: runs code in a clean shell that sourced src/herdr.sh
    local envs=()
    while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done
    shift
    env -i PATH="$HB_T/tools" HOME="$HB_T/home" XDG_STATE_HOME="$HB_T/state" ${envs[@]+"${envs[@]}"} \
        "$HB_T/tools/bash" -c '. "$1/scripts/src/herdr.sh"; shift; eval "$1"' hb "$PLUGIN" "$1" 2>&1
}
hb_check() { # env assignments...: runs check.sh in a clean shell inside a fake pane
    env -i PATH="$HB_T/tools" HOME="$HB_T/home" XDG_STATE_HOME="$HB_T/state" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 "$@" \
        "$HB_T/tools/bash" "$PLUGIN/scripts/check.sh" 2>&1
}

hb_fake "$HB_T/explicit/herdr" explicit
hb_fake "$HB_T/onpath/herdr" onpath
hb_fake "$HB_T/exe/herdr.exe" exe
hb_fake "$HB_T/pane/herdr" pane
hb_fake "$HB_T/home/.local/bin/herdr" localbin

out="$(hb_run HERDR_BIN="$HB_T/explicit/herdr" PATH="$HB_T/onpath:$HB_T/tools" -- 'hx pane list')"
check "herdrbin: HERDR_BIN comes first" "FAKE=explicit" "$out"
out="$(hb_run PATH="$HB_T/onpath:$HB_T/tools" HERDR_BIN_PATH="$HB_T/pane/herdr" -- 'hx pane list')"
check "herdrbin: herdr on PATH comes before HERDR_BIN_PATH" "FAKE=onpath" "$out"
out="$(hb_run PATH="$HB_T/exe:$HB_T/tools" -- 'hx pane list')"
check "herdrbin: finds herdr.exe on PATH (Git Bash)" "FAKE=exe" "$out"
out="$(hb_run HERDR_BIN_PATH="$HB_T/pane/herdr" -- 'hx pane list')"
check "herdrbin: uses HERDR_BIN_PATH, the binary Herdr passes to its panes" "FAKE=pane" "$out"
out="$(hb_run -- 'hx pane list')"
check "herdrbin: finds ~/.local/bin/herdr off PATH" "FAKE=localbin" "$out"
rm -f "$HB_T/home/.local/bin/herdr"

# Windows: the stable alias, then the newest release folder; values are Windows paths
mkdir -p "$HB_T/win/AppData/Local" "$HB_T/win/user"
hb_fake "$HB_T/win/user/.herdr/packages/standalone/releases/0.9.4/herdr.exe" rel-old
sleep 1
hb_fake "$HB_T/win/user/.herdr/packages/standalone/releases/0.9.5/herdr.exe" rel-new
out="$(hb_run USERPROFILE="$HB_T/win/user" -- 'hx pane list')"
check "herdrbin: finds the newest %USERPROFILE%\\.herdr release" "FAKE=rel-new" "$out"
hb_fake "$HB_T/win/AppData/Local/Programs/Herdr/bin/herdr.exe" alias
out="$(hb_run LOCALAPPDATA="$HB_T/win/AppData/Local" USERPROFILE="$HB_T/win/user" -- 'hx pane list')"
check "herdrbin: finds %LOCALAPPDATA%\\Programs\\Herdr\\bin\\herdr.exe first" "FAKE=alias" "$out"
# a fake cygpath maps the Windows form to the scratch folder, as Git Bash's cygpath -u would
mkdir -p "$HB_T/cyg"
cat >"$HB_T/cyg/cygpath" <<EOF
#!/bin/sh
[ "\$1" = -u ] || exit 1
printf '%s\n' "\$2" | sed -e 's#^C:\\\\Users\\\\me#$HB_T/win#' -e 's#\\\\#/#g'
EOF
chmod +x "$HB_T/cyg/cygpath"
out="$(hb_run PATH="$HB_T/cyg:$HB_T/tools" LOCALAPPDATA='C:\Users\me\AppData\Local' -- 'hx pane list')"
check "herdrbin: converts a Windows LOCALAPPDATA with cygpath" "FAKE=alias" "$out"
out="$(hb_run PATH="$HB_T/cyg:$HB_T/tools" HERDR_BIN='C:\Users\me\AppData\Local\Programs\Herdr\bin\herdr.exe' -- 'hx pane list')"
check "herdrbin: converts a Windows HERDR_BIN with cygpath" "FAKE=alias" "$out"
out="$(hb_run -- 'herdr_posix_path "C:\Users\me\AppData\Local"')"
check_eq "herdrbin: without cygpath or wslpath, C:\\x becomes /c/x" "/c/Users/me/AppData/Local" "$out"
out="$(hb_run -- 'herdr_posix_path /already/posix')"
check_eq "herdrbin: a POSIX path stays as it is" "/already/posix" "$out"

# the cache: one lookup per process
out="$(hb_run HERDR_BIN="$HB_T/explicit/herdr" -- 'herdr_bin; HERDR_BIN=/nonexistent; herdr_bin && printf "%s\n" "$HERDR_BIN_FOUND"')"
check_eq "herdrbin: the result is cached per process" "$HB_T/explicit/herdr" "$out"

# HERDR_BIN that is not a binary: stop and say so, never fall through to another herdr
out="$(hb_run HERDR_BIN="$HB_T/nothing/herdr" PATH="$HB_T/onpath:$HB_T/tools" -- 'hx pane list')"; rc=$?
check_rc "herdrbin: a wrong HERDR_BIN fails" 127 "$rc"
check "herdrbin: a wrong HERDR_BIN is named" "HERDR_BIN=$HB_T/nothing/herdr is not an executable file" "$out"
check_absent "herdrbin: a wrong HERDR_BIN runs no other herdr" "FAKE=onpath" "$out"

# really missing: what was searched, and the fix per OS
out="$(hb_run -- 'hx pane list')"; rc=$?
check_rc "herdrbin: hx without any herdr exits 127" 127 "$rc"
out="$(hb_check)"; rc=$?
check_rc "herdrbin: check.sh without any herdr exits 2" 2 "$rc"
check "herdrbin: says it is unavailable" "HERDR UNAVAILABLE: no herdr binary found" "$out"
check "herdrbin: names HERDR_BIN as searched" "HERDR_BIN (unset)" "$out"
check "herdrbin: names PATH as searched" "PATH (herdr, herdr.exe)" "$out"
check "herdrbin: names HERDR_BIN_PATH as searched" "HERDR_BIN_PATH (unset)" "$out"
check "herdrbin: names ~/.local/bin as searched" "$HB_T/home/.local/bin" "$out"
check "herdrbin: names the Windows install folder" '%LOCALAPPDATA%\Programs\Herdr\bin' "$out"
check "herdrbin: gives the Linux and macOS install command" "curl -fsSL https://herdr.dev/install.sh | sh" "$out"
check "herdrbin: gives the Windows install command" 'powershell -ExecutionPolicy Bypass -c "irm https://herdr.dev/install.ps1 | iex"' "$out"
check "herdrbin: gives the HERDR_BIN fix for Git Bash" 'export HERDR_BIN=' "$out"
check "herdrbin: gives the HERDR_BIN fix for PowerShell" '$env:HERDR_BIN' "$out"
check "herdrbin: says the Herdr desktop app is a separate product" "Herdr desktop app" "$out"

# check.sh end to end: a fake herdr.exe in a fake Windows install folder, with CRLF output
hb_fake "$HB_T/crlf/AppData/Local/Programs/Herdr/bin/herdr.exe" crlf crlf
out="$(hb_check LOCALAPPDATA="$HB_T/crlf/AppData/Local")"; rc=$?
check_rc "herdrbin: check.sh works with herdr.exe from the install folder" 0 "$rc"
check "herdrbin: check.sh drops the CR of the version" "version=9.9.9 " "$out"
check "herdrbin: check.sh reads the agent from CRLF JSON" "name=me-crlf" "$out"
check_absent "herdrbin: no CR in the check.sh line" $'\r' "$out"
out="$(hb_run LOCALAPPDATA="$HB_T/crlf/AppData/Local" -- 'herdr_call --version; printf "[%s]\n" "$HC_OUT"')"
check_eq "herdrbin: herdr_call drops CR" "[herdr 9.9.9]" "$out"

# inside the Herdr desktop app (no HERDR_ENV): the fix names the TUI
out="$(env -i PATH="$HB_T/onpath:$HB_T/tools" HOME="$HB_T/home" XDG_STATE_HOME="$HB_T/state" "$HB_T/tools/bash" "$PLUGIN/scripts/check.sh" 2>&1)"; rc=$?
check_rc "herdrbin: check.sh outside a Herdr pane exits 2" 2 "$rc"
check "herdrbin: outside a pane, says to start the client in a Herdr TUI pane" "Herdr TUI" "$out"

# one place: no script asks for the binary itself (command -v herdr) outside src/herdr.sh
own="$(grep -rnE 'command -v "?herdr"?([^-A-Za-z0-9_]|$)|for t in herdr' "$PLUGIN/scripts" --include='*.sh' | grep -v '/scripts/src/herdr.sh:' | sed "s#^$PLUGIN/##")"
check_eq "herdrbin: every script finds herdr through herdr_bin (src/herdr.sh)" "" "$own"

rm -rf "${HB_T:?}"

#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal code and patterns
# section-bin.sh -- sourced by run-tests.sh; do not run standalone.
# Where the herdr binary comes from (herdr_bin in scripts/src/herdr.sh), in one place, cached per
# process: HERDR_BIN, then herdr or herdr.exe on PATH, then HERDR_BIN_PATH (Herdr sets it), then
# the install folders (~/.local/bin; on Windows %LOCALAPPDATA%\Programs\Herdr\bin and the newest
# %USERPROFILE%\.herdr\packages\standalone\releases\*). Windows paths are converted; CRLF in
# herdr's output is dropped. A missing binary names what was searched and the fix per OS.
# All hermetic: fakes in scratch folders, a scratch HOME.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr/tests/run-tests.sh" >&2; exit 2; }
echo "== bin: find the herdr binary on Linux, macOS, WSL and Windows (Git Bash) =="

HB_T="$(mktemp -d "${TMPDIR:-/tmp}/herdr-bin-test.XXXXXX")"
mkdir -p "$HB_T/tools" "$HB_T/home"
for t in bash sh env jq cat tr sed grep head ls dirname basename mktemp rm sort pwd uname printf wc cut; do
    p="$(command -v "$t" 2>/dev/null)" && [ -x "$p" ] && ln -sf "$p" "$HB_T/tools/$t"
done
hb_fake() { # path label [crlf]: a fake herdr that names itself and answers check.sh
    mkdir -p "$(dirname "$1")"
    cat >"$1" <<EOF
#!/usr/bin/env bash
nl='\n'; [ "${3:-}" = crlf ] && nl='\r\n'
case "\$1" in
    --version) printf "herdr 9.9.9\$nl" ;;
    agent) printf "{\"result\":{\"agent\":{\"name\":\"me-$2\"}}}\$nl" ;;
    *) printf "FAKE=$2\$nl" ;;
esac
EOF
    chmod +x "$1"
}
hb_run() { # env assignments... -- shell code: runs code in a clean shell that sourced src/herdr.sh
    local envs=()
    while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done
    shift
    env -i PATH="$HB_T/tools" HOME="$HB_T/home" ${envs[@]+"${envs[@]}"} \
        "$HB_T/tools/bash" -c '. "$1/scripts/src/herdr.sh"; shift; eval "$1"' hb "$PLUGIN" "$1" 2>&1
}
hb_check() { # env assignments...: runs check.sh in a clean shell inside a fake pane
    env -i PATH="$HB_T/tools" HOME="$HB_T/home" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 "$@" \
        "$HB_T/tools/bash" "$PLUGIN/scripts/check.sh" 2>&1
}
call='herdr_call x; printf "%s\n" "$HC_OUT"'

hb_fake "$HB_T/explicit/herdr" explicit
hb_fake "$HB_T/onpath/herdr" onpath
hb_fake "$HB_T/exe/herdr.exe" exe
hb_fake "$HB_T/pane/herdr" pane
hb_fake "$HB_T/home/.local/bin/herdr" localbin

check "bin: HERDR_BIN comes first" "FAKE=explicit" "$(hb_run HERDR_BIN="$HB_T/explicit/herdr" PATH="$HB_T/onpath:$HB_T/tools" -- "$call")"
check "bin: herdr on PATH comes before HERDR_BIN_PATH" "FAKE=onpath" "$(hb_run PATH="$HB_T/onpath:$HB_T/tools" HERDR_BIN_PATH="$HB_T/pane/herdr" -- "$call")"
check "bin: finds herdr.exe on PATH (Git Bash)" "FAKE=exe" "$(hb_run PATH="$HB_T/exe:$HB_T/tools" -- "$call")"
check "bin: uses HERDR_BIN_PATH, the binary Herdr passes to its panes" "FAKE=pane" "$(hb_run HERDR_BIN_PATH="$HB_T/pane/herdr" -- "$call")"
check "bin: finds ~/.local/bin/herdr off PATH" "FAKE=localbin" "$(hb_run -- "$call")"
rm -f "$HB_T/home/.local/bin/herdr"

mkdir -p "$HB_T/win/AppData/Local" "$HB_T/win/user"
hb_fake "$HB_T/win/user/.herdr/packages/standalone/releases/0.9.4/herdr.exe" rel-old
sleep 1
hb_fake "$HB_T/win/user/.herdr/packages/standalone/releases/0.9.5/herdr.exe" rel-new
check "bin: finds the newest %USERPROFILE%\\.herdr release" "FAKE=rel-new" "$(hb_run USERPROFILE="$HB_T/win/user" -- "$call")"
hb_fake "$HB_T/win/AppData/Local/Programs/Herdr/bin/herdr.exe" alias
check "bin: finds %LOCALAPPDATA%\\Programs\\Herdr\\bin\\herdr.exe first" "FAKE=alias" "$(hb_run LOCALAPPDATA="$HB_T/win/AppData/Local" USERPROFILE="$HB_T/win/user" -- "$call")"
mkdir -p "$HB_T/cyg"
cat >"$HB_T/cyg/cygpath" <<EOF
#!/bin/sh
[ "\$1" = -u ] || exit 1
printf '%s\n' "\$2" | sed -e 's#^C:\\\\Users\\\\me#$HB_T/win#' -e 's#\\\\#/#g'
EOF
chmod +x "$HB_T/cyg/cygpath"
check "bin: converts a Windows LOCALAPPDATA with cygpath" "FAKE=alias" "$(hb_run PATH="$HB_T/cyg:$HB_T/tools" LOCALAPPDATA='C:\Users\me\AppData\Local' -- "$call")"
check "bin: without cygpath or wslpath, C:\\x becomes /c/x" "[/c/Users/me/AppData/Local]" "$(hb_run -- 'printf "[%s]\n" "$(herdr_posix_path "C:\Users\me\AppData\Local")"')"

out="$(hb_run HERDR_BIN="$HB_T/nothing/herdr" PATH="$HB_T/onpath:$HB_T/tools" -- "$call")"
check "bin: a wrong HERDR_BIN is named" "HERDR_BIN=$HB_T/nothing/herdr is not an executable file" "$out"
check_absent "bin: a wrong HERDR_BIN runs no other herdr" "FAKE=onpath" "$out"

out="$(hb_check)"; rc=$?
check_rc "bin: check.sh without any herdr exits 2" 2 "$rc"
check "bin: says it is unavailable" "HERDR UNAVAILABLE: no herdr binary found" "$out"
check "bin: names PATH as searched" "PATH (herdr, herdr.exe)" "$out"
check "bin: names the Windows install folder" '%LOCALAPPDATA%\Programs\Herdr\bin' "$out"
check "bin: gives the Linux and macOS install command" "curl -fsSL https://herdr.dev/install.sh | sh" "$out"
check "bin: gives the Windows install command" 'powershell -ExecutionPolicy Bypass -c "irm https://herdr.dev/install.ps1 | iex"' "$out"
check "bin: gives the HERDR_BIN fix" 'export HERDR_BIN=' "$out"
check "bin: says the Herdr desktop app is a separate product" "Herdr desktop app" "$out"

hb_fake "$HB_T/crlf/AppData/Local/Programs/Herdr/bin/herdr.exe" crlf crlf
out="$(hb_check LOCALAPPDATA="$HB_T/crlf/AppData/Local")"; rc=$?
check_rc "bin: check.sh works with herdr.exe from the install folder" 0 "$rc"
check "bin: check.sh drops the CR of the version" "version=9.9.9 " "$out"
check "bin: check.sh reads the agent from CRLF JSON" "name=me-crlf" "$out"
check_absent "bin: no CR in the check.sh line" $'\r' "$out"

out="$(env -i PATH="$HB_T/onpath:$HB_T/tools" HOME="$HB_T/home" "$HB_T/tools/bash" "$PLUGIN/scripts/check.sh" 2>&1)"
check "bin: outside a pane, says to start the client in a Herdr TUI pane" "Herdr TUI" "$out"

own="$(grep -rnE 'command -v "?herdr"?([^-A-Za-z0-9_]|$)' "$PLUGIN/scripts" --include='*.sh' | grep -v '/scripts/src/herdr.sh:' | sed "s#^$PLUGIN/##")"
check "bin: every script finds herdr through herdr_bin (src/herdr.sh)" "[]" "[$own]"

rm -rf "${HB_T:?}"

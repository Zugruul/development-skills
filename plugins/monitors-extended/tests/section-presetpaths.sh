#!/usr/bin/env bash
# section-presetpaths.sh -- sourced by run-tests.sh; do not run standalone.
# A rendered plugin preset names no path into this plugin's install folder: herdr and the clients
# keep one folder per version, so such a path names old code, or nothing, after an update. The
# preset file is recorded by a stable name (plugin:monitors-extended/presets/NAME.yaml), which
# herdr-graph-engineering's panel resolves to the live copy (src/view.sh monitor_source).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-extended/tests/run-tests.sh" >&2; exit 2; }
echo "== presets: a rendered preset holds no versioned install path =="

PP_TMP="$(mktemp -d)"
PP_REPO="$PP_TMP/repo"
git_repo "$PP_REPO"
mkdir -p "$PP_TMP/home" "$PP_TMP/config"
ppr() { (cd "$PP_REPO" && env HOME="$PP_TMP/home" XDG_CONFIG_HOME="$PP_TMP/config" XDG_STATE_HOME="$PP_TMP/state" HERDR_PRESET_NOW=1796083200 bash "$PLUGIN/scripts/preset.sh" "$@"); }
for p in plugin-health monitor-system-metrics; do
    j="$(ppr render "$p" --os linux 2>&1)"
    check "render $p: the source input is the preset's stable name" "plugin:monitors-extended/presets/$p.yaml" "$(jq -r '.inputs.source' <<<"$j")"
    check_absent "render $p: no path into the plugin's install folder" "$PLUGIN/" "$j"
done
rm -rf "${PP_TMP:?}"

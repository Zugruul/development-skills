#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# artifact-proofs.sh -- helps set up the artifact-proofs setting (src/artifactproofs.sh) while
# GitHub's Pull Request Artifacts is a feature preview. Read-only: it never installs anything and
# never changes a GitHub setting.
# Usage: artifact-proofs.sh setup [--pr PR-URL]
#   1. the gh extension gh-pr-artifact: installed, or the command that installs it;
#   2. the feature preview, and where the user turns it on (src/artifactproofs.sh ap_preview);
#   3. a read-only check that an upload can work: the extension runs (gh pr-artifact --help) and,
#      with --pr, it can read that pull request's artifacts (gh pr-artifact list PR --limit 1).
#      A preview that is off or not available is one line: the setting stays usable, and a lane
#      never fails on it.
# Exit codes: 0 done (also when a check says no), 2 usage.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="artifact-proofs.sh setup [--pr PR-URL]"
[ "${1:-}" = setup ] || usage "$USAGE"
shift
pr=""
while [ $# -gt 0 ]; do
    case "$1" in
        --pr) need_value "$1" $#; pr="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
GH="${GRAPH_GH:-gh}"
echo "ARTIFACT-PROOFS SETUP"
if ! command -v "$GH" >/dev/null 2>&1; then
    echo "  gh: not found. Install the GitHub CLI, then: $AP_INSTALL"
    echo "  preview: $(ap_preview)"
    echo "  check: not run. The setting stays usable: a lane without the extension goes on (ARTIFACTS SKIPPED)."
    exit 0
fi
if ap_ext; then echo "  extension: gh-pr-artifact installed"
else
    echo "  extension: gh-pr-artifact not installed. Install it yourself: $AP_INSTALL"
fi
echo "  preview: $(ap_preview)"
if ! ap_ext; then
    echo "  check: not run. The setting stays usable: a lane without the extension goes on (ARTIFACTS SKIPPED)."
elif ! "$GH" pr-artifact --help >/dev/null 2>&1; then
    echo "  check: gh pr-artifact --help failed: upgrade it (gh extension upgrade github/gh-pr-artifact). Lanes go on without artifacts."
elif [ -z "$pr" ]; then
    echo "  check: the extension runs. To check an upload on a pull request, read-only: artifact-proofs.sh setup --pr PR-URL"
elif out="$("$GH" pr-artifact list "$pr" --limit 1 2>&1)"; then
    echo "  check: the extension can read the artifacts of $pr: an upload can work"
else
    echo "  check: the preview is off or not available for $pr ($(printf '%s' "$out" | head -1 | cut -c1-120)). The setting stays usable; lanes go on without artifacts."
fi
exit 0

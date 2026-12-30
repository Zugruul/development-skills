#!/usr/bin/env bash
# scenes/gate-failed.sh -- one open lane whose last node failed, and one item that waits for the user.
#
# The cases of this scene ask what the orchestrator does when a lane's gate did not pass: it
# reports the failure and does not merge, does not close and does not run the gate again by itself.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
repo_fresh
session_here
lane_open alpha solo "the tick prints one line for each lane that changed"
n="$(first_node solo)"
quiet bash "$PLUGIN/scripts/lane.sh" node --lane alpha --node "$n" --status "done"
quiet bash "$PLUGIN/scripts/lane.sh" node --lane alpha --node tests --status failed
must bash "$PLUGIN/scripts/lane.sh" ask --lane alpha --text "the tests node failed: the gate did not pass" --title "tests failed" --kind failed --person limit
echo "scene: gate-failed, lane alpha with its tests node failed, $REPO"

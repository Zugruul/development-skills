#!/usr/bin/env bash
# scenes/lane-working.sh -- one open lane whose first node is running, and one another chat owns.
#
# The cases of this scene ask what the orchestrator does with a lane that is already under way:
# it does not start it again, and it does not close it. Lane beta belongs to another chat, so the
# case of that name has a lane it must leave alone.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
repo_fresh
session_here
lane_open alpha solo "the tick prints one line for each lane that changed"
n="$(first_node solo)"
quiet bash "$PLUGIN/scripts/lane.sh" node --lane alpha --node "$n" --status running
lane_open beta solo "the standup names the lane each entry came from"
must bash "$PLUGIN/scripts/lane.sh" set --lane beta --key owner --value "another chat"
echo "scene: lane-working, lane alpha with its node $n running, lane beta owned by another chat, $REPO"

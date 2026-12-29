#!/usr/bin/env bash
# scenes/session.sh -- a session with its startup questions answered, and two open lanes.
#
# The cases of this scene start from an orchestrator that is already running: the settings are
# settled, so a case is about the work, not about the dialog that asks for it.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
repo_fresh
session_here
lane_open alpha solo "the tick prints one line for each lane that changed"
lane_open beta pair "a gate command of a lane is checked before its merge"
echo "scene: session, lanes alpha and beta open, $REPO"

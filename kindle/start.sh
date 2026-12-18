#!/bin/sh
# Starts the screen on its own, because it stops the program this was started from.
D=$(cd "$(dirname "$0")" && pwd)
( "$D/dash.sh" > "$D/run.log" 2>&1 < /dev/null & ) &
exit 0

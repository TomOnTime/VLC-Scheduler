#!/bin/bash
# REBUILD_START_STREAM.sh — (Re)create the "Start Stream" icon on the Desktop.
# Double-clicking it opens a new iTerm2 window and runs START_ALL.sh in bash.
# First use: macOS asks whether "Start Stream" may control iTerm; allow it.

set -eu
APP="$HOME/Desktop/Start Stream.app"

rm -rf "$APP"
osacompile -o "$APP" \
  -e 'tell application "iTerm"' \
  -e '  activate' \
  -e '  set w to (create window with default profile)' \
  -e "  tell current session of w to write text \"bash -c 'cd ~/gitthings/VLC-Scheduler && ./START_ALL.sh'\"" \
  -e 'end tell'
echo "built $APP"

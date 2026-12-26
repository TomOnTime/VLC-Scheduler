#!/bin/bash
# START_ALL.sh — Start the whole stream:
#   1. START_VLC.sh            in its own iTerm2 window (runs until VLC quits)
#   2. vlcscheduler.py         in its own iTerm2 window (runs until stopped)
#   3. SHARE_TO_DISCORD.sh     here, in this window (exits when live)
# Steps already running are skipped, so it is safe to run again.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
VLC_STATUS_URL="http://127.0.0.1:8080/requests/status.json"
VLC_HTTP_PASSWORD="vlcremote"
T_VLC_HTTP=60   # seconds to wait for VLC's web interface

log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >&2; }
die() { log "ERROR: $*"; exit 1; }

# new_window TITLE ROWS COLS COMMAND — open an iTerm2 window, resize it to ROWS x COLS
# (xterm escape CSI 8;rows;cols t), and run COMMAND in its shell. The window keeps
# its shell afterwards, so output stays readable if the command exits.
new_window() {
  osascript - "$1" "printf '\\e[8;$2;$3t'; $4" <<'EOF' >/dev/null
on run argv
  -- Copy to variables first: "write text item 2 of argv" parses as the class "text item".
  set winTitle to item 1 of argv
  set cmd to item 2 of argv
  tell application "iTerm"
    set w to (create window with default profile)
    tell current session of w
      set name to winTitle
      write text cmd
    end tell
  end tell
end run
EOF
}

vlc_http_up() { curl -s -m 2 -o /dev/null -f -u ":$VLC_HTTP_PASSWORD" "$VLC_STATUS_URL"; }

# 1. VLC
if pgrep -xq VLC; then
  log "VLC already running; not starting START_VLC.sh"
else
  log "starting START_VLC.sh in a new window"
  new_window "START_VLC" 24 80 "cd $(printf %q "$HERE") && ./START_VLC.sh" || die "could not open an iTerm2 window"
fi

# The scheduler launches its *own* VLC if it can't reach one, so wait for ours first.
end=$((SECONDS + T_VLC_HTTP))
until vlc_http_up; do
  [ $SECONDS -lt $end ] || die "VLC web interface not answering at $VLC_STATUS_URL"
  sleep 1
done
log "VLC web interface is up"

# Reset the marquee to TXT.sh's default text (VLC re-reads marquee.txt every second).
"$HERE/TXT.sh" </dev/null && log "marquee set to the default text"

# 2. Scheduler
if pgrep -f 'vlcscheduler\.py' >/dev/null; then
  log "vlcscheduler.py already running; not starting it"
else
  log "starting vlcscheduler.py in a new window"
  new_window "vlcscheduler" 24 175 "cd $(printf %q "$HERE/src") && uv run vlcscheduler.py" || die "could not open an iTerm2 window"
fi

# 3. Discord (SHARE_TO_DISCORD.sh waits for VLC to be playing)
exec "$HERE/SHARE_TO_DISCORD.sh"

#!/bin/sh

# The marquee text is read from this file, re-read every second (--marq-refresh).
# Change it with:  printf 'line one\nline two\n' | ./TXT.sh
# If the file is missing, TXT.sh creates it with its default text.
HERE="$(cd "$(dirname "$0")" && pwd)"
MARQ_FILE="$HERE/marquee.txt"
[ -s "$MARQ_FILE" ] || "$HERE/TXT.sh" </dev/null

/Applications/VLC.app/Contents/MacOS/VLC \
  --extraintf 'http,luaintf,rc' \
  --rc-host '127.0.0.1:4212' \
  --http-host '127.0.0.1' \
  --http-port '8080' \
  --http-password 'vlcremote' \
  --repeat \
  --image-duration '-1' \
  --log-verbose '3' \
  --sub-source 'marq' \
  --marq-file "$MARQ_FILE" \
  --marq-refresh 1000 \
  --marq-timeout 0 \
  --marq-position 6 \
  --marq-size 24 \
  --marq-color 16777215 \
  --marq-opacity 255

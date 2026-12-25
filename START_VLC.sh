#!/bin/sh

# Marquee text is read from this file and re-read every second.
# Update it with:  echo "new text" | ./txt.sh
MARQ_FILE="$(cd "$(dirname "$0")" && pwd)/marquee.txt"
printf '%s' "This is the default text" > "$MARQ_FILE"

/Applications/VLC.app/Contents/MacOS/VLC  '--extraintf' 'http,luaintf' '--http-host' '127.0.0.1' '--http-port' '8080' '--http-password' 'vlcremote' '--repeat' '--image-duration' '-1' '--log-verbose' '3' \
  --sub-source 'marq' \
  --marq-file "$MARQ_FILE" \
  --marq-refresh '1000' \
  --marq-position '6' \
  --marq-timeout '0'

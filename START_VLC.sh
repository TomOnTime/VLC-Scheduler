#!/bin/sh

/Applications/VLC.app/Contents/MacOS/VLC \
  --extraintf 'http,luaintf,rc' \
  --rc-host '127.0.0.1:4212' \
  --http-host '127.0.0.1' \
  --http-port '8080' \
  --http-password 'vlcremote' \
  --repeat \
  --image-duration '-1' \
  --log-verbose '3' \
  --sub-source 'marq@test{marquee=Starting up...}' \
  --marq-marquee 'rate & tag this video: realpornmeets.com/recent' \
  --marq-position 6 \
  --marq-size 24 \
  --marq-color 16777215 \
  --marq-opacity 255 \
  --marq-refresh 250

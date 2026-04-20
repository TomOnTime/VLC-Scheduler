#!/bin/sh

/Applications/VLC.app/Contents/MacOS/VLC  '--extraintf' 'http,luaintf' '--http-host' '127.0.0.1' '--http-port' '8080' '--http-password' 'vlcremote' '--repeat' '--image-duration' '-1' '--log-verbose' '3'

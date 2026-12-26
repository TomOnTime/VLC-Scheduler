#!/bin/sh
# Usage: printf 'line one\nline two\n' | ./txt.sh
# Reads the marquee text from stdin and writes it to the file VLC
# re-reads every second (see START_VLC.sh). Empty input sets the default.
#
# VLC reads only the first line of the file, but runs the text through
# strftime, where %n means newline. So each input line is joined with %n,
# and any literal % is escaped as %%.

MARQ_FILE="$(cd "$(dirname "$0")" && pwd)/marquee.txt"
DEFAULT="Bate parties in NJ/NYC & Chicago: linktr.ee/rpmeets"

TEXT=$(tr -d '\r' | awk '
  { gsub(/%/, "%%"); sub(/[ \t]+$/, ""); lines[NR] = $0 }
  END {
    first = 1; while (first <= NR && lines[first] == "") first++   # skip leading blank lines
    last = NR; while (last >= first && lines[last] == "") last--   # skip trailing blank lines
    for (i = first; i <= last; i++) printf "%s%s", lines[i], (i < last ? "%n" : "")
  }')
[ -z "$TEXT" ] && TEXT="$DEFAULT"

# Write atomically so VLC never reads a half-written file.
TMP="$MARQ_FILE.tmp.$$"
printf '%s' "$TEXT" > "$TMP" && mv -f "$TMP" "$MARQ_FILE"

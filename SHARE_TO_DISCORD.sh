#!/bin/bash
# SHARE_TO_DISCORD.sh — Start Discord, join a voice channel, and "Go Live"
# sharing the VLC window. Drives the Discord desktop app through macOS
# Accessibility (osascript/JXA). Maintenance notes: SKILL_SHARE.md
#
# Usage:
#   ./SHARE_TO_DISCORD.sh              # do it
#   ./SHARE_TO_DISCORD.sh labels       # report which configured labels are visible now
#   ./SHARE_TO_DISCORD.sh dump [PROC] [DEPTH]   # print accessibility tree (default PROC=Discord)
#   ./SHARE_TO_DISCORD.sh build-app    # (re)build ShareToDiscord.app, which holds the
#                                      # Accessibility permission (needs re-granting after a rebuild)

set -u

# ---------------------------------------------------------------- config
GUILD_ID=678213767309557781
CHANNEL_ID=678216506013908992
VLC_STATUS_URL="http://127.0.0.1:8080/requests/status.json"
VLC_HTTP_PASSWORD="vlcremote"
# Optional fixed VLC window title to look for first (e.g. "VLC-STREAM"), if
# items are enqueued with option=:meta-title=... (see SKILL_SHARE.md). The live
# title/filename from VLC is always tried as well, so this may be empty.
VLC_WINDOW_TITLE=""
VLC_PROC="VLC"    # process name, for closing VLC's main window

# Discord UI labels (accessibility title/description, case-insensitive exact
# match). When Discord renames a button, fix it here. Find new names with
# "./SHARE_TO_DISCORD.sh dump | grep -i <word>".
LBL_JOIN_VOICE="Join Voice"
LBL_SHARE_SCREEN="Share Your Screen"
LBL_APPS_TAB="Applications"          # picker tab listing windows (AXRadioButton)
LBL_MUTE="Mute"                      # AXCheckBox, value 1 = muted
LBL_DEAFEN="Deafen"                  # AXCheckBox, value 1 = deafened
LBL_HIDE_MEMBERS="Hide Members"      # only shown while a stream tile is focused
LBL_SHOW_MEMBERS="Show Members"      #   (pressing the tile toggles focus)
LBL_TILE_PREFIX="Call tile, stream, "   # + our name = our own stream's tile
LBL_USER_PANEL="User status and settings"  # bottom-left panel holding our name
LBL_STREAMING="Stop Streaming"       # only present while we are live
LBL_QUALITY_TEXT="1080p 60FPS"       # voice panel text while live (substring match)
# Older Discord flow only: a quality step with a Go Live button after picking the
# window. Discord 0.0.429 skips it and goes live right away at the last-used quality.
LBL_RESOLUTION="1080p"
LBL_FPS="60"
LBL_GO_LIVE="Go Live"

T_VLC=60          # seconds to wait for VLC to report "playing"
T_DISCORD=90      # seconds to wait for Discord to start
T_STEP=15         # seconds to wait for each button to appear
RETRIES=3         # attempts at the join/share sequence

# Discord only exposes its UI to accessibility when launched with this Chromium
# flag (setting AXManualAccessibility at runtime returns -25200 and is ignored).
DISCORD_AX_FLAG="--force-renderer-accessibility"
RESTART_DISCORD=0 # 1 = quit and relaunch Discord if it is running without the flag

# ---------------------------------------------------------------- helpers
log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >&2; }
die() { log "ERROR: $*"; exit 1; }

# ax CMD PROC [ARGS...]  — accessibility helper (JXA). Commands:
#   trusted                      -> "1" if this terminal has Accessibility permission
#   enable  PROC                 -> turn on Electron's accessibility tree
#   dump    PROC [DEPTH]         -> print tree
#   has     PROC MODE LABEL      -> "1"/"0"   (MODE: exact | contains)
#   press   PROC MODE LABEL      -> how it was pressed, or "notfound"
#   escape  PROC                 -> send Escape key to PROC
ax() {
  osascript -l JavaScript - "$@" <<'JS'
ObjC.import('ApplicationServices');
ObjC.import('AppKit');

function obj(ref) { try { return ObjC.castRefToObject(ref); } catch (e) { return ref; } }
function cp(el, name) {
  // Returns an ObjC object. Pass elements to AX functions as these objects:
  // raw out-param refs and castObjectToRef() values fail ("Ref has incompatible type").
  var r = Ref();
  return $.AXUIElementCopyAttributeValue(el, $(name), r) === 0 ? obj(r[0]) : null;
}
function str(el, name) {
  var v = cp(el, name); if (!v) return '';
  var o = obj(v);
  try { if (o.isKindOfClass($.NSString)) return ObjC.unwrap(o); } catch (e) {}
  return '';
}
function kids(el) {
  var v = cp(el, 'AXChildren'); if (!v) return [];
  var a = obj(v), out = [];
  for (var i = 0; i < a.count; i++) out.push(a.objectAtIndex(i));
  return out;
}
function names(el) { return [str(el, 'AXTitle'), str(el, 'AXDescription'), str(el, 'AXValue')]; }
function pidOf(proc) {
  var apps = $.NSWorkspace.sharedWorkspace.runningApplications;
  for (var i = 0; i < apps.count; i++) {
    var a = apps.objectAtIndex(i);
    if (ObjC.unwrap(a.localizedName) === proc) return a.processIdentifier;
  }
  return 0;
}
function appEl(proc) {
  var pid = pidOf(proc);
  if (!pid) throw new Error('process not running: ' + proc);
  return $.AXUIElementCreateApplication(pid);
}
function roots(app) {
  var v = cp(app, 'AXWindows'); if (!v) return [];
  var a = obj(v), out = [];
  for (var i = 0; i < a.count; i++) out.push(a.objectAtIndex(i));
  return out;
}
// Breadth-first search over all windows; returns matching elements.
function find(proc, mode, label) {
  var want = label.toLowerCase(), q = roots(appEl(proc)), hits = [], n = 0;
  while (q.length && n++ < 40000) {
    var el = q.shift();
    var ns = names(el);
    for (var i = 0; i < ns.length; i++) {
      var s = ns[i].toLowerCase().trim();
      if (s && (mode === 'contains' ? s.indexOf(want) >= 0 : s === want)) { hits.push(el); break; }
    }
    q = q.concat(kids(el));
  }
  var good = ['AXButton', 'AXRadioButton', 'AXTab', 'AXLink', 'AXCheckBox', 'AXMenuItem'];
  hits.sort(function (a, b) {
    return (good.indexOf(str(a, 'AXRole')) < 0) - (good.indexOf(str(b, 'AXRole')) < 0);
  });
  return hits;
}
function parseVal(v, re) {
  var m = ObjC.unwrap(obj(v).description).match(re);
  return m ? [parseFloat(m[1]), parseFloat(m[2])] : null;
}
function clickCenter(el) {
  var p = cp(el, 'AXPosition'), s = cp(el, 'AXSize');
  if (!p || !s) return false;
  p = parseVal(p, /x:([-\d.]+) y:([-\d.]+)/); s = parseVal(s, /w:([-\d.]+) h:([-\d.]+)/);
  if (!p || !s) return false;
  var pt = $.CGPointMake(p[0] + s[0] / 2, p[1] + s[1] / 2);
  [$.kCGEventLeftMouseDown, $.kCGEventLeftMouseUp].forEach(function (t) {
    $.CGEventPost($.kCGHIDEventTap, $.CGEventCreateMouseEvent($(), t, pt, $.kCGMouseButtonLeft));
    delay(0.05);
  });
  return true;
}
function press(el) {
  // AXPress on the element or a nearby ancestor; else synthesize a click.
  var cur = el;
  for (var i = 0; i < 5 && cur; i++) {
    if ($.AXUIElementPerformAction(cur, $('AXPress')) === 0) return 'axpress:' + str(cur, 'AXRole');
    cur = cp(cur, 'AXParent');
  }
  return clickCenter(el) ? 'click' : 'failed';
}
function sizeOf(el) {
  var v = cp(el, 'AXSize'); if (!v) return '?';
  var m = parseVal(v, /w:([-\d.]+) h:([-\d.]+)/); return m ? m[0] + 'x' + m[1] : '?';
}
// VLC's main window holds the playlist/library (an outline or table); its
// separate video window doesn't. Checked to a limited depth to stay fast.
function isMainVLC(w) {
  var q = [[w, 0]];
  while (q.length) {
    var e = q.shift(), role = str(e[0], 'AXRole');
    if (role === 'AXOutline' || role === 'AXTable') return true;
    if (e[1] < 8) kids(e[0]).forEach(function (k) { q.push([k, e[1] + 1]); });
  }
  return false;
}
function dump(el, depth, max, out) {
  if (depth > max) return;
  var ns = names(el).filter(function (s) { return s; }).map(function (s) {
    return JSON.stringify(s.length > 80 ? s.slice(0, 80) + '…' : s);
  });
  out.push(Array(depth + 1).join('  ') + str(el, 'AXRole') + (ns.length ? ' ' + ns.join(' | ') : ''));
  kids(el).forEach(function (k) { dump(k, depth + 1, max, out); });
}

function run(argv) {
  var cmd = argv[0], proc = argv[1];
  switch (cmd) {
    case 'trusted':   // "trusted prompt" also asks macOS to show the grant dialog
      if (proc === 'prompt') return $.AXIsProcessTrustedWithOptions(
        $.NSDictionary.dictionaryWithObjectForKey($.kCFBooleanTrue, $('AXTrustedCheckOptionPrompt'))) ? '1' : '0';
      return $.AXIsProcessTrusted() ? '1' : '0';
    case 'enable':
      var app = appEl(proc);
      // Electron builds its accessibility tree when either flag is set. Returns the
      // better of the two error codes (0 = ok, -25211 = not permitted).
      var e1 = $.AXUIElementSetAttributeValue(app, $('AXManualAccessibility'), $.kCFBooleanTrue);
      var e2 = $.AXUIElementSetAttributeValue(app, $('AXEnhancedUserInterface'), $.kCFBooleanTrue);
      return String(e1 === 0 || e2 === 0 ? 0 : e1);
    case 'dump':
      var out = [];
      roots(appEl(proc)).forEach(function (w) { dump(w, 0, parseInt(argv[2] || '60'), out); });
      return out.join('\n');
    case 'windows':   // one line per window: index, title, size, main/video guess
      return roots(appEl(proc)).map(function (w, i) {
        return i + ' ' + JSON.stringify(str(w, 'AXTitle')) + ' ' + sizeOf(w) + ' ' + (isMainVLC(w) ? 'main' : 'video');
      }).join('\n');
    case 'closemain':  // close VLC's main window(s); playback continues in the video window
      var closed = 0;
      if (!cp(appEl(proc), 'AXWindows')) throw new Error('cannot read ' + proc + ' windows (not permitted?)');
      roots(appEl(proc)).forEach(function (w) {
        if (!isMainVLC(w)) return;
        var b = cp(w, 'AXCloseButton');
        if (b && $.AXUIElementPerformAction(b, $('AXPress')) === 0) closed++;
      });
      return 'closed ' + closed;
    case 'value':   // AXValue of the best exact match (checkbox: 1 = on, 0 = off)
      var hv = find(proc, 'exact', argv[2]);
      if (!hv.length) return 'notfound';
      var vv = cp(hv[0], 'AXValue');
      return vv ? String(ObjC.unwrap(vv)) : 'none';
    case 'owntile':   // name of OUR stream's call tile: "<prefix><name>", where <name> is
                      // a text in the "User status and settings" panel (never another
                      // user's stream: opening theirs would join it as a viewer)
      var prefix = argv[2], panel = find(proc, 'exact', argv[3]);
      if (!panel.length) return 'notfound: panel';
      var mine = {}, q2 = [panel[0]];
      while (q2.length) { var e2 = q2.shift(); names(e2).forEach(function (t) { if (t) mine[t] = 1; }); q2 = q2.concat(kids(e2)); }
      var tiles = find(proc, 'contains', prefix);
      for (var i = 0; i < tiles.length; i++) {
        var nm = str(tiles[i], 'AXDescription') || str(tiles[i], 'AXTitle');
        if (nm.indexOf(prefix) === 0 && mine[nm.slice(prefix.length)]) return nm;
      }
      return 'notfound: tile';
    case 'has': return find(proc, argv[2], argv[3]).length ? '1' : '0';
    case 'press':
      var h = find(proc, argv[2], argv[3]);
      return h.length ? press(h[0]) : 'notfound';
    case 'escape':
      $.NSRunningApplication.runningApplicationWithProcessIdentifier(pidOf(proc))
        .activateWithOptions($.NSApplicationActivateIgnoringOtherApps);
      delay(0.2);
      [true, false].forEach(function (down) {
        $.CGEventPost($.kCGHIDEventTap, $.CGEventCreateKeyboardEvent($(), 53, down));
      });
      return 'ok';
  }
  throw new Error('unknown ax command: ' + cmd);
}
JS
}

has()   { [ "$(ax has Discord "${2:-exact}" "$1" 2>/dev/null)" = 1 ]; }

# wait_for LABEL TIMEOUT [MODE]
wait_for() {
  local end=$((SECONDS + $2))
  while [ $SECONDS -lt $end ]; do has "$1" "${3:-exact}" && return 0; sleep 1; done
  return 1
}

# click LABEL [MODE] — wait for it, press it, log how.
click() {
  local how
  wait_for "$1" "$T_STEP" "${2:-exact}" || { log "not found: \"$1\""; return 1; }
  how=$(ax press Discord "${2:-exact}" "$1" 2>&1)
  log "pressed \"$1\" ($how)"
  case $how in notfound|failed|*rror*) return 1 ;; esac
}

# ensure_on LABEL — turn a Discord toggle (checkbox) on; never toggles it off.
ensure_on() {
  local v; v=$(ax value Discord "$1" 2>&1)
  case $v in
    1) log "$1: already on" ;;
    0) if click "$1" && [ "$(ax value Discord "$1" 2>&1)" = 1 ]; then log "$1: turned on"
       else log "WARN: could not turn on $1"; fi ;;
    *) log "WARN: \"$1\" toggle not found ($v)" ;;
  esac
}

# hide_members — Discord shows "Hide/Show Members" only while a stream tile is
# focused, and pressing the tile toggles focus. So: if neither button is shown,
# press OUR tile (up to twice); then press "Hide Members" if it's there.
hide_members() {
  local i tile
  for i in 1 2 3; do
    if has "$LBL_SHOW_MEMBERS"; then log "members: already hidden"; return 0; fi
    if has "$LBL_HIDE_MEMBERS"; then
      click "$LBL_HIDE_MEMBERS" && log "members: hidden"; return 0
    fi
    [ $i = 3 ] && break
    tile=$(ax owntile Discord "$LBL_TILE_PREFIX" "$LBL_USER_PANEL" 2>&1)
    case $tile in notfound*|*rror*) log "WARN: own stream tile not found ($tile)"; return 1 ;; esac
    click "$tile"; sleep 1
  done
  log "WARN: \"$LBL_HIDE_MEMBERS\" never appeared"; return 1
}

vlc_field() {
  curl -s -m 3 -u ":$VLC_HTTP_PASSWORD" "$VLC_STATUS_URL" \
    | plutil -extract "$1" raw -o - - 2>/dev/null
}

# Fill TARGETS with names the VLC window may have *right now*. The window title
# follows the current item and changes with every item, so call this just before using it.
# Matched EXACTLY against picker tile names. Never add a generic name like "VLC": a
# substring match once picked the terminal window ".../VLC-Scheduler" and streamed it.
vlc_targets() {
  local k v
  TARGETS=()
  [ -n "$VLC_WINDOW_TITLE" ] && TARGETS+=("$VLC_WINDOW_TITLE")
  for k in information.category.meta.title information.category.meta.filename; do
    v=$(vlc_field "$k"); [ -n "$v" ] && TARGETS+=("$v")
  done
}

# ---------------------------------------------------------------- subcommands
# Accessibility permission belongs to the *app* that runs us. If the terminal
# lacks it, delegate to ShareToDiscord.app (built by "build-app"), which holds
# the permission itself and runs this script with the same arguments.
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/ShareToDiscord.app"
REQ="$HOME/Library/Caches/share_to_discord"   # args/out/rc handoff files

case "${1:-}" in
  build-app)
    rm -rf "$APP"
    osacompile -o "$APP" \
      -e 'on run' \
      -e '  set d to do shell script "dirname " & quoted form of POSIX path of (path to me)' \
      -e '  do shell script quoted form of (d & "/SHARE_TO_DISCORD.sh") & " --in-app"' \
      -e 'end run' || die "osacompile failed"
    defaults write "$APP/Contents/Info" LSUIElement -bool true   # no Dock icon
    defaults write "$APP/Contents/Info" CFBundleIdentifier local.vlcscheduler.ShareToDiscord
    codesign --force -s - "$APP" || die "codesign failed"
    log "built $APP. Run the script once; then allow ShareToDiscord to control Discord (see SKILL_SHARE.md)."
    exit ;;
  --in-app)   # invoked by ShareToDiscord.app
    args=(); while IFS= read -r l; do args+=("$l"); done < "$REQ/args"
    SHARE_IN_APP=1 "$0" ${args[@]+"${args[@]}"} >"$REQ/out" 2>&1
    echo $? >"$REQ/rc"; exit 0 ;;
esac

# Discord must be running, with DISCORD_AX_FLAG, before we can test whether we may
# control it. Starting it needs no permission.
discord_pid()      { pgrep -x Discord | head -1; }
discord_has_flag() { ps -o args= -p "$(discord_pid)" 2>/dev/null | grep -q -- "$DISCORD_AX_FLAG"; }
wait_discord() {   # wait_discord up|down
  local end=$((SECONDS + T_DISCORD))
  while :; do
    if [ "$1" = up ]; then pgrep -xq Discord && return 0; else pgrep -xq Discord || return 0; fi
    [ $SECONDS -lt $end ] || die "Discord did not go $1 within ${T_DISCORD}s"; sleep 1
  done
}
start_discord() {
  log "starting Discord with $DISCORD_AX_FLAG"
  open -a Discord --args "$DISCORD_AX_FLAG"; wait_discord up; sleep 2
  discord_has_flag && return 0
  # The /Applications stub didn't pass the flag on: relaunch the real app it started.
  local bin; bin=$(ps -o comm= -p "$(discord_pid)")
  log "flag not passed on by the launcher; relaunching ${bin%/Contents/MacOS/*}"
  pkill -x Discord; wait_discord down
  open -a "${bin%/Contents/MacOS/*}" --args "$DISCORD_AX_FLAG"; wait_discord up; sleep 2
  discord_has_flag || die "could not start Discord with $DISCORD_AX_FLAG"
}
if ! pgrep -xq Discord; then
  start_discord
elif ! discord_has_flag; then
  [ "$RESTART_DISCORD" = 1 ] || die "Discord is running without $DISCORD_AX_FLAG. Quit Discord (Cmd-Q) and run again, or set RESTART_DISCORD=1."
  log "restarting Discord to add $DISCORD_AX_FLAG"
  pkill -x Discord; wait_discord down; start_discord
fi

# macOS 27+: control is granted per target app in Privacy & Security >
# "System & App Protection Override" (older macOS: Accessibility). A
# Discord-only grant leaves AXIsProcessTrusted() false, so probe Discord itself:
# -25211 (kAXErrorAPIDisabled) means "not allowed". Electron often answers the
# AXManualAccessibility write with -25200 even though it takes effect, so
# 0 and -25200 both count as allowed (ax_ready then checks the tree is readable).
can_control() {
  [ "$(ax trusted)" = 1 ] && return 0
  local r i
  for i in 1 2 3 4 5; do
    r=$(ax enable Discord 2>/dev/null)
    case $r in 0|-25200) return 0 ;; -25211) return 1 ;; esac
    sleep 1   # anything else: Discord still starting
  done
  return 1
}

if ! can_control; then
  if [ -n "${SHARE_IN_APP:-}" ]; then
    ax trusted prompt >/dev/null
    die "ShareToDiscord.app may not control Discord. System Settings > Privacy & Security > System & App Protection Override > + > Recently Requested (or Choose App…) > ShareToDiscord > choose Discord > Always. Then run again."
  fi
  [ -d "$APP" ] || die "this terminal may not control Discord and $APP is missing; run: $0 build-app"
  mkdir -p "$REQ"; rm -f "$REQ/out" "$REQ/rc"; : >"$REQ/args"
  [ $# -gt 0 ] && printf '%s\n' "$@" >"$REQ/args"
  : >"$REQ/out"
  open -W -g "$APP" & opid=$!
  tail -n +1 -f "$REQ/out" & tpid=$!
  wait $opid; sleep 0.5; kill $tpid 2>/dev/null
  exit "$(cat "$REQ/rc" 2>/dev/null || echo 1)"
fi

case "${1:-}" in
  ax)   # maintenance: run an ax() helper command directly, e.g. "ax enable Discord", "ax has Discord exact 'Go Live'"
    shift; ax "$@"; exit ;;
  dump)
    ax enable "${2:-Discord}" >/dev/null 2>&1; sleep 1
    ax dump "${2:-Discord}" "${3:-60}"; exit ;;
  labels)
    ax enable Discord >/dev/null 2>&1; sleep 1
    for v in LBL_JOIN_VOICE LBL_SHARE_SCREEN LBL_MUTE LBL_DEAFEN LBL_HIDE_MEMBERS LBL_SHOW_MEMBERS LBL_APPS_TAB LBL_STREAMING LBL_QUALITY_TEXT LBL_RESOLUTION LBL_FPS LBL_GO_LIVE; do
      if has "${!v}"; then s=visible; else s=absent; fi
      printf '%-18s %-22s %s\n' "$v" "\"${!v}\"" "$s"
    done; exit ;;
  "") ;;
  *) sed -n '2,12p' "$0"; exit 2 ;;
esac

# ---------------------------------------------------------------- main
log "waiting for VLC to be playing"
end=$((SECONDS + T_VLC))
until [ "$(vlc_field state)" = playing ]; do
  [ $SECONDS -lt $end ] || die "VLC not playing at $VLC_STATUS_URL (is START_VLC.sh running?)"
  sleep 2
done
log "VLC playing"

end=$((SECONDS + T_DISCORD))
until case $(ax enable Discord 2>/dev/null) in 0|-25200) true ;; *) false ;; esac \
      && ax dump Discord 1 2>/dev/null | grep -q AXWindow; do
  [ $SECONDS -lt $end ] || die "Discord did not start within ${T_DISCORD}s"
  sleep 2
done
log "Discord is up"

if has "$LBL_STREAMING"; then
  log "already live"; ensure_on "$LBL_MUTE"; ensure_on "$LBL_DEAFEN"; hide_members; exit 0
fi

attempt() {
  open "discord://-/channels/$GUILD_ID/$CHANNEL_ID"; sleep 3

  if has "$LBL_SHARE_SCREEN"; then
    log "already in voice"
  else
    click "$LBL_JOIN_VOICE" || return 1
    # The first press sometimes doesn't connect: press again every 5s while
    # "Join Voice" is still shown.
    local end=$((SECONDS + 2 * T_STEP)) next=$((SECONDS + 5))
    until has "$LBL_SHARE_SCREEN"; do
      [ $SECONDS -lt $end ] || { log "joined voice but no \"$LBL_SHARE_SCREEN\""; return 1; }
      if [ $SECONDS -ge $next ] && has "$LBL_JOIN_VOICE"; then
        click "$LBL_JOIN_VOICE"; next=$((SECONDS + 5))
      fi
      sleep 1
    done
  fi

  # Once in voice: mute and deafen (not fatal if it fails).
  ensure_on "$LBL_MUTE"
  ensure_on "$LBL_DEAFEN"

  # VLC's main window has the same title as its video window, so close it,
  # leaving only the video window in the picker. Needs permission to control VLC.
  local c; c=$(ax closemain "$VLC_PROC" 2>&1); log "VLC main window: $c"
  case $c in "closed "*) ;; *) log "could not close VLC's main window (allow ShareToDiscord to control VLC)"; return 1 ;; esac
  sleep 1

  click "$LBL_SHARE_SCREEN" || return 1

  # Wait for the picker to load. Choose the Applications tab once, then the VLC tile.
  local t picked= apps_done= end=$((SECONDS + T_STEP))
  vlc_targets
  [ ${#TARGETS[@]} -gt 0 ] || { log "VLC reports no title/filename"; return 1; }
  log "picker targets: ${TARGETS[*]}"
  while [ -z "$picked" ] && [ $SECONDS -lt $end ]; do
    if [ -z "$apps_done" ] && has "$LBL_APPS_TAB"; then click "$LBL_APPS_TAB"; apps_done=1; sleep 1; fi
    for t in "${TARGETS[@]}"; do
      if has "$t" exact; then click "$t" exact && { picked=$t; break; }; fi
    done
    [ -n "$picked" ] || sleep 1
  done
  [ -n "$picked" ] || { log "VLC window not found in the share picker"; return 1; }

  if wait_for "$LBL_STREAMING" 8; then
    :   # Discord 0.0.429: picking the window goes live immediately
  elif has "$LBL_GO_LIVE"; then
    click "$LBL_RESOLUTION" || log "WARN: could not select $LBL_RESOLUTION (Nitro required?)"
    click "$LBL_FPS"        || log "WARN: could not select $LBL_FPS fps (Nitro required?)"
    click "$LBL_GO_LIVE" || return 1
    wait_for "$LBL_STREAMING" "$T_STEP" || { log "pressed Go Live but not streaming"; return 1; }
  else
    log "picked the VLC window but not streaming"; return 1
  fi

  if has "$LBL_QUALITY_TEXT" contains; then log "stream quality: $LBL_QUALITY_TEXT"
  else log "WARN: stream quality is not \"$LBL_QUALITY_TEXT\". Set it once by hand in Discord's stream settings; it is remembered."
  fi
}

for i in $(seq 1 "$RETRIES"); do
  log "attempt $i/$RETRIES"
  if attempt || has "$LBL_STREAMING"; then
    hide_members
    log "LIVE: sharing VLC window in channel $CHANNEL_ID"; exit 0
  fi
  ax escape Discord >/dev/null 2>&1; ax escape Discord >/dev/null 2>&1; sleep 2
done
die "failed after $RETRIES attempts. Run './SHARE_TO_DISCORD.sh labels' and see SKILL_SHARE.md"

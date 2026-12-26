# SKILL_SHARE: maintaining SHARE_TO_DISCORD.sh

`SHARE_TO_DISCORD.sh` starts Discord, joins voice channel `678216506013908992`
(server `678213767309557781`) and Goes Live sharing the VLC window at 1080p 60fps.
It's started by hand, after `START_VLC.sh`. It is not chained from it.

## Permission to control Discord (macOS 27+)
- On macOS 27 the **Accessibility** pane only lists apps with an "Accessibility designation"
  (screen readers, voice control). Ordinary apps can't be added there: no +, and dragging
  apps in doesn't work.
- General app control lives in **Privacy & Security → System & App Protection Override**
  (TCC `kTCCServiceAccessibilityPerTarget` / `PostEventPerTarget`). You add an app and
  pick which apps it may control (Always / Ask First), or allow your whole Mac. The added app
  needs a bundle id.
- Grants: **ShareToDiscord → Discord → Always** and **ShareToDiscord → VLC → Always**
  (VLC is needed to close its main window). Nothing else. Each grant covers only its own
  target app: with only Discord granted, `ax enable VLC` gives -25211.
- `can_control` probes Discord directly: `ax enable Discord` returns -25211 = not allowed.
  (Inside the app, `AXIsProcessTrusted()` returned true with only the Discord grant.)

### ShareToDiscord.app
`./SHARE_TO_DISCORD.sh build-app` builds it: an osacompile applet, ad-hoc signed, bundle id
`local.vlcscheduler.ShareToDiscord`, no Dock icon, git-ignored. It exists so the grant
belongs to this script alone, not to everything run from iTerm2. When the terminal
can't control Discord, the script writes its args to `~/Library/Caches/share_to_discord/`,
runs the app (`open -W -g`), and streams back its output and exit code. The app runs
`SHARE_TO_DISCORD.sh --in-app` from its own folder, so script edits need **no rebuild**.
A rebuild changes the signature, and then the grant has to be made again.

## How it works
- Bash runs the steps. A JXA (`osascript -l JavaScript`) helper, `ax()`, inside the
  script finds buttons by **accessibility label** and presses them (AXPress,
  falling back to a click at the element's center). No screen-image matching is used.
- Discord is an Electron app and hides its page content from accessibility by default.
  Setting `AXManualAccessibility` or `AXEnhancedUserInterface` at runtime returns -25200
  and is **ignored** (Discord 0.0.429), so the dump shows only about 11 unlabeled nodes. The fix
  is to launch Discord with **`--force-renderer-accessibility`** (`DISCORD_AX_FLAG`).
  `start_discord` passes it through `open -a Discord --args`. If the /Applications launcher
  doesn't pass it on, the script relaunches the real app it started
  (`~/Library/Application Support/discord/app-*/Discord.app`). If Discord is already running
  without the flag, the script stops, unless `RESTART_DISCORD=1`, in which case it restarts Discord.
- JXA rule (bridging): pass AX elements to `AXUIElement*` functions as **ObjC objects**
  (`ObjC.castRefToObject(ref[0])`, or the items of that NSArray). Raw out-param refs
  and `ObjC.castObjectToRef()` values throw "Ref has incompatible type". `cp()` does this.
- `./SHARE_TO_DISCORD.sh ax <cmd> <args>` runs one `ax()` helper command directly
  (through the app if needed), e.g. `ax enable Discord`, `ax has Discord exact 'Go Live'`.
- Channel navigation uses the deep link `discord://-/channels/<guild>/<channel>`.
- VLC state and the current title/filename come from VLC's web interface
  (`127.0.0.1:8080`, password set in `START_VLC.sh`).
- **The VLC window title isn't stable.** It follows the current item and changes
  every time the scheduler moves on (macOS VLC has no `--video-title`). `vlc_targets` re-reads it
  just before the picker step and tries **exact** tile-name matches: `VLC_WINDOW_TITLE`
  (if set), `meta.title`, `meta.filename`. **Never** add a generic or substring target: on
  2026-12-26 the old `"VLC"` substring fallback matched the terminal window
  "…/VLC-Scheduler" (the picker lists every app's windows) and streamed it.
- **VLC has two windows with the same title**: the main window (playlist/library) and the
  separate video window. The picker shows two identical "<file>.mp4" entries. Before
  opening the picker, the script closes the main window (`ax closemain VLC`: presses the close
  button of each VLC window that contains an AXOutline/AXTable, i.e. the playlist), so only the
  video window is left. Playback continues. `./SHARE_TO_DISCORD.sh ax windows VLC` lists
  VLC's windows with the script's main/video guess.
- Steps: VLC playing → start Discord → deep link → "Join Voice" (pressed again every 5s
  while it's still shown. The first press sometimes doesn't connect) → **Mute and Deafen on**
  (`ensure_on`: reads the AXCheckBox value, 1 = on, and presses only if it's 0, so it never
  toggles them off. Also done when already live. Failures only warn) → close VLC's main window →
  "Share Your Screen" → wait for the picker → "Applications" tab → VLC tile → **Discord goes
  live right away** at the quality last set in the picker (shown there as
  "Custom • 1080p • 60fps", set by hand once) → confirm "Stop Streaming" and the voice-panel
  text "1080p 60FPS" → **Hide Members** (see below). The 1080p/60/Go Live clicks only run if an older Go Live step appears.
  Up to 3 attempts, pressing Escape between them, and any attempt counts as a success if
  "Stop Streaming" is showing.

## Hide Members
"Hide Members" / "Show Members" (AXButton) only exist while a stream tile is **focused**,
i.e. after clicking the stream video. Pressing the tile (AXButton "Call tile, stream, <name>")
**toggles** focus. `hide_members`: Show visible → already hidden; Hide visible → press it;
neither → press **our own** tile (up to twice), then check again. `ax owntile` finds our tile
by matching `<name>` against the texts in the "User status and settings" panel, so it never
opens someone else's stream (that would join it as a viewer) and no username is hard-coded (the repo is public).
Runs after going live and on the already-live path. Failures only warn.

## Setting the window title dynamically (prepared, not yet used)
VLC titles its window from the item's `meta-title`. That can be set for each item through
the HTTP API at the moment it's added. There's no call to retitle an item that's already playing.
```
/requests/status.json?command=in_play&input=<uri>&option=:meta-title=VLC-STREAM
```
(also `in_enqueue`. `httprequests.lua` reads `option`.) To use it: have
`src/vlc.py` `add()`/`enqueue()` pass that `option`, then set
`VLC_WINDOW_TITLE="VLC-STREAM"` in the script. Unverified: whether the leading
`:` is required, and that the macOS window title follows `meta-title`.

## When Discord changes a button
1. Get Discord to the state where the step fails (e.g. open the share picker by hand).
2. `./SHARE_TO_DISCORD.sh labels` shows which configured labels are visible right now.
3. `./SHARE_TO_DISCORD.sh dump | grep -i -n 'live\|share\|voice\|stream'`
   to find the new name. Each line is `AXRole "title" | "description" | "value"`.
   Matching is a case-insensitive exact match on any of those three.
4. Edit the matching `LBL_*` variable in the config block at the top of the script.

## Known risks and how to fix them
| Symptom | Likely cause / fix |
|---|---|
| "may not control Discord" | Make the grant above. If ShareToDiscord isn't under Recently Requested, use Choose App… and pick `ShareToDiscord.app` from the repo folder. |
| It worked, then stopped after `build-app` | A new signature means a new identity. Remove the old ShareToDiscord entry and grant again. |
| A new macOS moves the setting again | Find the pane's text: `plutil -extract en json -o - /System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/Contents/Resources/Localizable.loctable`, and look for new service names with `strings /System/Library/PrivateFrameworks/TCC.framework/Support/tccd \| grep kTCCService`. |
| Every label "absent", dump is about 11 lines | Discord was started without `--force-renderer-accessibility`. Check with `ps -o args= -p $(pgrep -x Discord)`. Quit it and let the script start it. |
| "Ref has incompatible type" | See the JXA bridging rule above. |
| Stream shows VLC's playlist/controls | The main window wasn't closed. Check `ax windows VLC`: if the guess is wrong, fix `isMainVLC()`. |
| "could not close VLC's main window" | Add the ShareToDiscord → VLC grant. |
| VLC tile not found | Discord may be using **Apple's built-in window picker** (ScreenCaptureKit; Discord launches with `ScreenCaptureKitStreamPickerSonoma`). That picker is owned by a different process, which would also need a grant. Find it with `./SHARE_TO_DISCORD.sh dump <ProcessName>` and add a step for it. |
| 1080p/60 warning | Locked without Nitro. The stream still goes live at a lower quality. |
| Clicks land in the wrong place | The center-click fallback needs Discord frontmost and on-screen. AXPress doesn't. |
| Screen sharing stops on its own | The Mac slept or locked. Prevent that (`caffeinate -dis`, Energy settings). |
| Discord needs Screen Recording | One-time grant: Privacy & Security → Screen & System Audio Recording → Discord. |

## Verified facts (update when re-verified)
- 2026-12-26: Discord 0.0.429 (Electron 44), macOS 27.3.1. VLC web interface fields
  `state` and `information.category.meta.filename` read OK via `plutil -extract`.
  `meta.title` is often absent. The Accessibility pane only lists designated apps.
  Granting ShareToDiscord control of Discord in System & App Protection Override **works**:
  inside the app, `AXIsProcessTrusted()` returns true. Walking Discord's tree works
  (the window title reads OK).
- 2026-12-26: Started with `--force-renderer-accessibility` (passed on by `open -a Discord --args`),
  the dump grows from 11 to about 350–700 nodes, and labels are clean aria-labels. Verified:
  the deep link opens the channel page, and **"Join Voice"** (AXButton) is visible there.
  Also present: "Reconnect"/"Dismiss" (a "you were in a voice channel" banner after a restart;
  the script ignores it), "Mute"/"Deafen" (AXCheckBox).
- 2026-12-26 first full run: **Discord's own picker** (not Apple's). Verified labels:
  "Share Your Screen" (AXButton, gone while live), picker tabs "Applications" / "Entire Screen" /
  "Devices" (AXRadioButton), window tiles = AXButton named by window title, "Stop Streaming"
  (AXButton, twice while live), voice panel "1080p 60FPS", call tile "1080P"/"60FPS"/"NITRO
  STREAMING QUALITY"/"LIVE". Picking a tile **went live immediately**, with no Go Live button. The
  first run shared VLC's *main* window (duplicate titles), which led to the closemain step.
- 2026-12-26: VLC grant works (`ax enable VLC` gives -25205, attribute unsupported, which is
  normal for a non-Electron app). `ax windows VLC` correctly guessed 895x401 = main and
  640x424 = video (640x360 video). `ax closemain VLC` closed the main window, and the video window
  stayed open. (VLC showed "paused" right after, but that was the file ending, at time = length = 656 s,
  not the close.)
- 2026-12-26 second full run: closemain and the picker wait worked, and it went live at 1080p 60FPS,
  but it shared the wrong window through the `"VLC"` substring fallback (the video tile hadn't
  loaded yet). Fixed: exact matches only, no fallback.
- 2026-12-26 third full run: **works end to end** (about 10 s, first attempt). VLC titled the window with
  the item's embedded `meta.title` ("Project 1"), not the filename, so trying the title first matters.
  The main window stayed closed when the next item started.
- 2026-12-26: "Mute" and "Deafen" are AXCheckBox with AXValue 1 when on (`ax value Discord Mute`).
  The press path (0 → 1) hasn't been seen yet.
- 2026-12-26: Hide Members verified on the already-live path: hid the list, and a rerun said
  "already hidden" (no toggle back). Pressing our tile toggled focus off and then on (manual test).
- Not yet observed: whether the stream keeps going across item changes (Discord captures
  by window, so a title change shouldn't matter), Join Voice from a fresh start, and Discord
  started by the script from scratch.

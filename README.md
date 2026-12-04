# Pause

A Mac menu bar app that reminds you to look away from the screen. It follows
the 20-20-20 rule by default: every 20 minutes, look at something 20 feet
away for 20 seconds.

## What it does

- **Menu bar countdown.** Click it for **Now** (time to the next break,
  Start break now, +1m / +5m / +15m, Pause breaks) and **Stats** (Screen
  Score out of 100, what cost you points, and the last 7 days as dots).
  Right-click it for a quick menu.
- **"Almost time" pop-up** one minute before a break, with the same snooze
  buttons.
- **Full-screen break**: the screen blurs on every display and a countdown
  runs. Every 4th break is a 5-minute long break. If you're typing when a
  break is due, it waits for a pause in your typing (up to 15 seconds).
- **Nudges**: small reminders to blink (every 10 min) and sit up straight
  (every 30 min). A water reminder can be turned on in Settings.
- **Smart pause**: breaks wait while you're on a call (camera on, or an app
  recording from the microphone) or sharing your screen. When you're done,
  the break comes 30 seconds later. A call that starts during a break ends
  the break, and the break comes back after the call.
- **Posture coach** (off until you turn it on in Settings → Wellness): every
  few minutes the camera turns on for about 2 seconds and Apple's on-device
  pose detection finds your eyes and shoulders. If your posture or distance
  needs fixing, a large panel with a live view helps you fix it (camera on up
  to 90 seconds). Good posture shows nothing.
- **Stepping away**: after 5 minutes without input, or when the Mac is locked
  or asleep, timers stop. Coming back counts as a break.
- **Strictness**:

  | Mode | Snoozes | Skip |
  |---|---|---|
  | Casual | unlimited | any time |
  | Balanced (default) | 1 per break, 3 per day | after 5 seconds, or press Esc twice |
  | Hardcore | none | none |

  In an emergency in Hardcore mode, hold Esc for 3 seconds, or press and
  hold the hint at the bottom of the break screen.

Breaks need no permissions. Pause reads whether the camera or microphone is
in use and how long you've been idle, but never records anything. The
posture coach asks for camera access; frames are analysed in memory and never
saved or sent anywhere.

## Build and install

Requires Xcode (or the Xcode command line tools) on macOS 14 or later.

```bash
scripts/build-app.sh
```

This runs the tests, builds a release, puts `Pause.app` in `/Applications`
and opens it. To build without installing:

```bash
scripts/build-app.sh --no-install
```

Run the tests on their own:

```bash
scripts/test.sh
```

### Testing aids

Launch arguments, for trying things quickly (only read from the command
line, never saved):

| Argument | Effect |
|---|---|
| `-debugWorkSeconds 70` | Breaks every 70 seconds (not saved) |
| `-showPopover YES` | Opens the menu bar panel on launch |
| `-popoverTab stats` | Opens the panel on the Stats tab |
| `-openSettings breaks` | Opens Settings (`general`, `breaks`, `wellness`, `smartPause`, `about`) |
| `-previewNudge blink` | Shows a nudge on launch (`blink`, `posture`, `water`) |

```bash
open /Applications/Pause.app --args -debugWorkSeconds 70
```

`Pause --probe` (from `swift run Pause --probe`) prints what smart pause
sees: idle time, camera, mic, screen sharing and video.

## Where things live

- Settings: `defaults read local.pause.app`
- Stats (30 days): `~/Library/Application Support/Pause/stats.json`. If the
  file can't be read, it's kept as `stats-unreadable-<time>.json` next to it.

## Uninstall

1. Turn off **Start Pause when I log in** in Settings if you turned it on.
2. Right-click the menu bar icon and choose **Quit Pause**.
3. Delete `/Applications/Pause.app`, `~/Library/Application Support/Pause`
   and, if it exists, `~/Library/LaunchAgents/local.pause.app.plist`.
4. Run `defaults delete local.pause.app` and `tccutil reset Camera local.pause.app`.

## Project layout

- `Sources/PauseCore` holds the logic: break scheduler, nudges, stats, Screen
  Score and detection rules. It has unit tests in `Tests/PauseCoreTests`.
- `Sources/Pause` holds the app: menu bar item, panel, pop-up, break screen,
  nudges, Settings, welcome window and the system detectors.
- `docs/design.md` is the design; `docs/superpowers/plans/` is the build plan.

### Posture camera diagnostic

`open /Applications/Pause.app --args -poseProbe YES` turns the camera on for ~10 s, counts how often eyes and
shoulders are found at a few picture sizes, writes the counts to `/tmp/pause-pose-probe.txt` and quits.
No images are kept.

### Code signing

`scripts/build-app.sh` signs with a self-signed certificate called **Pause Local Signing** in your login
keychain when it exists, with the hardened runtime on (so no other program can load code into Pause and use
its camera permission). Keeping the same signing identity means macOS remembers Pause's camera permission
across rebuilds. Without it the build is signed ad-hoc and macOS asks for camera access again after each
update. To remove the certificate: open Keychain Access → login → My Certificates → delete
"Pause Local Signing".

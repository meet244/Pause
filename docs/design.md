# Pause — design

A native macOS menu bar app that tells you to look away from the screen,
modelled closely on LookAway 2.5.1 (the copy in `~/Downloads/LookAway.dmg`),
with its own name, icon and sounds.

## Why

The user wants to cut down screen strain and screen time for their own
wellbeing. They want something that reminds them, on a regular schedule, to
look away from the screen, and that looks and behaves like LookAway, which they
downloaded and liked. It only has to run on their own Mac (macOS 27.2, Apple
Silicon, Xcode 27.2 installed).

## Goals

- Breaks that actually happen: a calm but firm full-screen break on a timer.
- The same look and flow as LookAway: menu bar countdown → glass popover with
  "Now" and "Stats" → "almost time" pop-up with snooze buttons → blurred
  full-screen break.
- Doesn't get in the way when it shouldn't: holds breaks during meetings and
  screen sharing, and notices when you've stepped away.
- Shows how you did today (Screen Score), so the habit is visible.

## Non-goals (this version)

Calendar sync, automations / AppleScript, iPhone/iPad sync, website & app
usage stats, lock-screen widgets, custom wallpapers, Focus-mode filters,
Sparkle auto-update, localisation, App Store distribution.

## Anti-goals (would be a failure even if it works)

- A break that can trap the user (a crash or bug leaves a screen they can't
  close).
- Breaks popping up in the middle of a video call or while presenting.
- Something that is so easy to dismiss it gets ignored, or so annoying it gets
  quit.
- Needing scary permissions (Screen Recording, Accessibility) to work.
- Reusing LookAway's name, icon, sounds or fonts.

## Approaches considered

| Approach | Trade-off | Verdict |
|---|---|---|
| **Native Swift app (SwiftUI + AppKit), menu bar only** | Real blur behind windows, real camera/mic detection, tiny and fast; Mac-only | **Chosen** — LookAway is built this way, and the user only needs it on their Mac |
| Electron / web app | Runs on Windows too, but heavy, no true background blur, no camera/mic "in use" detection | Rejected: the user only needs their Mac |
| Python script with notifications | Fast to write, but notifications are easy to ignore and can't look like LookAway | Rejected: doesn't meet "same UI" |

Scope chosen by the user: **Core + smart pause**.

## What the user sees

### 1. Menu bar item
- Icon (`eye` SF Symbol) plus minutes left, e.g. `12m`. Under one
  minute it shows seconds (`45s`). While paused: icon with a pause badge and
  no time. During a break: `Break`.
- Option in settings: icon only.
- Left-click opens the popover. Right-click opens a quick menu (Start break
  now, Pause ▸, Settings…, Quit).

### 2. Popover (dark glass panel, ~360 pt wide, 24 pt corners)
Header: segmented control **Now | Stats**, gear button (opens Settings).

**Now tab**
```
            ⌛
      Break starts in
          01:13
 [Start break now] [+1m] [+5m] [+15m]

 ⚡ Current focus time            26 mins
 🍃 Upcoming break        Short • 20 secs
 💤 Snoozes left today              2 / 3
 ⏸ Pause breaks           ▸
```
- Rows use coloured rounded-square SF Symbol tiles (yellow, pink, grey, blue).
- "Pause breaks ▸" opens: 30 minutes, 1 hour, 2 hours, Until tomorrow,
  Until I resume.
- When paused, the top area reads "Paused · resuming in 42:10" (or "Paused
  until you resume") with a **Resume** button.
- When smart-paused: "Paused for your meeting" / "Paused while you share your
  screen" / "Paused while you're away", with a line explaining it will resume
  on its own. If a break fell due meanwhile: "A break is waiting until you're
  done."
- Snooze buttons are disabled with "No snoozes left" when the limit is hit,
  and hidden in Hardcore mode.

**Stats tab**
```
      ‹  Today's Screen Score  ›
            ( 80 )        ← ring gauge with dotted halo
  ● Skipped 4 breaks                 ▾15
  ● Spent 1h 10m without a break      ▾5

  Screen time 5h 12m   Breaks 14   Longest stretch 48m
  "Great balance between focus and rest."
```
- ‹ › moves between days (up to 30 days kept).
- Under 30 minutes of screen time: "Not enough screen time to calculate the
  score yet."

### 3. "Almost time" pop-up (pre-break)
- Appears 60 s before a break (setting: off / 30 s / 60 s / 2 min), top-centre
  of the screen with the mouse, floating above all windows, does not steal
  focus.
- App icon, live countdown `00:55`, a short rotating line ("Almost time. Your
  eyes will thank you."), buttons **Start break now / +1m / +5m / +15m**.
- Snoozing from here counts against snooze limits. It closes itself when the
  break starts.

### 4. Break screen
- Covers every display. Background: the desktop, blurred
  (`NSVisualEffectView`, behind-window blending — no screen-recording
  permission needed) with a dark gradient tint.
- Centre: a title ("Look far away."), a one-line instruction ("Rest your eyes
  on something at least 20 feet away until the countdown ends."), a large
  circular countdown ring with time left, and below it **Skip** (when allowed).
- Long breaks get different copy ("Stand up, stretch, drink some water.").
- Messages rotate from a built-in list of ~10 short and ~6 long lines written
  for this app.
- When the countdown ends: soft end sound, then the screen closes by itself
  (default) or waits for **I'm back** (setting: "Keep the break screen up until
  I press I'm back").
- Gentle fade in/out (0.6 s).

### 5. Wellness nudges
Small glass pill that slides in at the top-centre for 4 s, no buttons, no
focus steal, with a little animation on the symbol:
- **Blink** — "Blink slowly a few times." Default on, every 10 min.
- **Posture** — "Sit up straight, relax your shoulders." Default on, every
  30 min.
- **Water** — "Take a sip of water." Default off, every 45 min.
Nudges are skipped while paused, smart-paused, idle, within 1 minute of a
break, or during a break.

### 6. Settings window (standard Mac window with sidebar)
- **General**: Launch at login, menu bar shows time / icon only, break
  strictness (Casual / Balanced / Hardcore), sounds on/off + volume.
- **Breaks**: Work time between breaks (5–90 min, default 20), short break
  length (10 s–5 min, default 20 s), long breaks on/off, long break every
  N breaks (default 4), long break length (default 5 min), pre-break warning
  (off/30 s/60 s/2 min), keep break screen until "I'm back".
- **Wellness**: toggles and intervals for Blink, Posture, Water, with a
  Preview button each.
- **Smart pause**: Meetings (camera on / camera or mic on), Screen sharing,
  Video playing in the front app (default off), Step-away detection (idle
  threshold default 5 min), "Count time away as a break".
- **About**: version, reset today's stats.

### 7. First launch
A short welcome window: what Pause does, the 20-20-20 rule in one line,
"Launch at login" toggle, **Start** button. Shown once.

## How it behaves

### Break cycle
- A work timer counts down from the work interval while you're at the Mac.
- At the warning point the "almost time" pop-up appears; at zero the break
  starts. Every Nth break is a long break (if enabled).
- After a break (taken, skipped or natural), the work timer restarts.
- **Start break now** starts the next break immediately.

### Strictness
| | Casual | Balanced (default) | Hardcore |
|---|---|---|---|
| Snooze (+1/+5/+15m) | unlimited | 1 per break, 3 per day | none |
| Skip during break | any time | after 5 s | no Skip button |
| Pause from popover | yes | yes | yes |

Hardcore still has an emergency exit: **hold Esc for 3 seconds** (shown as a
faint hint after 10 s). This exists so a bug can never trap the user.
Snooze counters reset at local midnight.

### Smart pause (holds breaks)
Checked every 5 seconds, no permission prompts:
- **Meeting**: any camera in use (CoreMediaIO "running somewhere"), or —
  if chosen — any microphone in use (CoreAudio "running somewhere").
- **Screen sharing**: known screen-share/recording helper processes are
  running (macOS Screen Sharing, `screencaptureui` while recording, Zoom's
  share helper `CptHost`, and similar; list kept in code).
- **Video** (optional, default off): the frontmost app holds a
  `PreventUserIdleDisplaySleep` power assertion (display sleep only — apps
  like Claude hold system-sleep assertions all the time and must not count).
  Ignore Amphetamine, caffeinate and Pause itself (the user has Amphetamine
  installed). Verified on this Mac: camera, mic, idle time and power
  assertions can all be read without any permission prompt.

While smart-paused the work timer keeps counting (your eyes are still on the
screen). If it reaches zero the break is held. When the smart pause ends, wait
30 s, then show the "almost time" pop-up and the break. Nudges are not shown
while smart-paused.

### Stepping away
- Idle = no keyboard/mouse input (system idle time), or the screen is locked
  or asleep.
- After the idle threshold (default 5 min), timers freeze ("Paused while
  you're away").
- On return: if the time away was at least as long as a short break and
  "Count time away as a break" is on (default), it counts as a natural break
  and the work timer starts fresh; a small pill says "Welcome back — fresh
  start." Otherwise the timer continues where it was.
- Idle time is not counted as screen time.

### Screen Score (per day)
Starts at 100, minus:
- each skipped break: −5 (max −30)
- each snooze: −2 (max −10)
- time past the work interval without a break: −1 per 5 min, counted per
  stretch (max −30). Shown as "Spent Xh Ym without a break".
- Hardcore emergency exits count as skips.
Floored at 0. Only the top penalty lines are listed. A one-line verdict
depends on the band (90+, 75–89, 50–74, <50).

Per-day record: screen time, breaks taken (scheduled / natural), skipped,
snoozed, longest stretch without a break, penalty minutes. Kept 30 days.

### Sounds
macOS built-in sounds: break start `Glass`, break end `Hero`, nudges
`Tink`. Volume setting applies.

## Technical shape (builder's guide)

- Swift Package (SwiftPM), macOS 14+ deployment target, built with
  `swift build`; a script wraps the binary into `Pause.app`
  (Info.plist with `LSUIElement`, generated icon, ad-hoc signed) and installs
  it to `/Applications`.
- Targets: `PauseCore` (pure logic: scheduler state machine with an
  injectable clock, score calculator, stats store, settings model) with unit
  tests; `Pause` (AppKit + SwiftUI UI, detectors, windows).
- Settings in `UserDefaults`; stats as JSON in
  `~/Library/Application Support/Pause/`.
- Launch at login via `SMAppService.mainApp`; if that fails with the ad-hoc
  signature, fall back to a LaunchAgent plist.
- One 1-second tick drives everything; detectors poll every 5 s.
- Break windows: borderless `NSWindow` per screen at `.screenSaver` level,
  joins all Spaces, works over full-screen apps. The app activates so Esc
  reaches it.

## Decisions I made (correct any of these)

1. Name **Pause** (chosen by the user), own icon (sunset gradient + eye symbol), macOS
   system sounds.
2. Defaults: 20 min work / 20 s break (the 20-20-20 rule), long break 5 min
   every 4th break, 60 s warning, Balanced strictness.
3. Smart pause holds the break rather than stopping the clock.
4. Video smart pause is **off** by default (watching video is still screen
   time).
5. Added a third nudge, **Water**, off by default.
6. Hardcore keeps a hidden emergency exit (hold Esc 3 s).
7. Pre-break pop-up sits top-centre rather than following the mouse.

## Left to the builder

Exact colours and spacing within the dark-glass look, animation curves,
message wording, the list of screen-share helper process names, file layout,
and test structure.

## Addendum: camera posture coach (added 2026-12-03, at the user's request)

Inspired by SuperShrimp, but periodic instead of always-on, and without AI models beyond Apple's
built-in pose detector.

- Off by default. Turning it on asks for camera access once (`NSCameraUsageDescription`).
- **Calibrate:** sit up straight; ~2 s of frames become your baseline (`PauseSettings.postureBaseline`).
- **Checks:** every N minutes of active screen time (2/5/10/15/30, default 5), only while breaks are
  running normally (not near a break, paused, away, in a meeting) and never if another app is using the
  camera. The camera is on for ~2 s (hard limit 4 s); frames are read by Vision
  (`VNDetectHumanBodyPoseRequest`, face landmarks as fallback for the eyes) and never stored.
- **Measures:** eye height, eye spacing (leaning in), head tilt, eyes-above-shoulders in shoulder widths,
  shoulder tilt. Compared to the baseline with Gentle/Normal/Strict thresholds → score and issues.
- **Result:** bad posture shows the animated posture card with advice (Sit up straight / Lean back from
  the screen / Level your head / Even out your shoulders). Stats shows today's good-posture percentage.
- While on, it replaces the timed posture nudge. Smart pause ignores Pause's own camera use.
- **Distance:** every check also estimates distance from the screen from the space between the eyes
  (6.3 cm average, 72° assumed camera view; macOS reports no field of view for this camera). Closer than
  the minimum (default 50 cm, 40–70) always counts as really bad.
- **Really bad posture or too close:** a panel grows out of the notch (~62% × 70% of the screen) with a live
  mirror, pose dots, the advice, live distance and a progress bar. The camera stays on and re-checks every few
  frames; once posture is good and distance is OK for 1.5 s it shows "That's better" and shrinks back into
  the notch. "Later", a break starting, or 90 s also close it.

## Addendum: changes after the full app review (2026-12-04)

These replace anything above that says otherwise.

- **Away vs. sitting still.** Being idle on a call (any smart pause except video) is not being away.
  An idle refund never hands back work counted before a pause, break or sleep. A long tick gap with
  a locked or dark screen counts as sleep even when the wake notice arrives late.
- **Calls.** Meeting detection defaults to "camera or microphone"; the microphone check asks each
  app whether it is recording (macOS 14.2+), ignoring system helpers such as Siri and dictation.
  A call or screen share that starts mid-break ends the break without counting it either way and
  holds it until the call ends. Snoozing a held break moves it back.
- **Typing.** A due break waits for 2 seconds without a key press, at most 15 seconds.
- **Posture panel.** Closes on a warning, a smart pause, going away, a break or a pause, or when
  the coach is turned off; never opens over any of these. Esc or the outlined Later button closes
  it and puts the next check off once. No posture checks while the microphone is in use.
  Turning the coach on calibrates if there is no baseline.
- **Settings.** No "Start a break now" button; the timed posture reminder is off while camera
  checks are on.
- **Stats.** The ‹ › day picker is replaced by 7 dots (last 7 days, coloured by score).
  An unreadable stats file is moved aside, never overwritten.
- **Security.** Hardened runtime with only the camera entitlement; one copy of Pause at a time;
  testing switches are read only from the command line.
- **Timer.** One-shot ticks planned by `TickPlan`: once a second on a break, in the last minute
  (or the warning, if longer) before one, and while the menu bar panel is open and you're away;
  every 2 seconds while away; every 5 seconds otherwise. On-screen countdowns redraw themselves.
- **Settings window** edits a settings-only copy (`SettingsModel`), so ticks don't redraw it; only
  the "Right now" line follows the live status. Settings follows the system light/dark mode.
- **Head turns.** Each frame records where the nose sits between the eyes. Frames turned more than
  0.15 eye spacings (about 20°) from the calibrated pose are left out of checks and live correction.
  A check that only saw a turned head tries again after a minute of screen time.
- **Microphone = call, only when it's really a call.** System services (anything under /System,
  /usr…, or whose path can't be read — e.g. `historicalaudiod`, Siri) never count; FaceTime does.
  An app's mic use counts only after a minute of steady use, so dictation and voice apps don't
  start a "meeting". The camera still counts at once.

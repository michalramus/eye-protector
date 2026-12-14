# Eye Protector

A break reminder for macOS that you cannot wave away by reflex.

During a break it covers **every** display, sits above fullscreen apps, and is
present on every Space — so swiping to another desktop lands you back on it.
Cmd-Tab, Mission Control, the Dock and the menu bar are all disabled while it
is up. Skipping a break is possible, but it costs you: you have to retype a
random hundred-character string, which cannot be pasted. Quitting the app
costs the same. Skips are counted and shown back to you.

This repository also holds Curfew, a second app that blocks the machine at
night and at weekends. It has its own page: [docs/curfew.md](docs/curfew.md).
Everything below is about Eye Protector.

## How it works

```
Idle ──click Start──▶ Session (30 min) ──warning at 30s──▶ Break (30s) ──▶ Idle
       ▲                                                                    │
       └────────────────────────────────────────────────────────────────────┘
```

The overlay is up while Idle as well as during a break: the two differ only in
whether the Start button is live. Starting a session is always one click away,
so this is a gate, not a cage.

The session clock pauses when the machine sleeps or the screen locks. It does
**not** pause when you simply stop typing — watching a video is still screen
time.

## Sound during a break

When a break starts, whatever is Now Playing (Spotify, a podcast, a video in
the browser) is paused and the output device is muted (see below for how the
pause is done). Every 3 seconds while
the break lasts the mute is checked: an unmute is undone and pause is sent
again. Pause is also re-sent every 30 seconds. When the break ends the output is unmuted only if this
app muted it; it stays muted if it already was. Playback is not resumed. The
Idle overlay keeps its sound. A device without a mute control has its volume
set to zero and the old volume put back.

The record both apps share is `~/Library/Application Support/MediaGuard/record.json`.
It lists which app holds the shield (by process id) and what to restore, so
Eye Protector ending a break never unmutes while Curfew's shield is still up,
and the other way round. Changes are made under a `flock`
(waiting at most a second) and written atomically, before anything is muted:
if the record cannot be saved, the pause still happens but the mute does not,
and the save is retried on the next check. A re-check only takes the lock when
something needs changing. A holder whose process is gone is dropped within a
few seconds by whichever app is still running, and an app that crashed clears
its own hold the next time it starts with no shield up. A record that cannot
be read is treated as owing an unmute, given back once nobody holds the shield.

Pausing first uses `MRMediaRemoteSendCommand` from the private MediaRemote
framework. Since macOS 15.4 it is ignored for third-party apps (YouTube in
Firefox keeps playing, only muted), so it is a harmless first try. Then the
system play/pause media key is used. The key toggles, so the rules aim at never
starting playback:

- From a second after the break starts, CoreAudio is asked every 3 s which
  processes send sound (`kAudioHardwarePropertyProcessObjectList`,
  `kAudioProcessPropertyIsRunningOutput`; this works while muted). Only media
  apps count (list below).
- The first press comes only when a media app sends sound on two checks in a
  row spanning at least 3 s, about 4 s into the break.
- No second press while the output still runs: a browser can keep reporting
  output for seconds after pausing, and another press would start the video
  again. The key is pressed again only for a real restart: output quiet for at
  least 3 s, then playing again for at least 3 s.
- If within 10 s of any press a media app that was quiet starts playing (the
  key woke the wrong app), the key is pressed once more to undo that and no
  more keys are sent for this break. Apps are compared, not processes, so a
  new Chrome or Spotify helper is not taken as a new app.
- When Eye Protector and Curfew both hold the shield, only one presses: the
  first holder that has the Accessibility permission when it starts holding,
  named `keySender` in the shared record. The other only mutes. Nobody takes
  over mid-shield: if the key sender releases or dies, the other app only
  mutes until its next break or shield.

Media apps, in `PlaybackPauser.mediaBundleIDs`: Firefox, Safari, Music, TV,
VLC, IINA. In `PlaybackPauser.mediaBundleIDFamilies`, where the sound may come
from a helper whose bundle id starts with the app's: Chrome, Brave, Arc, Edge,
Spotify. Anything else (notification sounds, system sounds, the shield apps)
is ignored. Safari plays through the shared `com.apple.WebKit.GPU` process,
which is not on the list, so Safari may only be muted.

Posting the key needs the Accessibility permission. The first time a press is
due without it, the app asks once (the prompt may sit behind the overlay) and
logs it; until it is allowed only the mute works. Allow "Eye Protector" in System Settings →
Privacy & Security → Accessibility. The build is signed ad hoc, so after a
rebuild macOS may need the entry removed and added again.

## Install

Grab the DMG from [Releases](../../releases). It is ad-hoc signed and not
notarised, so Gatekeeper will refuse it on first launch: right-click the app
and choose Open, or run

```
xattr -dr com.apple.quarantine "/Applications/Eye Protector.app"
```

Apple Silicon only.

## Build from source

```
./build.sh release          # assembles "Eye Protector.app"
./Scripts/make-dmg.sh 1.0   # packages it into dist/
swift test                  # runs the cycle engine tests
```

Curfew builds the same way, with `./build-curfew.sh release` and
`./Scripts/make-dmg.sh 1.0 curfew`.

Needs Xcode 26 or newer. There is no `.xcodeproj` — see
[ADR 0001](docs/adr/0001-swiftpm-package-over-xcode-project.md) for why.

## Settings

Session length, break length, the pre-break warning and launch-at-login, from
the menu bar during a session or the gear on the overlay while idle. Session
1–180 min, break 5–600 s.

## Anki flashcards

Optional. Before a session starts you review a few due Anki cards on the main
display.

1. Install Anki desktop and the AnkiConnect add-on (code `2055492159`), then
   restart Anki.
2. In Settings turn on "Anki flashcards before a session", set the deck (empty
   means all decks) and the card count (1–10).
3. Click Start session. Space shows the answer, keys 1–4 grade
   Again/Hard/Good/Easy. Each grade is sent to Anki as soon as you give it, and
   Anki syncs after the last card. Card HTML runs without scripts or remote
   content. Pictures from Anki's media folder show (PNG, JPEG, GIF, WebP, SVG,
   BMP, up to 5 MB per card); audio is not supported.
4. Press E (or click Edit) to edit the card's note: every field shows its raw
   HTML. Cmd+Return or Cmd+S saves (only changed fields are sent, the card
   then reloads on the same side, other waiting cards of the note refresh too), Tab moves between fields, Esc cancels (a second Esc discards unsaved changes). Space, 1–4 and E do not act
   while editing. If Anki cannot be reached the error shows and your text is
   kept. An edit is not a grade.

If Anki is not running, has no due cards, or does not answer within 3 s, the
session starts as usual. If only the pictures are not loaded by then, the
cards show without them. Errors sending grades are only logged. Other displays
show a hint while the review runs on the main one.

### Anki watchdog

With flashcards on, Eye Protector keeps Anki and AnkiConnect up while the
overlay shows a Break or the "Start session" screen (never during a Session).
It pings AnkiConnect (5 s timeout) off the main thread: every 5 s while Anki
is not known to be healthy, every 30 s after a good ping.

- Anki not running: it is launched without taking focus. At most once per 60 s;
  if launching fails, the wait doubles up to 30 min.
- Anki running for at least 60 s and pings failing for 30 s straight (for
  example the add-on did not load): Anki is restarted, unless this app sent
  Anki a grade or sync in the last 90 s. Quit is graceful so Anki saves; if it
  has not exited after 120 s it is force-killed. Then it is launched again. At
  most one restart per 5 min, and after 2 restarts in a row that did not bring
  AnkiConnect back it stops restarting until a ping succeeds.
- A good ping resets the failure state. Decisions are logged under subsystem
  `eye-protector`, category `anki`.

A restart closes an open Anki window.

## Skipping and quitting

Both show a hundred random alphanumeric characters that must be retyped
exactly. Paste, drag-and-drop and Services are all blocked on the field, and
the string itself is not selectable, so it has to be typed — about half a
minute of it. Wrong keystrokes simply do not land, so you never lose a
part-finished attempt to one slip.

This is a cost, not a lock. Force Quit still works, and so does a screenshot
and an OCR tool. The point is that skipping is no longer the path of least
resistance. See [ADR 0005](docs/adr/0005-retyping-a-random-string-instead-of-a-key-hold.md).

## It cannot trap you

An app that deliberately locks your screen has to be honest about its failure
modes, so there are three independent ways out that do not depend on this
code being correct:

- Force Quit stays enabled, as do log out, restart and shut down.
- A dead-man's switch returns you to Idle within a minute of a break's due
  end, however confused the state machine gets.
- A watchdog on its own thread ends the process outright if the main thread
  stops responding while the screen is locked out.

See [ADR 0004](docs/adr/0004-force-quit-stays-enabled.md).

## Layout

| Path | What |
| --- | --- |
| `Sources/EyeProtectorCore` | The cycle as a pure, clock-free value type. All the tests point here. |
| `Sources/EyeProtectorApp` | AppKit adapter: windows, lockout, menu bar, settings. |
| `Sources/CurfewCore`, `Sources/CurfewApp` | Curfew: the schedule as a pure value, and the root daemon and shield agent. See [docs/curfew.md](docs/curfew.md). |
| `Sources/ShieldUI` | The overlay, challenge field, safety nets and media guard both apps share. |
| `Sources/MediaGuardCore` | The pause-and-mute rules and the shared record on disk, as pure logic. |
| `CONTEXT.md` | Glossary. Session, Break, Space, Lockout and friends mean specific things. |
| `docs/spec.md` | What was asked for, as user stories. |
| `docs/adr/` | Decisions that would otherwise look arbitrary. |
| `docs/manual-checks.md` | The things no unit test can honestly cover. |

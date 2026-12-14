# Curfew

A second app in this repo, built from `Sources/CurfewApp`. Where Eye Protector
interrupts a working day, Curfew blocks the machine outright on a schedule:
nights and weekends. It is for someone who is an admin on their own machine and
has asked not to be able to talk themselves out of it at 23:00.

**It blocks the screen once installed.** Read [Ways out](#ways-out) before
running `--install`, and do not try it on a machine you need.

## What it does

By default the shield is up from 20:00 to 11:00 every day, and all day on
Saturday and Sunday. It covers every display, the way Eye Protector's overlay
does.

Getting through costs a retyped string, 200 characters, which cannot be pasted.
A passed challenge buys 20 minutes at night and 30 at the weekend. When the
time is up the shield comes back; a short warning appears before it does. The
schedule, the toll and the grace are all in the config file below.

## Two processes, one binary

`curfew --daemon` runs as root and owns the config, the state and the clock. It
draws nothing. `curfew --agent` runs as the user, draws the shield and reports
what was typed. It decides nothing, and the daemon puts it back within a few
seconds if it is killed or booted out.

The reason is that anything the user can write, the user can edit: a state file
in their home directory would turn "20:00" into "2030" with one line. So the
state lives with root. [ADR 0006](adr/0006-curfew-state-belongs-to-a-root-daemon.md)
has the argument, including why a missing or corrupt file means "shield up"
and why winding the clock back counts as tampering.

## Double-clicking the app

Without `--install`, opening `Curfew.app` from Finder runs both halves in the
one process, in the user's own session, with the config and state under
`~/Library/Application Support/Curfew`. It obeys the same schedule and asks for
the same challenge. But quitting or killing it ends it and nothing brings it
back, and the state file is one the user can edit. So it is a way to live with
the thing before handing it root, not a curfew.

Once `--install` has run, double-clicking attaches to the root daemon instead.

## Config

`/Library/Application Support/Curfew/config.json`, root-owned. Edit it with
`sudo`; the daemon reloads it within a second. Every field is optional and
falls back to its default, so the file may hold only the lines being changed.
Out-of-range values are clamped, not rejected.

| Field | Default | Bounds |
| --- | --- | --- |
| `nightStart` | `"20:00"` | May wrap midnight |
| `nightEnd` | `"11:00"` | |
| `weekendDays` | `[1, 7]` | 1 is Sunday, 7 is Saturday; values outside 1–7 are dropped. These days are blocked end to end |
| `nightGrace` | 1200 (20 min) | 60–14400 seconds |
| `weekendGrace` | 1800 (30 min) | 60–14400 seconds |
| `warningLead` | 120 seconds | 0 up to the shorter of the two graces |
| `challengeLength` | 200 | 10–1000 characters |
| `unlockDelay` | 300 (5 min) | 0–3600 seconds of awake time between a passed challenge and the unlock; 0 unlocks at once |
| `challengeCooldown` | 300 (5 min) | 0–3600 seconds of awake time after a grace ends before the challenge is offered again; 0 offers it at once |
| `journalDirectory` | none, journal off | Folder path, `~` allowed. Entries are `.md` files, written by the agent as the user |

`nightStart` and `nightEnd` are `"HH:MM"` strings, 24-hour, for example
`{"nightStart": "21:30"}`.

Reloading the config does not change an unlock delay or a challenge cooldown that is already running.

During a [lockdown](#lockdown) config changes wait until it ends.

## Unlock delay

A passed challenge does not unlock at once. The shield stays up, the challenge
field goes away and a countdown shows ("Unlocking in 05:00"). When it reaches
zero the shield drops and the grace starts from that moment, with the usual
length.

- The countdown runs on awake time, so it pauses while the Mac sleeps.
- There is no cancel. Typing again while it runs is rejected.
- It is held in memory only. Restarting the daemon drops it: the shield stays
  up with a fresh challenge, and the delay starts over once that is typed.
- It is also dropped when the blocked period ends or the clock goes backwards.
- Typing never lifts a clock-rollback shield: that would make the date setting the cheapest bypass.
- `unlockDelay` 0 gives the old immediate unlock.

## Challenge cooldown

When a grace ends and the shield comes back in the same blocked period, the
challenge is not offered at once. The shield shows "Challenge available in
05:00" instead of the field; when it reaches zero the challenge appears as
usual. This keeps a passed challenge from becoming a loop of back-to-back
unlocks.

- Only after a grace ends. The first shield of a night or weekend shows the
  challenge immediately.
- It runs on awake time, so it pauses while the Mac sleeps.
- Typing during it is rejected ("The string is not available yet.").
- The daemon saves `gracedPeriodEndsAt` in `state.json`: when the blocked
  period ends in which the latest grace was bought. The countdown itself is
  memory only. After a daemon restart inside that period the countdown starts
  again at full length, so killing the daemon is no shortcut.
- It is dropped when the blocked period ends or the clock goes backwards.
- `challengeCooldown` 0 turns it off.
- The event log has `cooldown started` and `cooldown finished`; `--status`
  prints `cooldown: mm:ss` while it runs.

## Lockdown

From up to 2 hours before the shield rises (night or weekend start) until the
blocked stretch ends, Curfew is in lockdown. It covers the whole blocked
period, graces and unlock delays included: an unlock does not end it. Friday
night runs into the weekend, so a Friday lockdown lasts until Monday's shield
fall. The lead fits the free gap before the rise: gap minus 30 minutes, at
least 0 and at most 2 hours. A gap of 2 h 30 or more gets the full 2 hours, a
1 hour gap locks down for its last 30 minutes, and a gap under 30 minutes is
free throughout. So the first 30 minutes of every free gap always allow
uninstalling. Both numbers are fixed in the code, not config fields, so they
cannot be shortened from the config file.

During a lockdown:

- `--uninstall` refuses and exits non-zero, saying when it ends: `Uninstall is
  locked until Tue 11:00.` It asks the daemon. If the daemon does not answer it
  works the window out itself from the frozen copy of the config, or from
  `config.json` when there is none. A missing `config.json` counts as the
  default config, as it does for the daemon. If either file exists but cannot
  be read or does not parse, it refuses.
- The daemon ignores every change to `config.json`. It keeps the config that
  was in force when the lockdown began, so moving `nightStart` later cannot
  shorten the window either, not even an edit made just before it begins. The
  copy is saved as `frozen-config.json` in the support directory, so
  restarting the daemon keeps it. When the lockdown ends the copy is dropped
  and the edited config takes effect.
- If the daemon starts and finds `frozen-config.json` unreadable, it freezes
  the default config while either the default or the disk config is in a
  lockdown, and writes a fresh copy. Outside any lockdown it deletes the bad
  file. A failed write shows as a problem in `--status` and is retried every
  second.
- A config that blocks every day end to end (no free time at all) is
  rejected. The daemon keeps the previous config and logs `config rejected (no
  free time)` once per file change, also across restarts (the file's
  modification time is kept in `rejected-config`). At startup, with no usable
  frozen copy, it uses the default config instead. `--install` refuses such a
  file, or one that cannot be read or parsed. `--uninstall` with the daemon
  down refuses too: `config.json has no free time; fix it to uninstall.` A
  frozen copy that never ends (from an older version) is dropped by the daemon
  and removed by `--install`.
- `--status` prints `lockdown: until <date>`.
- The event log has `config frozen until …`, `config change ignored
  (lockdown)` (once per change) and `config unfrozen`.

This is a commitment device, not a security boundary. Root can still boot the
daemon out and delete the plists and `frozen-config.json` by hand; see
[Ways out](#ways-out).

## Journal

With `journalDirectory` set, the shield on the main display has a "Journal"
button. It opens a list of the folder's `.md` entries, newest first, and an
editor for the chosen one. "New entry" creates a file named like
`2026.12.08 Tuesday - `; renaming the name field renames the file. Text is
saved about a second after the last edit, and when switching entries, closing
the journal or when the shield comes down. An entry that was only opened is
never rewritten. Other displays show the plain shield.

## Sound while the shield is up

When the shield comes up, including the unlock delay and cooldown screens,
whatever is Now Playing is paused and the output device is muted. Every 3
seconds while the shield is up the mute is checked: an unmute is undone and
pause is sent again. Pause is also re-sent every 30 seconds. When the shield comes down
the output is unmuted only if Curfew muted it; playback is not resumed. A
device without a mute control has its volume set to zero and put back. The
agent does this, as the user; the daemon has no part in it.

The record both apps share is `~/Library/Application Support/MediaGuard/record.json`.
It lists which app holds the shield (by process id) and what to restore, so
Curfew lifting never unmutes while an Eye Protector break is still on, and the
other way round. Changes are made under a `flock`
(waiting at most a second) and written atomically, before anything is muted:
if the record cannot be saved, the pause still happens but the mute does not,
and the save is retried on the next check. A re-check only takes the lock when
something needs changing. A holder whose process is gone is dropped within a
few seconds by whichever app is still running, and an app that crashed clears
its own hold the next time it starts with no shield up. A record that cannot
be read is treated as owing an unmute, given back once nobody holds the shield.

Pausing first uses `MRMediaRemoteSendCommand` from the private MediaRemote
framework. Since macOS 15.4 it is ignored for third-party apps (YouTube in
Firefox keeps playing, only muted), so it is a harmless first try. A second
after the shield comes up the agent asks CoreAudio which processes are sending
sound (`kAudioHardwarePropertyProcessObjectList`,
`kAudioProcessPropertyIsRunningOutput`; this works while muted). If one is, it
presses the system play/pause media key once. The key toggles, so it is
pressed only when something plays, and the result is checked 1.5 s later:

- a process that was quiet started playing (the key woke the wrong app): the
  key is pressed once more to undo that, and no more keys until the shield
  comes down
- otherwise no second press, even if the output still runs: a browser can
  keep reporting output for seconds after pausing, and another press would
  start the video again. The key is pressed again only for a real restart:
  output quiet for at least 3 s, then playing on two re-checks in a row
  (about 6 s)

Ignored as "playing": the agent's own process, Eye Protector and Curfew, and a
few system processes that make sound without being media
(`systemsoundserverd`, `com.apple.PowerChime`, `com.apple.accessibility.heard`
for Background Sounds, `com.apple.CoreSpeech`,
`com.apple.audio.Core-Audio-Driver-Service.helper`). Everything else counts,
including processes without a bundle id.

Posting the key needs the Accessibility permission, granted to the agent (the
process in your session); the root daemon never posts keys. On the first
shield without it the agent asks once (the prompt may sit behind the shield)
and logs it; until it is allowed only the mute works. Allow "Curfew" in System
Settings → Privacy & Security → Accessibility. The build is signed ad hoc, so
after a rebuild macOS may need the entry removed and added again.

## Install and uninstall

```
./build-curfew.sh release
cp -R Curfew.app /Applications/
sudo /Applications/Curfew.app/Contents/MacOS/Curfew --install
```

The DMG from `./Scripts/make-dmg.sh <version> curfew` holds the same app. It is
ad-hoc signed and not notarised, so clear the quarantine flag as for Eye
Protector.

`--install` writes a LaunchDaemon and a LaunchAgent, writes a default config if
there is none, and starts the daemon. The plists point at the binary that ran
`--install`, so run it from `/Applications`, where the daemon expects to find
it.

### Upgrading

Replace the app, never overwrite it in place, and swap it in one step:

```
sudo cp -R Curfew.app /Applications/Curfew.app.new
sudo rm -rf /Applications/Curfew.app
sudo mv /Applications/Curfew.app.new /Applications/Curfew.app
```

Both
processes notice that their executable on disk changed (new inode, time or
size), wait for it to stay the same for two checks of five seconds, log
`binary changed, restarting` and exit. launchd (`KeepAlive`) starts the daemon
and the agent again on the new binary, within about ten to fifteen seconds.
`--install` is only needed when the plists change.

- A missing or half-copied file is never acted on, and neither is a bundle
  whose code signature does not validate (ad-hoc signing is fine); that is
  logged once and checked again.
- The agent waits with a binary-change restart until the shield is down, so
  the screen is not dropped mid-night.
- The daemon saves its state before it exits. A running unlock delay and a
  challenge cooldown are held in memory only and start over, as after any
  daemon restart. During a lockdown nothing weakens: the frozen config is
  already on disk.
- The agent also exits at once after three polls in a row that are answered
  but cannot be decoded, or that carry a `protocolVersion` newer than its own,
  so a stale agent cannot sit on "The daemon did not answer". A timeout, a
  dropped connection or an older daemon never counts.
- Only the launchd-run processes do this. A hand-run `--daemon` or `--agent`,
  one under `CURFEW_ROOT`, and the standalone app keep running.

```
sudo /Applications/Curfew.app/Contents/MacOS/Curfew --uninstall
```

stops both jobs, removes both plists and deletes the state file and the frozen
config. The config and the log stay behind in the support directory. During a
[lockdown](#lockdown) it refuses.

## Status and logs

```
/Applications/Curfew.app/Contents/MacOS/Curfew --status
```

asks the daemon over its socket and prints the period, whether the shield is
up and why, when it next rises, what a challenge buys and how many times it has
been unlocked. No `sudo` needed. If it cannot reach the daemon it says so, and
the agent will be showing the shield for the same reason.

Events are in `/Library/Application Support/Curfew/events.log`; the daemon's
stderr is in `daemon.log` next to it.

## Ways out

None of these is hidden, because pretending would buy nothing against someone
who knows where the process lives. Each one is deliberate and takes minutes.

- `sudo launchctl bootout system/com.michalramus.curfew.daemon` ends the
  daemon. This is also what `--uninstall` does, and it works during a
  lockdown, as does deleting the plists by hand.
- Recovery mode: remove the plists from there.
- Another machine over ssh, if Remote Login is on. The shield is a window and
  a set of presentation options; it has no opinion about sshd.
- A second admin account buys seconds rather than a session: the daemon
  follows whoever owns `/dev/console`, so switching users gets that session
  shielded too within about five seconds — enough time to run a command you
  already know, not enough to go looking for one.
- A script that talks to the daemon's socket before the curfew starts can
  unlock it, since the daemon cannot tell who is typing.

### If you are locked out right now

While the shield is up you cannot reach a terminal: process switching is off.
The two routes that do not depend on this app behaving are ssh from another
machine, and a restart into Recovery to delete

```
/Library/LaunchDaemons/com.michalramus.curfew.daemon.plist
/Library/LaunchAgents/com.michalramus.curfew.agent.plist
```

Turning Remote Login on *before* the first install is the cheap insurance, and
costs nothing if it is never needed.

Not a way out: `launchctl bootout gui/$UID/com.michalramus.curfew.agent`. It
needs no password, but the daemon bootstraps the agent again within seconds.

Force Quit and logging out stay enabled, as in
[ADR 0004](adr/0004-force-quit-stays-enabled.md).

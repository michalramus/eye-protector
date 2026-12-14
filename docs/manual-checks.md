# Manual checks

Everything the cycle engine does is covered by `swift test`. Everything below
depends on the window server, the menu bar or a real human holding a key, and
has no honest unit test — so it is checked by hand.

Run `./build.sh && open "Eye Protector.app"`. Set Session to 1 min and Break to
10 s in settings first, so a full cycle takes about a minute.

## Lockout

Last verified: macOS 27.0.1, 2026-10-16.

With the Overlay up, none of these may reach another application:

- [ ] Three-finger swipe between Spaces — the Space change is *allowed* to
      happen; the Overlay must be there on arrival (see ADR 0003)
- [ ] Mission Control (F3, or four-finger swipe up)
- [ ] Cmd-Tab
- [ ] Clicking a second Display — it must be covered too
- [ ] Cmd-Q
- [ ] Clicking where the Dock would be
- [ ] A fullscreen app running behind the Overlay stays behind it

Force Quit (Cmd-Opt-Esc) **must** still work, and so must log out, restart and
shut down. All three are deliberate — ADR 0004.

- [ ] Another app stealing focus during a Break does not end Lockout: the
      Overlay takes activation back
- [ ] One cursor, not two: hover a link in a browser so the pointer is a
      pointing hand, then wait for the Overlay. Pass: exactly one cursor is
      visible when it appears, and it moves with the mouse; over the retype
      field it is the text cursor, elsewhere the arrow

## The cycle

- [ ] Launching shows the Overlay with Start live
- [ ] Start hides the Overlay and restores the Dock and menu bar
- [ ] The menu bar shows a counting-down timer during the Session
- [ ] The Warning appears top-right on every Display before the Break
- [ ] The Break arrives on time and covers every Display
- [ ] The Break ends into Idle with the Overlay still up and Start live
- [ ] Today's counts in settings go up as expected

## Skipping a Break

- [ ] "Skip this break" shows a hundred-character challenge
- [ ] Typing a wrong character does nothing at all — it does not appear
- [ ] Correct characters dim in the displayed string as you go
- [ ] Cmd-V does not fill the field, with the string on the clipboard
- [ ] Dragging selected text onto the field does nothing
- [ ] The displayed string cannot be selected with the mouse
- [ ] Cmd-A in the field does nothing
- [ ] Completing it starts a new Session immediately
- [ ] The skipped count goes up by one
- [ ] Cancel returns to the Break with the timer still running
- [ ] If the Break ends while you are typing, the challenge disappears rather
      than letting you finish for nothing

## Quitting

- [ ] Quit on the Overlay shows the same challenge
- [ ] Quit in the menu bar popover shows it too
- [ ] Clicking outside the popover mid-challenge does not close it
- [ ] Completing it quits the app
- [ ] Force Quit still bypasses the whole thing, as designed

## Sleep and lock

- [ ] Lock the screen mid-Session, wait, unlock: the remaining time is
      unchanged, not advanced
- [ ] Close the lid mid-Break, reopen: the Break resumes rather than having
      expired
- [ ] Leave the machine untouched but awake past the display-sleep timeout:
      the Session clock must keep running. Display sleep is *not* the user
      going away

## Displays

- [ ] Plug in a Display during a Break: it gets covered within a moment
- [ ] Unplug one during a Break: the rest stay covered, nothing crashes
- [ ] Swap one Display for a different one without changing the count: the
      Overlay must re-cover the new arrangement, not sit on stale frames

## Settings

- [ ] Changing the Session length mid-Session takes effect immediately
- [ ] Settings are reachable from the Overlay gear while Idle
- [ ] Settings are reachable from the menu bar during a Session
- [ ] Values survive a quit and relaunch
- [ ] Launch at login: toggle on, reboot, confirm the Overlay appears. If the
      toggle refuses and shows an error, that is the ad-hoc signing limitation
      in ADR 0001 — fall back to a LaunchAgent plist

## Anki flashcards

- [ ] Anki off in Settings: Start session begins the session at once
- [ ] Anki on, Anki app closed: "Loading cards…" for up to 3 s, then the session starts
- [ ] Anki on, deck with no due cards: session starts at once
- [ ] Anki on, due cards: card shows readable on dark, progress "1/2", Space reveals, keys 1–4 grade
- [ ] Each grade shows in Anki right after it is given; the session starts after the last card
- [ ] Quit from the other display mid-review: grades already given are in Anki
- [ ] A card with a remote image or link: nothing loads, clicking does nothing
- [ ] A card with a picture from Anki media (question and answer side): the picture shows; a name with a space or non-ASCII letters works too
- [ ] A card whose picture file is missing from Anki: broken image, card still reviewable
- [ ] A card with an audio `[sound:...]` tag: no audio plays, no crash
- [ ] Double-clicking Start while loading does not start twice
- [ ] Two displays: review only on the main display
- [ ] Anki not responding: the UI stays responsive, no watchdog kill
- [ ] Edit (E) on question and on answer: editor lists the note's fields in Anki's order with raw HTML, monospaced; typing space, 1-4 and e only types
- [ ] Paste (Cmd+V) works in a field; quotes and dashes are not turned into smart ones
- [ ] Cmd+Return and Cmd+S save; the same card shows again on the same side with the new text, picture still shows, progress unchanged, no grade sent
- [ ] Esc with no edits closes; Esc after typing asks "Discard changes?", a second Esc discards; Anki's note is unchanged
- [ ] The first field has the cursor when the editor opens; Tab and Shift-Tab move between fields
- [ ] With an input method (e.g. Japanese) composing text, Esc does not close the editor
- [ ] Two cards of one note in a session: after editing the first, the second shows the new text
- [ ] Quit Anki, then Save: orange error in the editor, text kept; restart Anki, Save again works
- [ ] Edit an Anki field and check in Anki's browser that only that field changed
- [ ] Other display during loading or review: hint text, Start, Settings and Quit disabled; clicking it does not break Space/1-4 on the main display

### Anki watchdog

Watch with `log stream --predicate 'subsystem=="eye-protector" AND category=="anki"'`.

- [ ] Anki on, quit Anki, wait for a Break or sit on the Start screen: within ~5 s Anki relaunches, focus stays on the overlay
- [ ] Quit Anki again right after: it is not relaunched for 60 s
- [ ] During a Session (Anki closed): Anki is not launched, no log lines
- [ ] Anki off in Settings, Anki closed, overlay up: Anki is not launched
- [ ] Anki running but AnkiConnect missing (disable the AnkiConnect add-on in Anki, restart Anki once, leave it disabled): on the overlay, 60 s after Anki started and 30 s of failed pings Anki is quit and relaunched; log says restarting
- [ ] After that restart, no second restart for 5 min; after the second useless restart the log says it gives up until Anki responds
- [ ] Anki that ignores quit (for example a modal dialog open): force-killed after 120 s, then relaunched
- [ ] The UI stays responsive during all of this, no watchdog kill

## Sound during a break

- [ ] Play Spotify or a YouTube video, wait for a break. Pass: playback
      pauses and the output is muted
- [ ] During the break, unmute with the volume keys or press play in another
      way. Pass: within about 3 seconds it is muted; paused again within
      about 10 seconds
- [ ] After the break: the volume is back, nothing plays until started by hand
- [ ] Mute before the break. Pass: still muted after it
- [ ] Idle overlay (not a break): sound is left alone
- [ ] Kill the app (`pkill EyeProtectorApp`) during a break, relaunch it.
      Pass: sound comes back once it starts in Idle
- [ ] Break while Curfew's shield is up, then the break ends. Pass: still
      muted until Curfew's shield comes down too
- [ ] Eye Protector allowed in Accessibility. YouTube fullscreen in Firefox,
      wait for a break. Pass: the video is paused within about 5 seconds
      (not only muted); the log shows "pressing play/pause" once, and the
      video stays paused for the whole break
- [ ] The same with Spotify. Pass: paused within about 5 seconds, not
      started again
- [ ] Nothing playing, Spotify paused, wait for a break. Pass: nothing starts
      playing; no "pressing play/pause" in the log
- [ ] Remove Eye Protector from Accessibility, play a video, wait for a
      break. Pass: muted, the permission prompt or log line shows once, no
      key is pressed
- [ ] Video playing while Curfew's shield is up, then a break starts too.
      Pass: "pressing play/pause" appears in only one app's log, the video
      stays paused
- [ ] A notification sound during the break after the video paused. Pass:
      the video stays paused

## Safety nets

- [ ] With the dead-man's switch temporarily shortened, a Break that never
      ends still returns to Idle and Start becomes clickable

### The main-thread watchdog

This is the only safeguard that survives the main thread failing, and its only
action is ending the process, so it cannot be unit-tested. `StallPolicy`
covers the decision; this covers the act.

```
EYE_PROTECTOR_WEDGE_AFTER=3 "./Eye Protector.app/Contents/MacOS/EyeProtectorApp"
```

The Overlay appears and Lockout engages, the main thread hangs on purpose
after 3 s, and about 10 s later the process should die on its own — printing
to stderr as it goes — and hand the Dock and menu bar back. Expect roughly 13
seconds of a black, genuinely frozen screen: the Start button will not respond
during it, which is the whole point.

- [ ] The process exits by itself and the desktop comes back
- [ ] Without the env var set, normal use never triggers it

## Curfew

**These need a real install, and an installed Curfew blocks the screen.** Run
them only on a machine you are willing to have blocked, with another way in
ready (see "Ways out" in [curfew.md](curfew.md)). Nothing here is safe to try
on a machine you need.

Setup: `./build-curfew.sh release`, copy `Curfew.app` to `/Applications`, then
`sudo /Applications/Curfew.app/Contents/MacOS/Curfew --install`. Shorthand
below: `curfew` is that binary. To avoid waiting for 20:00, edit the config with
`sudo` and set `nightStart` a couple of minutes ahead of now (the daemon
reloads within a second), and `nightGrace` to 120 so a full cycle is quick.
Set it back afterwards.

- [ ] The shield appears when the night window opens: wait for `nightStart`.
      Pass: every display is covered within a few seconds of that minute, and
      `curfew --status` says `shield: up`
- [ ] Typing the string buys the configured time: type the challenge in full.
      Pass: the shield drops, `--status` shows `shield: down` and
      `unlocks:` one higher, and it comes back after `nightGrace` (with the
      warning shown `warningLead` before). Wrong keystrokes do nothing and the
      field rejects paste
- [ ] The unlock delay counts down: with the default `unlockDelay`, type the
      challenge in full. Pass: the shield stays up, the field is gone, a
      countdown reads "Unlocking in 05:00" and falls on every display, there is
      no cancel button, and `events.log` shows `delay started`. At 00:00 the
      shield drops, `unlocks:` is one higher, and the grace equals `nightGrace`
      (log shows `delay finished`, then `shield down`)
- [ ] The delay pauses during sleep: start the delay, close the lid for a
      minute, open it. Pass: the countdown resumes close to where it stopped,
      not a minute lower
- [ ] A restart loses the delay: start the delay, then
      `sudo launchctl kickstart -k system/com.michalramus.curfew.daemon`.
      Pass: the shield stays up and shows a new challenge, not a countdown
- [ ] No delay when configured off: set `unlockDelay` to 0 and type the
      challenge. Pass: the shield drops at once, as before. Set it back
- [ ] The challenge cooldown holds the field back: with a short `nightGrace`
      (60) pass a challenge and let the grace end. Pass: the shield returns with
      "Challenge available in 05:00" and no field, `--status` shows
      `cooldown:`, `events.log` shows `cooldown started`; at 00:00 the
      challenge appears (log shows `cooldown finished`)
- [ ] The first shield of a night has no cooldown: pass 20:00. Pass: the
      challenge shows at once
- [ ] The cooldown pauses during sleep: close the lid for a minute during it.
      Pass: it resumes close to where it stopped
- [ ] A restart restarts the cooldown: during it,
      `sudo launchctl kickstart -k system/com.michalramus.curfew.daemon`.
      Pass: the countdown is back at the full length
- [ ] No cooldown when configured off: set `challengeCooldown` to 0, let a
      grace end. Pass: the challenge shows at once. Set it back
- [ ] The field stays put while typing: type most of the string. Pass: the box
      neither grows over the string above it nor hides what you have just
      typed, and the tail being typed is always in view
- [ ] Killing the agent keeps the grace: while unlocked, run
      `pkill -f 'Curfew --agent'`. Pass: within a few seconds the agent is
      running again (`pgrep -f 'Curfew --agent'`), the shield is still down,
      and `--status` shows the same unlock time rather than a fresh one
- [ ] The daemon restores a booted-out agent: run
      `launchctl bootout gui/$UID/com.michalramus.curfew.agent`. Pass:
      `launchctl list | grep curfew.agent` shows the job again within ten
      seconds, with no password asked
- [ ] Deleting the state file while unlocked brings the shield back:
      `sudo rm "/Library/Application Support/Curfew/state.json"`. Pass: the
      shield returns within a few seconds and the grace is gone
- [ ] Rebooting inside the night window lands on a shield: reboot with the
      window open and log in. Pass: the shield is up at login, with no moment
      of a usable desktop beyond the login screen itself
- [ ] Lockdown blocks uninstall: set `nightStart` about 1 h 50 min ahead.
      Pass: `--status` shows `lockdown: until <night end>`, `events.log` shows
      `config frozen until`, and `sudo curfew --uninstall` prints
      `Uninstall is locked until …`, exits non-zero and leaves both jobs loaded
- [ ] Lead fits a short gap: set `nightEnd` 1 h from `nightStart` ahead
      (a one-hour free gap), start 40 min before the rise. Pass: `--status`
      shows no lockdown during the first 30 min of the gap and
      `lockdown: until <night end>` for the last 30; `--uninstall` is allowed
      in the first 30 min and refused after
- [ ] Config with no free time is rejected: set `weekendDays` to
      `[1,2,3,4,5,6,7]`. Pass: `events.log` shows `config rejected (no free
      time)` once, the old schedule still applies, and `sudo curfew
      --install` prints an `Install refused` message and exits non-zero
- [ ] Lockdown ignores config edits: during it, move `nightStart` later.
      Pass: `events.log` shows `config change ignored (lockdown)` once,
      `--status` still shows the lockdown, the shield rises at the old time
- [ ] A restart keeps the frozen config: during it,
      `sudo launchctl kickstart -k system/com.michalramus.curfew.daemon`.
      Pass: `--status` still shows the same lockdown end
- [ ] Uninstall without the daemon still refuses: during it,
      `sudo launchctl bootout system/com.michalramus.curfew.daemon`, then
      `sudo curfew --uninstall`. Pass: refused with the same end time.
      Bootstrap the daemon again afterwards
- [ ] The lockdown ends with the blocked period: wait for `nightEnd`.
      Pass: `events.log` shows `config unfrozen` and then the edited config
      reloaded, `frozen-config.json` is gone, `--status` has no lockdown line
- [ ] `--uninstall` leaves no jobs behind: outside a lockdown, run
      `sudo /Applications/Curfew.app/Contents/MacOS/Curfew --uninstall`. Pass:
      `launchctl list | grep curfew` prints nothing, `sudo launchctl list |
      grep curfew` prints nothing, both plists are gone from
      `/Library/LaunchDaemons` and `/Library/LaunchAgents`, and the shield
      has gone
- [ ] Both shields at once: with Eye Protector's overlay up, let Curfew's
      shield come up. Pass: Curfew stays on top and focused, Eye Protector's
      overlay is covered, and there is no flicker or focus ping-pong
- [ ] Quit from the menu bar popover shows the whole challenge: click
      "Quit Eye Protector". Pass: the popover widens and the entire challenge
      string is readable, with nothing clipped at either edge; cancelling
      returns it to its normal width

### Sound

- [ ] Play Spotify or a YouTube video, let the shield come up. Pass: playback
      pauses and the output is muted; the same on the delay and cooldown
      screens
- [ ] Unmute with the volume keys on the shield. Pass: muted again within
      about 3 seconds
- [ ] Pass the challenge. Pass: volume back, nothing plays
- [ ] Mute before the shield. Pass: still muted after it
- [ ] Kill the agent during the shield
      (`pkill -f 'Curfew.app.*--agent'`) and let it come back. Pass: the
      shield and the mute stay; after the shield comes down the sound is back
- [ ] A device without a mute control (some USB or HDMI outputs). Pass: its
      volume goes to zero and comes back to where it was
- [ ] Curfew allowed in Accessibility. YouTube fullscreen in Firefox, let the
      shield come up. Pass: the video is paused within about 5 seconds (not
      only muted) and stays paused while the shield is up
- [ ] The same with Spotify. Pass: paused within about 5 seconds, not
      started again
- [ ] Nothing playing, Spotify paused, let the shield come up. Pass: nothing
      starts playing
- [ ] Remove Curfew from Accessibility, play a video, let the shield come up.
      Pass: only muted, the prompt or log line shows once, no key is pressed

### Journal

Set `journalDirectory` to a scratch folder, never to real notes.

- [ ] No journal button without the setting: remove `journalDirectory`. Pass:
      the shield shows no "Journal" button
- [ ] Journal opens on the main display only: with two displays, the button
      is on the main one and the other shows the plain shield
- [ ] Typing works in the journal: open it, click "New entry", type in the
      name and the text. Pass: every key lands, the name field has the
      cursor at the end of the default name
- [ ] Opening an entry does not write it: note the modification time of an
      existing entry, open it and close the journal. Pass: time unchanged
- [ ] Edits are saved: type, wait two seconds. Pass: the file holds the text.
      Type and click Close at once; pass: the file holds it too
- [ ] The shield coming down saves: type, then pass the challenge. Pass: the
      last text is in the file
- [ ] Rename works: change the name and press Enter, or click elsewhere.
      Pass: the file is renamed; a taken name gets ` 2`; an empty name or one
      with `/` shows an orange note and the old name returns
- [ ] The 1 Hz poll leaves the journal alone: type for ten seconds. Pass: no
      focus loss, no cursor jump, no lost text, the list does not reset
- [ ] Closing the journal gives the challenge back: type half the challenge,
      open the journal, close it. Pass: the typed part is still there and the
      challenge field takes keys at once

### Upgrade while running

- [ ] Replace the app while installed: note the daemon and agent pids
      (`pgrep -fl 'Curfew.app.*(--daemon|--agent)'`), then
      the three-step swap from "Upgrading" in `docs/curfew.md` (copy to `.new`, `rm -rf`, `mv`).
      Pass: within about 15 seconds both pids change, the shield still works
      (challenge appears at night, `--status` answers) and
      `/Library/Application Support/Curfew/events.log` has
      `binary changed, restarting`
- [ ] A running unlock delay starts over after the restart: pass a challenge,
      replace the app during the countdown. Pass: the shield stays up with a
      fresh challenge

### No sleep during countdown

- [ ] During an unlock delay or a cooldown run `pmset -g assertions`.
      Pass: it lists "Curfew countdown" (PreventUserIdleDisplaySleep) and the
      display stays on past the idle timeout. After the countdown ends the
      line is gone

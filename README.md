# Paper Plane

Write a note, fold it and throw it onto a friend's screen.

![A short note ready to fold, and the folded paper plane](docs/guide/paper-plane.png)

[The plan](docs/PLAN.md) covers what comes next.

## Install

Each of you needs a Mac with macOS 14 or later, Apple silicon or Intel. The [install guide](docs/INSTALL.md) covers opening the app, pairing, updates and removal. It is also inside the zip as `Install Guide.html`.

To make the zip for a friend, use Swift 6 and the address of the online relay.

```sh
PAPER_RELAY_URL=https://relay.example.com:8443 ./build-app.sh
```

This makes `dist/Paper-Plane-1.0.1.zip`. Both of you install that same zip. Without an address you get `dist/Paper-Plane-1.0.1-practice.zip`, which works on one Mac only. Do not send that one.

### Limits

- Notes travel through a small relay on Cloudflare’s free plan. It has room for about two pairs of friends, so share the zip privately. Anyone with the zip has the relay address.
- Apple has not signed or checked the app, so macOS blocks it the first time. The guide shows how to open it.
- Both people need the app, and it must be open to catch a plane.
- Sent means the relay accepted the note. It does not mean your friend read it.
- The app does not update itself or open at login.

Apple signing is optional for now. It would remove the first-time block and costs [99 USD a year](https://developer.apple.com/programs/whats-included/). It needs a Developer ID certificate and a check by Apple for each version.

## Two copies on one Mac

With Node 22.19.0 or newer (tested on 24.22.3 and 26.13.1), Swift 6 and macOS 14 or later, run `./trial start` at the repository root. This builds the app and starts a temporary relay on 127.0.0.1 with two copies named Ash and Sky. Leave this command running.

1. In Ash choose Make invite, then Copy invite. Choose Paste invite in Sky.
2. Compare all eight groups and approve in both windows.
3. Fold a note and flick it right. Click the white plane on the other side to read it. Done dismisses it.

Waiting means a note is queued or the app is retrying. Sent means the relay accepted the note. A friend can be offline without the sender knowing. Run `./trial stop` in a second terminal at the repository root or press Control-C in the first one. Stopping removes the trial stores. The trial uses disposable keys in memory. Use sample notes only.

Run `./trial check` to exercise the same startup and stop command with hidden windows. After installing the relay dependencies, run `(cd relay && node desktop.mjs)` for the Swift suite including a hidden two-desktop exchange. See the [screen review](docs/friends/README.md).

## Quiet time and removing a friend

From the menu bar plane, choose Quiet Time for an hour, until 8 AM tomorrow in your local time, or until you turn it off. You can still send. The Mac saves incoming notes encrypted and acknowledges them as usual, so the sender sees no change. The setting survives restarts with the same store. Stopping the disposable trial clears it.

Notes expire seven days after sending, even during quiet time. When quiet time ends, open and dismiss each plane to see the next. At most three land per minute.

Choose Remove Friend and confirm once. This Mac blocks the friend, clears waiting notes and erases the friendship keys. Your draft stays in memory. Offline, the other Mac can still queue notes until the relay receives the removal. You can add another friend right away. The Mac keeps the signed removal separately and retries for up to seven days, even after a rejection or restart. If the relay never confirms, remote deletion remains unverified and the local block stays in place. Reconnecting requires a fresh invite.

See the [before and after pictures](docs/quiet-time/README.md).

## When delivery pauses

- **Clock was ahead.** A note dated more than two minutes ahead waits until its time is close enough. Other notes go out in order.
- **Connection paused.** After two consecutive rejected fetches the Mac keeps your queue and stops sending. You can still open saved notes. Paper Plane checks again about once a minute and resumes on a successful fetch. A pause alone cannot tell you whether a friend removed you. Choose Close to keep your notes and let the app retry. Reset asks once before deleting saved and waiting notes and ending the friendship. Return chooses Close or Cancel. If the connection recovers, the question closes automatically.
- **No response.** One connection failure ends that sync attempt. A busy or rejected send still lets the app check for incoming notes.
- **Can’t open your notes.** An empty interrupted setup finishes automatically. If the database is damaged or no longer matches the Keychain, choose Not now to leave the data alone. Start over clears local notes and the connection, then queues a signed removal if the old keys are available. If this Mac can’t close the old connection, ask your old friend to remove you before adding a friend. A locked Keychain alone never triggers Start over.

See the [recovery and retry screens](docs/recovery/README.md).

## One-copy practice

On macOS 14 or newer with a Swift 6 toolchain, run this from the repository root.

```sh
./build-app.sh --run
```

This builds and opens an ad hoc signed `dist/Paper Plane.app`. Nothing is installed. Omit `--run` to build only. To change the icon, edit `scripts/icon/main.swift` and run `scripts/make-icon.sh`. It redraws every size. Run `swift test` for the tests.

Write up to 120 characters. The type shrinks for longer notes. If even the smallest type cannot fit all the lines, line breaks become spaces.

Click Fold, then flick the plane right. A gentle throw drops for another try. A fast one loops. A click throws at normal speed. Click the landed plane to read the note, then Edit to change it.

Use the plane in the menu bar or these shortcuts while Paper Plane is active.

- ⌘Return folds, throws, opens or edits.
- ⌘W closes the note and keeps the draft.
- ⌘B brings the note back.
- ⌘N starts a blank note. Use ⌘B while it is empty to restore the previous draft.
- ⌘Q quits and clears notes from memory.

Reduce Motion skips the animation. Practice notes stay on this Mac in memory. Pairing outside the trial needs a zip built with a relay address.

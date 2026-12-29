# Paper Plane

Write a note, fold it and throw it across your Mac. [The plan](docs/PLAN.md) covers future sharing.

## Two copies on one Mac

With Node 22.19.0 or newer (tested on 24.22.3 and 26.13.1), Swift 6 and macOS 14 or later, run `./trial start` at the repository root. This builds the app and starts a temporary relay on 127.0.0.1 with two copies named Ash and Sky. Leave this command running.

1. In Ash choose Make invite, then Copy invite. Choose Paste invite in Sky.
2. Compare all eight groups and approve in both windows.
3. Fold a note and flick it right. Click the white plane on the other side to read it. Done dismisses it.

Waiting means the local copy is retrying. Sent means the relay accepted the note. A friend can be offline without the sender knowing. Run `./trial stop` in a second terminal at the repository root or press Control-C in the first one. Stopping removes the trial stores. The trial uses disposable keys in memory. Use sample notes only.

Run `./trial check` to exercise the same startup and stop command with hidden windows. After installing the relay dependencies, run `(cd relay && node desktop.mjs)` for the Swift suite including a hidden two-desktop exchange. See the [screen review](docs/friends/README.md).

## Quiet time and removing a friend

From the menu bar plane, choose Quiet Time for an hour, until 8 AM tomorrow in your local time, or until you turn it off. You can still send. The Mac saves incoming notes encrypted and acknowledges them as usual, so the sender sees no change. The setting survives restarts with the same store. Stopping the disposable trial clears it.

Notes expire seven days after sending, even during quiet time. When quiet time ends, open and dismiss each plane to see the next. At most three land per minute.

Choose Remove Friend and confirm once. This Mac blocks the friend, clears waiting notes and erases the friendship keys. Your draft stays in memory. Offline, the other Mac can still queue notes until the relay receives the removal. Paper Plane automatically retries for up to seven days. If it never connects, remote deletion is unconfirmed and the local block remains. Reconnecting requires a fresh invite.

See the [before and after pictures](docs/quiet-time/README.md).

## One-copy practice

On macOS 14 or newer with a Swift 6 toolchain, run this from the repository root.

```sh
./build-app.sh --run
```

This builds and opens an ad hoc signed `.build/Paper Plane.app`. Nothing is installed. Omit `--run` to build only. Run `swift test` for the tests.

Write up to 120 characters. The type shrinks for longer notes. If even the smallest type cannot fit all the lines, line breaks become spaces.

Click Fold, then flick the plane right. A gentle throw drops for another try. A fast one loops. A click throws at normal speed. Click the landed plane to read the note, then Edit to change it.

Use the plane in the menu bar or these shortcuts while Paper Plane is active.

- ⌘Return folds, throws, opens or edits.
- ⌘W closes the note and keeps the draft.
- ⌘B brings the note back.
- ⌘N starts a blank note. Use ⌘B while it is empty to restore the previous draft.
- ⌘Q quits and clears notes from memory.

Reduce Motion skips the animation. Practice notes stay on this Mac in memory. Pairing outside the trial requires a signed build with Keychain access and a running local relay.

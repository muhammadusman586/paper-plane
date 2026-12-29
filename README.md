# Paper Plane

Write a note, fold it and throw it across your Mac. [The plan](docs/PLAN.md) covers future sharing.

## Try it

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

Reduce Motion skips the animation. Notes stay on this Mac, in memory only.

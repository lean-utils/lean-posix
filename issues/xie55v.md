lean-posix: tests that can hang, fail falsely or pass without proving their claim

Requires: none

Found in the audit of 2026-11-28 (round 20261128-164615-371e: sol, fable; not yet checked line by line, so check each first; wd54aa changes `Tests/Main.lean`).
- `kq`: an exit event delivered before the output's readability is consumed, and the test then waits for a second one (sol).
- `signals`: asserts the order of two signals, which `nextSignal` does not promise (sol).
- `term-signal`, `term-motion-signal`: the main thread can print "survived" and exit before the handler runs (fable); block on an event only the signal ends.
- `onPty` blocks for ever when the child wrote nothing (fable).
- `pty` raw mode shows nothing about echo (sol); "winSize is positive" cannot fail (fable).
- `kqView`'s early-event check passes after the whole deadline (sol).
- No case shows `dupPrivate`'s copy is close-on-exec; closed-descriptor cases assume the number is not reused; the `spawnCwd` permission case fails as root (fable).
- `Diag/SpawnStress.lean` can report success with no stress calls made (sol).
Check: `lake test`.

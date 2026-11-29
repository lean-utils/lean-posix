# 0016: an `ExitWatch` hides its descriptor and constructor

Date: 2026-11-29 (item 3mtykk)

## Context

`0009-exit-watch-taken.md` kept `ExitWatch`'s public parts. A value built by hand
with a real descriptor had no state, so a second `wait` closed whatever had taken
the number since; a caller could close the public `kq` and then call `wait` or
`forget`, or close it during a wait; an exit read or a pid changed through `kq`
left a `wait` blocked or ended it early.

## Decision

The owner's (2026-11-29, round 20261129-022712-14ad), superseding 0009's choice
of public parts: the constructor, the descriptor and the state are private, with
`close`, a first-exit operation (`waitAny`) and a stand-in constructor for tests.
`close` does not close under a blocked wait. Not chosen: keeping the public parts
documented.

The item asked first whether rr2 needs more than that. Read on 2026-11-29
(rr2 `eaa56d8`): it uses a watch's `kq` to close it (`Rr2/Run.lean`,
`Tests/Run.lean`), to unwatch a pid (`unwatchExit`, now `forget`) and to await
one exit (`awaitExits w.kq 1`, now `waitAny`), never beside other events. Its
hand-built values and its `{ w with .. }` (`Tests/StandIn.lean`,
`Tests/Runner.lean`) are what `standIn` gives.

Tried on 2026-11-29: rr2 (`b4d1db9`) built with `lake build` against its pin
(`c5e6426`) with this `ExitWatch` put into that copy of `Posix/Kqueue.lean` (the
pin's `kqOpen` and `unwatchExit` give no errno, adapted there) and those call
sites changed, in copies outside both repositories. Its tests were not run, and
the whole of today's lean-posix was not tried: that is rr2's item bvhiuj.

Settled in this item:

- The descriptor is only in the private state; the `kq` field is gone.
- `waitAny` takes the kqueue and closes it, as `wait` does, and does not say which
  pid exited: rr2 closes after one exit and lists the processes anew. A watch that
  stayed open would have to learn which exit it consumed.
- `close` takes the kqueue only when no call has it. Beside a blocked wait it
  returns at once and does nothing: it cannot end that wait.
- A stand-in is a watch already taken, so it needs no state of its own: its waits
  give EBADF (9). `watching`, `gone` and `failed` are the caller's.
- `Tests/MustFail/ExitWatchHidden.lean` must fail to compile, line by line;
  `lake test` checks it.

## Consequences

Consumers that used `kq` or built the structure change (rr2: its item bvhiuj).
Nothing can wait on a watch together with other events; that needs `kqOpen` and
`watchExit`. The hiding is Lean's `private`: `ExitWatch.casesOn` and tools that
open private names still reach the parts, on purpose only. Code that closes a
descriptor number it does not own can still close the kqueue's.

To undo: revert the commit that added this record.

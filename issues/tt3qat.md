lean-posix: lake test has no deadline, so a broken binding hangs it instead of failing it

Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): one watchdog in Tests/Main.lean that ends the whole run as failed after a declared deadline, naming the section that was running; it only fails a run, never passes one. Not chosen: bounding each blocking wait one by one; leaving it.

Found while working through xie55v (and raised by the diff reviews, rounds 20261128-185502-9f93 and 20261128-185846-0cf7). The cases that item listed are fixed; what remains is general: most blocking waits of `Tests/Main.lean` return only when the binding under test works, so a regression stops `lake test` (the check `.rr2/check` runs on every merge candidate) without a verdict. Examples: `eventsUntil` and the direct `nextEvent` and `kqWait` calls (`kq`, `kqView`) wait for a kqueue event that may never come; `linesOf m 1` in `pty` and `kept` reads a pty's master while the parent holds the slave, so a child that dies without writing blocks it; `onPty`'s `readUntilExit` waits on `watchSession`'s kqueue, and a watch that failed to register would leave a child that writes much blocked and never ending. `Tests/term_job.c` already has a deadline that only fails a hung run; `Tests/Main.lean` has one only in `outlive`.

Check: `lake test`.

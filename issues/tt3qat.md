lean-posix: lake test has no deadline, so a broken binding hangs it instead of failing it

Question: should `lake test` fail by itself when a blocking wait never returns?
Options: one watchdog in Tests/Main.lean that ends the whole run as failed after a declared deadline, naming the section that was running | bound each blocking wait of the tests one by one | leave it, a hang being seen as a quiet run and ended by whoever runs it

Found while working through xie55v (and raised by the diff reviews, rounds 20261128-185502-9f93 and 20261128-185846-0cf7). The cases that item listed are fixed; what remains is general: most blocking waits of `Tests/Main.lean` return only when the binding under test works, so a regression stops `lake test` (the check `.rr2/check` runs on every merge candidate) without a verdict. Examples: `eventsUntil` and the direct `nextEvent` and `kqWait` calls (`kq`, `kqView`) wait for a kqueue event that may never come; `linesOf m 1` in `pty` and `kept` reads a pty's master while the parent holds the slave, so a child that dies without writing blocks it; `onPty`'s `readUntilExit` waits on `watchSession`'s kqueue, and a watch that failed to register would leave a child that writes much blocked and never ending. `Tests/term_job.c` already has a deadline that only fails a hung run; `Tests/Main.lean` has one only in `outlive`.

Check: `lake test`.

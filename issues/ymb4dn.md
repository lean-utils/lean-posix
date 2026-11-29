lean-posix: contracts that no test reaches

Full code audit of 2026-11-29 at commit 666245b (consult rounds 20261129-013607-b62b and its sibling area rounds; sol, hydrogen, fable, argon). Each finding below was checked against the code by a separate agent; check it again on the current head first. Probe programs named below were temporary and are not in the repository.

### B12 CONFIRMED, low (test gap): `alarm` is only called as `alarm 0`
- Where: `Tests/Main.lean:1532`.
- Scenario: an empty `lean_posix_alarm` passes `lake test`.
- Fix/test: child catches 14 on a kqueue, `alarm 1`, `nextSignal` gives 14 (a real external deadline; mark it for the delay check).
- Models: hydrogen-R R5.

### B13 CONFIRMED, low (test gap): `TermRead.ended` is never produced
- Where: `Tests/Main.lean` (`sayRead`, `term-read-other`, term jobs), `Posix/Term.lean:299`.
- Scenario: no expected output contains "ended"; mapping an empty read to `.nothing` would pass.
- Fix/test: on a pty, hang up the terminal (close the master, or VEOF in canonical mode) and expect `.ended`.
- Models: hydrogen-R R6.

### B14 CONFIRMED, low (test gap): the grow-and-retry loop of `all_pids` is untested
- Where: `c/process.c:119-138`; `Tests/exec_signal.c:341` only injects "listed-twice".
- Fix/test: interpose the listing to fill the buffer once (second call, larger) and always (`.errno 35`). Do it with B1.
- Models: fable F9.

### B15 CONFIRMED, low (test gap): EINTR retries and `nextSignal` errors untested
- Where: `c/fd.c:69`, `c/kqueue.c:196-215`, `c/spawn.c` waits, `c/lock.c` `lock`; `c/kqueue.c:165-171`.
- Scenario: only `lockDir` is interrupted with a no-restart signal. Removing the loop in `read`, `kqWaitUntil`, `waitOutcome` or blocking `lockFile` is not shown to fail a test; `nextSignal` is only tried on success. `nextEvent`'s part is already 7rddq3.
- Fix/test: per call, `noRestart` + `signalThread` after a positive "blocked" event; `nextSignal` on a closed kqueue and on a non-signal event.
- Models: hydrogen-R R8(b).

### B16 CONFIRMED as facts, nit: claims that no test pins
- Where: `Posix/Kqueue.lean` (`catchSignals`, SIGCHLD), `Posix/Process.lean` (`processIdentity`, setuid EPERM), `docs/decisions/0007` (ENOSYS).
- Scenario: each is openly marked "not in lake test" / "not measured" / "not verified", so nothing is misstated. Only the SIGCHLD one is cheaply testable.
- Fix/test: `catchSignals` SIGCHLD then `Child.wait` for children started before and after.
- Models: hydrogen-P H3.

Check: `lake test`.

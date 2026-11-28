lean-posix: no test that a signal leaves nextEvent's wait running

`nextEvent`'s doc comment (`Posix/Kqueue.lean`) says a signal that interrupts the wait does not end it; the loop is `next` in `c/kqueue.c` (`while (n < 0 && errno == EINTR)`). `Tests/Main.lean` has no check of `nextEvent` that delivers a signal during the wait, so a change that drops the loop would give `.error 4` with `lake test` still passing (read of the tests at 97e12f1; found in diff review round 20261129-003044-8920, fable).

Check: a handled signal without SA_RESTART delivered to the thread blocked in `nextEvent`, forced by a positive event rather than a delay, then a write to the watched directory gives `.ok 3`; the test fails with the loop removed.

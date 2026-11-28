lean-posix: the watchdog of `lake test` cannot end a run that is stopped

Question: should a stopped `lake test` run (SIGSTOP, SIGTSTP, SIGTTIN, SIGTTOU) also end as failed?
Options: add a supervising process that runs the suite as its child and ends it at the deadline | leave a stopped run to the caller, as documented

Found by the diff review of tt3qat (round 20261129-002301-f91a, sol and fable). The watchdog is a thread of the `tests` process (`Tests/support.c`), and a stop freezes every thread of a process, so a regression that stops the runner itself (a signal sent to the wrong pid or group, a terminal access from a background group) still stops `lake test` without a verdict. No such regression has been seen. A supervisor outside the stopped process could end it; it must not signal the process group it shares with lake. The module doc of `Tests/Main.lean` states the limit.

Check: `lake test`; a mode in which the supervised run stops itself ends as failed.

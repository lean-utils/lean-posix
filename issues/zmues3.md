lean-posix: a hung child of `lake test` outlives the watchdog and can keep the run's output open

Question: should the watchdog of `lake test` send SIGKILL to the run's direct children before it ends the run?
Options: kill the direct children listed by proc_listchildpids | run the suite in a child of a supervising process that contains and ends its descendants | leave the children alive

Found by the diff review of tt3qat (round 20261129-002301-f91a). The watchdog (`lean_posix_test_watchdog_start`, `Tests/support.c`) ends only the `tests` process. A child that is hung and inherited the run's stdout or stderr (for example `childFds` and `keptFds` in `Tests/Main.lean`, which spawn with stderr inherited) stays alive, and a reader of `lake test`'s output through a pipe then waits for end of file although the run ended with 255. Children that wait on a pipe or a pty of the parent end by themselves (EOF, EPIPE, SIGHUP); one that waits for a signal does not. Read from the code, not reproduced; the one trip tried (deadline 2 s, in section setuidMember) left no test process.

Killing direct children: hydrogen and fable recommend it. Its limits: grandchildren survive, and a child reaped between the listing and the kill leaves a pid that could in principle name another process. sol advises against it for those two reasons and prefers containment at launch. Never signal the process group: lake and the caller share it.

Check: `lake test`; extend `tests watchdog` with a child that inherits stderr and never ends, which `watchdogEnds` then reads to end of file.

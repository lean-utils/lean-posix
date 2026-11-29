lean-posix: a hung child of `lake test` outlives the watchdog and can keep the run's output open

Question: should the watchdog of `lake test` send SIGKILL to the run's direct children before it ends the run?
Options: kill the direct children listed by proc_listchildpids | run the suite in a child of a supervising process that contains and ends its descendants | leave the children alive

Found by the diff review of tt3qat (round 20261129-002301-f91a). The watchdog (`lean_posix_test_watchdog_start`, `Tests/support.c`) ends only the `tests` process. A child that is hung and inherited the run's stdout or stderr (for example `childFds` and `keptFds` in `Tests/Main.lean`, which spawn with stderr inherited) stays alive, and a reader of `lake test`'s output through a pipe then waits for end of file although the run ended with 255. Children that wait on a pipe or a pty of the parent end by themselves (EOF, EPIPE, SIGHUP); one that waits for a signal does not. Read from the code, not reproduced; the one trip tried (deadline 2 s, in section setuidMember) left no test process.

Killing direct children: hydrogen and fable recommend it. Its limits: grandchildren survive, and a child reaped between the listing and the kill leaves a pid that could in principle name another process. sol advises against it for those two reasons and prefers containment at launch. Never signal the process group: lake and the caller share it.

Check: `lake test`; extend `tests watchdog` with a child that inherits stderr and never ends, which `watchdogEnds` then reads to end of file.

Queue review of 2026-11-29 (round 20261129-013607-b62b, sol, hydrogen, fable), with item 5ozpjw merged here (a stopped run must also end with a verdict): one supervisor outside the suite that relays its output and learns of a stop from `waitpid`; no signal to a list of pids and none to Lake's process group. Item 5ozpjw's text: `git log --diff-filter=D -p -- issues/5ozpjw.md`.

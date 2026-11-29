lean-posix: `enter` and `reenter` do not report a write of the screen that failed

Question: should `termCtl` report a write of the screen that fails from `enter` and `reenter`?
Options: keep it unreported and close this | report it in the results of `enter` and `reenter` | stale: drop or merge it, settled by a listed commit

Written by a run based on ffeeee40a4df, before queue commits on main (item linfms): its claims may already be false, so rely on none of them until this is decided, and name the commit that settled it when the decision is to merge or drop it, after the queue commits listed here:
- d4ca63b37a48 issues: add wiv7kl lean-posix: a failed pid listing reads as an empty session, so killSession reports success with members alive
- 21c8b60c2f96 issues: add u3tzui lean-posix: readAt and readFileAt block for ever on a FIFO without a writer
- ed6a0ae86f13 issues: add bohdj3 lean-posix: reads and writes of 2 GiB or more fail or do nothing
- 0dd2962ca5a4 issues: add nqhcol lean-posix: the mouse modes: reenter leaves the old reports on, and .buttons reports no drags
- 7745edd5f9e2 issues: add fm6pjj lean-posix: waits accept pid 0, consume more exits than asked, and read a stop as an exit
- 92e1267d1c3f issues: add bntbig lean-posix: spawn edge cases: low descriptors, PATH errors, large descriptor numbers, helper writes and environment
- 88653d999d7d issues: add xsglrt lean-posix: spawnLock is held while the helper is awaited, so one stalled spawn blocks every spawn and pipe
- c6eaa874ad00 issues: add nvd5tf lean-posix: strerror races on unknown numbers, and catchSignals accepts fault signals
- d1d9ec525c34 issues: add 4bzo6s lean-posix: docs claim more than the code does (terminal restore on exit, a failed ctty spawn, the setsid stage, exec after defaultPipe)
- dc163d698976 issues: add umtuc6 lean-posix: delete dead code and needless work the audit found
- 921777ff8bb0 issues: add ymb4dn lean-posix: contracts that no test reaches
- 25222c5fd732 issues: add uyrzdg lean-posix: decide the low or unproven audit findings: fix, state or dismiss
- afd90fd44987 issues: finish ke4lq5 lean-posix: publishing main must count rr2's nextEvent callers among the adaptations
- e30c4693a120 issues: finish 5ozpjw lean-posix: the watchdog of `lake test` cannot end a run that is stopped

Left open by item dszbfy, whose decision (round 20261129-000501-655d) was only to finish short and interrupted (EINTR) writes. Reporting changes the public contract of `termCtl` (0, 1 or an errno as `Posix/Term.lean` states), so every consumer's reading of those results is touched.

At d4369ed, `write_screen` (`c/term.c:218`) returns on any other failure and drops the rest of that sequence; `enter_screen` and `reenter_screen` then return 0. The scenario `short-writes` (`Tests/term_job.c`) makes a write of the second `reenter` fail with EIO and expects the result 0; `lake test` exited 0 at d4369ed. A non-blocking stdout that gives EAGAIN is dropped the same way (read from the code, not run).

lean-posix: `leave` does not finish a short or interrupted write of what leaves the screen

Decided by coordinator 2026-11-29 (round 20261129-023408-5a2c): finish it in `termCtl .leave` and the constructor's repair, one write in the signal handler. Not chosen: a finishing loop in the signal handler, which could keep the process from ending; one write everywhere.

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

Seen in item dszbfy, which covers `enter` and `reenter` only. At d4369ed, `c/term.c:103` (`leave`) and `c/term.c:347` (`repair`) cast one `write` of `leave_seq` to void, so a short or interrupted one can leave the alternate screen, the hidden cursor or mouse reports on. Read from the code; not reproduced by a run. `leave` is also the handler's: a loop there can keep a process that is ending from ending while the terminal takes no bytes or a signal keeps interrupting it (`docs/decisions/0012-restore-before-write.md` puts the mode back before that write).

Do (the same round): finish the writes with a loop that works while the screen still counts as entered or not yet (`repair` runs before it does), stops under the rule of item svv533 in the background, and keeps item hvhja4's rule that a `.leave` whose restore fails writes nothing. The handler keeps one `write`. Test: a short write and then EINTR in `.leave`, with the whole sequence expected and the test failing against the code before.

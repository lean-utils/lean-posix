lean-posix: `leave` does not finish a short or interrupted write of what leaves the screen

Decided by coordinator 2026-11-29 (round 20261129-023859-f0fa), delegated by the owner the same day ("decide, do not lower quality, ask the models"): finish the writes everywhere, `termCtl .leave`, the constructor's `repair` and the signal handler, the handler's loop being bounded. This replaces the choice of round 20261129-023408-5a2c, which left the handler one `write`. Not chosen: one `write` in the handler; waiting with `select` for a non-blocking stdout (a new unbounded wait in the handler).

Do: one `write` loop that advances only by a positive count and stops on 0 or any error but EINTR.
- `.leave` and `repair`: works while the screen still counts as entered, or before it does (`repair`); after EINTR stops under the rule of item svv533 in the background; keeps item hvhja4's rule that a `.leave` whose restore fails writes nothing.
- The handler: around the write, block every signal that is not one of `ending` (SIGTTOU is blocked already), so that no handler of the program's interrupts it; leave the `ending` ones deliverable; retry EINTR at most 8 times in all, so that the process still ends. `sig` stays raisable.
- Doc comments: what stays uncovered (EAGAIN of a non-blocking stdout, EPIPE or EIO, more than 8 interruptions, a resend that ends the process during the write, the accepted block on a terminal that takes no output).

Tests (`Tests/term_job.c` and the interposer): in the handler and in `.leave`, a write that emits a prefix, then EINTR, then the rest: the whole sequence is expected, and the process still dies of the signal; endless EINTR in the handler: the process still dies. Each fails against the code before.

Seen in item dszbfy, which covers `enter` and `reenter` only. At d4369ed, `c/term.c:103` (`leave`) and `c/term.c:347` (`repair`) cast one `write` of `leave_seq` to void, so a short or interrupted one can leave the alternate screen, the hidden cursor or mouse reports on. Read from the code; not reproduced by a run. `leave` is also the handler's: a loop there can keep a process that is ending from ending while the terminal takes no bytes or a signal keeps interrupting it (`docs/decisions/0012-restore-before-write.md` puts the mode back before that write).

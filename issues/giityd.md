lean-posix: a signal repeated without pause overflows the handler's alternate stack, ending the process by SIGILL

Question: should the handled signal be kept from running `handler` on top of itself on one thread?
Options: block it on its thread until the handler has set its default after the restore | keep the limit and record it in DECISIONS.md

Found in item oobgwq, which dropped SA_RESETHAND as decided; the limit is stated in `Posix/Term.lean` (installHandlers) and `docs/decisions/0022-handler-resets-after-restore.md`. `handler` (`c/term.c`) has SA_NODEFER, so each delivery before the default is set nests another run on the same alternate stack; `ensure_altstack` allocates it with `malloc`, no guard page, so an overflow may also write over other memory (read from the code; Lean's own alternate stacks were not checked). A fault that recurs in the handler overflows it the same way.

Measured on macOS 27 arm64, 2026-11-29, by an uncommitted diagnostic loop in `Tests/term_job.c` (a job in the full screen, `kill(job, SIGTERM)` without pause until it ended, 100 runs of each): before oobgwq 12 ended by SIGTERM with the mode back and 88 by SIGTERM raw; after it 63 by SIGTERM with the mode back, 28 by SIGILL with the mode back, 9 by SIGILL raw.

Blocking (no SA_NODEFER, unblock after `signal(sig, SIG_DFL)`, both in `leave` and before `raise` in `handler`) is not tried. From consult round 20261129-121734-cab0 (sol, hydrogen, fable), to be checked by the work: it bounds same-signal nesting on a thread, not other threads or other signals; unblocking before the write lets a pending resend end the process before the screen is left, so `signal-in-restore` would fail as written, and unblocking after the write loses "a resend ends a blocked write" on that thread; a fault of the blocked signal inside the handler has unknown behaviour on macOS. It changes the mechanism the owner decided for oobgwq (round 20261129-021553-b066).

Check: `lake test`, and the diagnostic loop again.

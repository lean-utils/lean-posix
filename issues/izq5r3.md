lean-posix: execResume with successorTakes passes on another process's hand-over, and the next build starts with its signals blocked

Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): treat another process's hand-over as no hand-over that takes: pass it on, block nothing. Not chosen: the next build's constructor unblocking for a foreign pid; doc comments only.

Found by sol and fable in consult round 20261128-182457-29dd (item d2vdz6); the same before that item.
A child that inherited LEAN_POSIX_TERMIOS holds it (`c/term.c`, `take_at_start`, foreign-pid branch). If it calls `execResume path true` without `takeHanded`, `lean_posix_exec_resume` blocks the ending signals and passes the wire unchanged; the next build's constructor sees a foreign pid and returns before `unblock_held`, so it cannot be ended by SIGTERM and the other blocked signals unless something unblocks them. Checked by reading those two functions, not run. Related: vemygf (whether takeHanded refuses a foreign pid).
Check: `lake test`, events only.

lean-posix: a second signal during the handler's cleanup can end the process before the terminal's modes are restored

Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): restore the terminal's modes first, then write, after a reproducing test; do not change the SIGPIPE disposition. Not chosen: ignoring SIGPIPE around the write, a process-wide change the reorder makes unnecessary; keeping the order.

Found by sol (round 20261128-170609-8add), from reading `c/term.c`; predates item
3pbobp; not reproduced. `handler` has SA_RESETHAND and SA_NODEFER, and `leave`
writes before `tcsetattr`: the same signal sent again during the write takes the
default action and kills the process with the terminal raw. With stdout a broken
pipe the write raises SIGPIPE: the nested handler writes again, and the second
SIGPIPE, now at its default, kills before `tcsetattr`. `TermOp`'s doc comment
says a signal arriving during the restore restores again first, which holds only
for a different signal. Related: a6a5uz (a write that blocks), eqihuw. The
constructor's `repair` sets the modes first already; its foreground check and its
`tcsetattr` are not one step, as the handler's are not.

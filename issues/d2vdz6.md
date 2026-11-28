lean-posix: the theoretical limits the audit found: state them, fix them or leave them

Question: What should happen to the theoretical limits the audit of 2026-11-28 found, each of which only the owner can accept?
Options: fix those that have a fix and state the rest in doc comments | state all in doc comments | leave them as they are

Rounds 20261128-162911-2f59 and 20261128-165203-476c (sol, fable). None was reproduced.
- With SIGCHLD ignored, children are reaped by the kernel, so `kill_and_reap` and callers can signal a reused pid.
- `processStart` as an identity assumes the clock is not set back.
- `killSession` and `sessionMembers` do not say that a dead session's id can be taken again.
- A `setenv` in another thread (`termCtl .handOver`) during a spawn can invalidate the environment strings the spawn borrows.
- `drainNow` can block when another reader empties the pipe after FIONREAD.

lean-posix: state or fix what the pid, session and spawn contracts do not keep

Found in the audit of 2026-11-28 (round 20261128-162911-2f59; each point names who raised it).
- `trySpawn` with `ctty` or `record` reads an end of the result pipe after the greeting as a successful exec: a helper killed between the greeting and the exec comes back as `.ok pid`, against "the exec has succeeded by then" (sol, fable).
- A record line proves publication, not a successful exec, and may be whole though its `fsync` failed (sol).
- `killSession` and `sessionMembers` do not say that a dead session's id can be taken again, so a stored id can name a later session (caller).
- `killSession` keys `refused` by pid: a later member that reuses a refused pid is skipped and missing from `left` (sol, caller; theoretical).
- `kill_round` would wait for ever if one listing held a pid twice: one watch, two awaited entries (caller; theoretical, not shown to happen). Dropping duplicates removes it.
- With SIGCHLD ignored, children are reaped by the kernel, so `kill_and_reap` and any caller can signal a reused pid (caller; theoretical reuse).
- `processStart` as an identity assumes the clock is not set back (sol, fable; theoretical).
- `openPty`'s doc says `spawn ... s s s` works for a slave that is 0, 1 or 2; `trySpawn` throws for those (sol; checked by reading).
Check: `lake build`, `lake test`.

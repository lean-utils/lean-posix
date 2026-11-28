lean-posix: environment writes beside a spawn's read, a drain that a second reader blocks, and the stated SIGCHLD limit

Decided by coordinator 2026-11-28 (round 20261128-180119-4669): fix identity, environment, the drain loop and the leader check for sessions, state the rest. Not chosen: fix identity and environment only; doc comments only; leave as is.

Requires: none

This item holds limits 2, 5 and 3 of that decision; limits 1 and 4 are an item of their own, after u7ijrz. Decided at the user's request for an audit with models and checking code; sol and fable agree on these three.
REPRODUCED 2026-11-28 in C (macOS 27, mirroring c/spawn.c and c/fd.c): reading `environ` as `lean_posix_spawn` does (count, then index) beside setenv/unsetenv crashed 20 of 20 processes; the drain loop blocked when a second reader took a byte between FIONREAD and read; SIGCHLD ignored and SA_NOCLDWAIT give `waitpid` ECHILD. Not shown: that a real hand-over overlaps a spawn today, or that any caller has a second reader.
2. Environment. The hand-over wire stays in synchronized static state; `execResume` passes it in an `execve` environment of its own; the successor's constructor copies it and always unsets it; `takeHanded` reads the copy. Keep foreground deferral, the writer's pid, the signal mask restore and both version-skew directions (item 3pbobp, docs/decisions/0004). A foreign `setenv` beside `trySpawn` (its PATH read too) stays unsafe: state it.
Test, events only: after a hand-over the parent's environment is unchanged, a spawned child lacks the variable, a successor takes the terminal and its `getenv` gives nothing, a failed exec leaves the environment unchanged.
5. Drain. Replace the loop with one `read` of at most what FIONREAD saw, retried on EINTR (fable; sol's alternative, rejecting blocking descriptors, not chosen: rr2-view drains a blocking pipe after its probe exits). State that a total steal still blocks a blocking descriptor; never change shared flags. Test: a second thread writes one byte when the drain's read makes room in a full pipe; the drain returns only the earlier bytes. Check against fqhwlg that an empty result is not taken for the end.
3. SIGCHLD. State only, in the doc comments: the program must not ignore it or set SA_NOCLDWAIT and nothing else may reap its children; no precheck in `trySpawn` (it would be check-then-act).

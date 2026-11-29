lean-posix: decide the low findings of the second library audit: fix, state or dismiss

Audit asked for by the user on 2026-11-29, read at a379ede: rounds 20261129-150338-175f (descriptors, kqueue, lock, terminal: sol, hydrogen, fable) and 20261129-150338-d600 (processes, spawn, pty: sol, hydrogen; fable gave no answer within 420 s, so that part had two models). Tests and `Diag/` were not sent. Only the findings that no open item and no recorded limit already holds are listed; each was read in the source, none reproduced.

- `processStart` does not refuse a pid of 0 or above 2^31-1, as `processIdentity` and `waitUnreaped` do: `c/process.c:87-92` casts it to `int` (hydrogen).
- `repair`, in the constructor, writes `leave_seq` to a stdout that may be a file or a pipe: only stdin is checked (`c/term.c:378-388`, fable).
- `catchSignals`: a `sigaction` that fails after the watch was added leaves that signal watched and not caught (`c/kqueue.c`, fable; hard to reach once the number was checked).
- `lockFile` does not check that the path still names the file it locked, so a replaced or unlinked lock file gives two holders; item ztty7u holds this for `lockHanded` only (sol, fable).
- `exec` allocates, so it is not safe in a child of a `fork` in a threaded process; item ztty7u holds the same for `loginTty` (sol).

Check: `lake test`.

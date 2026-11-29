lean-posix: trySpawn's doc comment says an inherited SIGCHLD ignore loses children

Found during item 4xdv4g, at commit ad4d195.

`Posix/Spawn.lean:206` says the program "must not ignore SIGCHLD (an ignored one is inherited across exec too)", since a child that ended may then be gone before the caller waits. On macOS 27.2 a SIGCHLD ignore that is only inherited does not make the kernel reap: after `posix_spawn` and after `execv` from a process with SIG_IGN, `sigaction(SIGCHLD)` reported SIG_IGN without SA_NOCLDWAIT, and `waitid(P_PID, ..., WEXITED | WNOWAIT)` of an exited child returned it (CLD_EXITED, status 7). In the process that called `signal(SIGCHLD, SIG_IGN)` itself it reported SA_NOCLDWAIT and ECHILD. The test "with SIGCHLD's ignore only inherited across exec, waitUnreaped leaves the child to be waited for" (`Tests/Main.lean`) holds the exec case.

Correct that sentence, and any other comment that rests on it (search `Posix/`, `c/` and `docs/decisions/` for SIGCHLD), to what was measured; the advice not to ignore SIGCHLD may stay as advice.

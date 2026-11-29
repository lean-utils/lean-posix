lean-posix: a failed helper spawn may block while the kernel reaps the process's children

Question: how should the cleanup of a failed helper spawn avoid a wait that may not return when the process set SIGCHLD to be ignored or SA_NOCLDWAIT?
Options: kill the helper and skip the blocking `waitpid` when `sigaction` reports SA_NOCLDWAIT | keep the code and state in `trySpawn`'s doc comment that such a spawn may block until no child is left

Found during item 4xdv4g, at commit ad4d195.

`kill_and_reap` (`c/spawn.c:266`) sends SIGKILL and then calls a blocking `waitpid`; it is called on `trySpawn`'s helper failure paths (`c/spawn.c:300`, `:325`, `:375`, `:378`). In a process that set SIGCHLD to SIG_IGN or SA_NOCLDWAIT, XNU reaps a child itself and wakes a blocked wait only once the process has no child left (`bsd/kern/kern_exit.c`, `proc_exit`, `reap_child_locked`, read on apple-oss-distributions/xnu's `main`). On macOS 27.2 a C program with SIGCHLD ignored and a second child alive did not return from `waitid(P_PID, ..., WEXITED | WNOWAIT)` for a child that exited (`docs/decisions/0013-wait-unreaped-kqueue.md`). `waitpid` in `kill_and_reap` was not reproduced separately; that it sleeps the same way is read from the source. `trySpawn`'s doc comment already says the program must not set SIGCHLD so, and that a caller's wait may return only after the other children ended; it does not say that the spawn itself may block.

Check: a test that forces a helper failure with SIGCHLD ignored and a second child alive, and the chosen behaviour.

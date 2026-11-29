lean-posix: other kqueues also set close-on-exec again, clearing close-on-fork

Question: what becomes of this proposal?
Options: drop it, no behaviour depends on the call | keep it as a proposal

Item umtuc6 deleted `fcntl(posted, F_SETFD, FD_CLOEXEC)` from `c/term.c` (audit finding A16). The same call remains on other kqueues, which the audit did not list: `new_kqueue` in `c/kqueue.c`, and `wait_unreaped` and `exec_queue` in `c/spawn.c` (`exec_queue` after `above2`, whose move is by `F_DUPFD_CLOEXEC`; whether a kqueue can be duplicated that way and what flags the copy has was not checked here).

Premise, run at commit 520b6d2 on macOS 27.2: a C program calling `kqueue`, `fcntl(k, F_GETFD)`, `fcntl(k, F_SETFD, FD_CLOEXEC)`, `fcntl(k, F_GETFD)` printed `F_GETFD new=3 after F_SETFD=1`. A forked child cannot use a kqueue (EBADF, the audit's probe), so no behaviour is known to depend on the call; each has a failure branch that would go with it.

Check: `lake test`.

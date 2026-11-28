lean-posix: `keep` still fails with EBADF for an inherited 0, 1 or 2 that is close-on-fork or a kqueue

Question: should `keep` also leave out an inherited 0, 1 or 2 that macOS refuses to inherit although it is not close-on-exec?
Options: leave out one with FD_CLOFORK too and document that a kqueue with close-on-exec cleared still fails | keep the failure and say it in trySpawn's doc comment

Found in item xk4ozb (consult round 20261128-200820-f310, fable), which leaves out an inherited 0, 1 or 2 only when it is close-on-exec (`c/spawn.c`, the loop over `fds[i] != -1`). Verified on macOS 27.2 arm64 with a C program that puts the descriptor at 0 and calls `posix_spawn` with `POSIX_SPAWN_CLOEXEC_DEFAULT` and `posix_spawn_file_actions_addinherit_np(&fa, 0)`:

- a pipe end with F_SETFD 0x0 or 0x1 (FD_CLOEXEC): the spawn succeeds;
- a pipe end with F_SETFD 0x2 (FD_CLOFORK) or 0x3: "Bad file descriptor";
- a kqueue with F_SETFD 0x0, 0x1, 0x2 or 0x3: "Bad file descriptor".

A bare `kqueue()` reports F_GETFD 0x3, so it is left out as close-on-exec. Reaching the failure takes a descriptor at 0, 1 or 2 whose flags were set to close-on-fork alone, or a kqueue whose close-on-exec flag was cleared; no such use is known. The spawn fails as a failed exec with EBADF and starts nothing.

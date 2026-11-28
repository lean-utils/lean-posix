lean-posix: dupPrivate and dup2 report failure, and dupPrivate's copy is close-on-exec from the start

Requires: none

Found in the audit of 2026-11-28 (round 20261128-162911-2f59: fable, sol). `lean_posix_dup_private` (`c/fd.c`) returns 0xFFFFFFFF when `dup` fails (EMFILE), which equals `Posix.inherit`: passed to `trySpawn` as a stream, the child silently gets the parent's stream. It also calls `dup` and then `fcntl`, so a spawn in another thread in between inherits the copy, against the doc ("a copy of fd that no child inherits"). `dup2` ignores its failure. Fix: `fcntl(fd, F_DUPFD_CLOEXEC, 0)`; both return the errno (public signature change, so consumers move their pins in their own queues).
Check: `lake test`, with a failing dup under a descriptor limit.

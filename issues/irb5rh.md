lean-posix: opening a caller's path to a terminal can make it the controlling terminal

Decided by the coordinator and the models 2026-11-29 (round 20261129-141600-d7cf, on the owner's order to decide everything with the models): add O_NOCTTY to every open of a caller's path: readAt, readFileAt, appendLine, lockFile and open_events (bxe2zk merged). Not chosen: the reads only; a doc comment.

Found in item u3tzui (2026-11-29, macOS 27.2). A C probe, a forked child after `setsid()` opening a pty slave's path with `O_RDONLY | O_NONBLOCK`, then `/dev/tty`: without `O_NOCTTY` the open of `/dev/tty` succeeded (the pty had become the controlling terminal); with it, `/dev/tty` gave ENXIO (6). Printed: `noctty=0 open 4, /dev/tty 5 errno 0` and `noctty=1 open 4, /dev/tty -1 errno 6`.

The opens without the flag: `c/fd.c` `open_to_read` (`readAt`, `readFileAt`; no `O_NOCTTY` before u3tzui either) and `lean_posix_append_line`, `c/lock.c` `lean_posix_lock_file`'s open (only the first was probed, as a read-only open). So a consumer that leads a session without a controlling terminal takes one by reading a path that names a terminal (a symlink to one included), and a hang-up of that terminal would then signal it (not probed). `openNonblocking` and `termRead`'s open already pass `O_NOCTTY`.

Related, not verified on this machine: `appendLine` and `lockFile` open without `O_NONBLOCK`, and open(2) names waiting for a carrier on a dial-up line as a case where an open blocks.

Check: a test in a child that leads a session without a controlling terminal opens a pty slave through each binding, then `/dev/tty` gives ENXIO; `lake test`.

## Merged from item bxe2zk: lean-posix: openEvents and watch of a terminal can make it the controlling terminal

Was asked: should the open of `c/kqueue.c` `open_events` get `O_NOCTTY`?
Offered: add O_NOCTTY to open_events | decide it with item irb5rh for every open of a caller's path

Found in item yn3kcg (macOS 27.2, commit 4dd6f68; the open lacked the flag before that commit too). A C probe, a forked child after `setsid()` opening a pty slave's path with `O_EVTONLY | O_CLOEXEC | O_NONBLOCK`, then `/dev/tty`, printed `tty noctty=0 open 4 errno 0, /dev/tty 5 errno 0` and, with `O_NOCTTY` added, `tty noctty=1 open 4 errno 0, /dev/tty -1 errno 6`. Item irb5rh asks the same of `readAt`, `readFileAt`, `appendLine` and `lockFile` and does not name `openEvents` or `watch`.

Check: a child that leads a session without a controlling terminal opens a pty slave through each of the two bindings, then `/dev/tty` gives ENXIO; `lake test`.

lean-posix: opening a caller's path to a terminal can make it the controlling terminal

Question: should the opens of a caller's path that lack `O_NOCTTY` get it?
Options: add O_NOCTTY to readAt, readFileAt, appendLine and lockFile | add it to readAt and readFileAt only | state it in the doc comments

Found in item u3tzui (2026-11-29, macOS 27.2). A C probe, a forked child after `setsid()` opening a pty slave's path with `O_RDONLY | O_NONBLOCK`, then `/dev/tty`: without `O_NOCTTY` the open of `/dev/tty` succeeded (the pty had become the controlling terminal); with it, `/dev/tty` gave ENXIO (6). Printed: `noctty=0 open 4, /dev/tty 5 errno 0` and `noctty=1 open 4, /dev/tty -1 errno 6`.

The opens without the flag: `c/fd.c` `open_to_read` (`readAt`, `readFileAt`; no `O_NOCTTY` before u3tzui either) and `lean_posix_append_line`, `c/lock.c` `lean_posix_lock_file`'s open (only the first was probed, as a read-only open). So a consumer that leads a session without a controlling terminal takes one by reading a path that names a terminal (a symlink to one included), and a hang-up of that terminal would then signal it (not probed). `openNonblocking` and `termRead`'s open already pass `O_NOCTTY`.

Related, not verified on this machine: `appendLine` and `lockFile` open without `O_NONBLOCK`, and open(2) names waiting for a carrier on a dial-up line as a case where an open blocks.

Check: a test in a child that leads a session without a controlling terminal opens a pty slave through each binding, then `/dev/tty` gives ENXIO; `lake test`.

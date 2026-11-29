lean-posix: openEvents and watch of a terminal can make it the controlling terminal

Question: what becomes of this proposal?
Options: drop it here, merged into irb5rh | keep it as a proposal

Was asked: should the open of `c/kqueue.c` `open_events` get `O_NOCTTY`?
Offered: add O_NOCTTY to open_events | decide it with item irb5rh for every open of a caller's path

Found in item yn3kcg (macOS 27.2, commit 4dd6f68; the open lacked the flag before that commit too). A C probe, a forked child after `setsid()` opening a pty slave's path with `O_EVTONLY | O_CLOEXEC | O_NONBLOCK`, then `/dev/tty`, printed `tty noctty=0 open 4 errno 0, /dev/tty 5 errno 0` and, with `O_NOCTTY` added, `tty noctty=1 open 4 errno 0, /dev/tty -1 errno 6`. Item irb5rh asks the same of `readAt`, `readFileAt`, `appendLine` and `lockFile` and does not name `openEvents` or `watch`.

Check: a child that leads a session without a controlling terminal opens a pty slave through each of the two bindings, then `/dev/tty` gives ENXIO; `lake test`.

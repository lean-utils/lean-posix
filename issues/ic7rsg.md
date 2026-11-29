lean-posix: setNonblocking is not ordered against another F_SETFL of the same open file

Decided by user 2026-11-29: also require in the doc comment that the caller serialize it with every F_SETFL on that open file. Not chosen: keep the limit as its doc comment states it.

A limit of item 4xdv4g, at commit ad4d195. `lean_posix_set_nonblocking` (`c/fd.c`) uses `ioctl(FIONBIO)`, which sets or clears only O_NONBLOCK, in place of F_GETFL followed by F_SETFL (which would write back other flags changed in between). XNU's `FIONBIO` path (`bsd/kern/sys_generic.c`) carries a FIXME that it is not ordered against F_SETFL; read from source, not reproduced. The doc comment in `Posix/Fd.lean` says such a race may leave either value.

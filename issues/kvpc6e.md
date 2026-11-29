lean-posix: a leased regular file may fail the non-blocking open of readAt and readFileAt

Question: what becomes of this proposal?
Options: drop it here, merged into uyrzdg | keep it as a proposal

Was asked: what becomes of this proposal?
Offered: drop it here, merged into uyrzdg | keep it as a proposal

Was asked: how should the possible effect of a file lease on `readAt` and `readFileAt` be handled?
Offered: establish what the open gives with a process that may take a lease, then decide | open a regular file again without O_NONBLOCK after EAGAIN | state in the doc comments that a leased file may give EAGAIN

Item u3tzui added `O_NONBLOCK` to both opens (`c/fd.c` `open_to_read`), as its text asked. Diff review round 20261129-080607-315f (fable) raised that an open which has to break a file lease (`fcntl` `F_SETLEASE`) may return EWOULDBLOCK under `O_NONBLOCK` where it waited before; `readAt` would then give no bytes for a regular file, and `readFileAt` `.error 35`. This is NOT established.

Checked on macOS 27.2: the SDK's `sys/fcntl.h` defines `F_SETLEASE` (106); a C probe as an ordinary user got EPERM (errno 1) for a read and a write lease on its own file, opened read-only and read-write, so the conflict could not be produced. No text about leases was found in `man 2 fcntl` or `man 2 open`. In XNU's published sources (main), the parts of `vfs_vnops.c`'s `vn_open_auth` read verbatim show no lease break; the function that breaks a lease was not found in the parts read.

Check: the evidence for what such an open gives, then a test of the chosen behaviour where it can be produced; `lake test`.

lean-posix: acceptUnix gives EINVAL and drops a connection whose peer closed before the accept

Raised by agentdeck2's queue item xbbgia (2026-12-11), checked against lean-posix2 6676b50e68a42f46210cc211f4c52ed9a2a973f1, the commit agentdeck2 pins.

`c/socket.c`, `lean_posix_accept_unix`: after `accept` it runs `if (no_sigpipe(fd) != 0 || nonblocking(fd) != 0) return failed(fd);`. On macOS 27.2 the `setsockopt(SO_NOSIGPIPE)` of `no_sigpipe` fails with EINVAL when the peer has already closed the connection; `failed` closes the accepted descriptor and gives EINVAL, which `acceptUnix`'s documentation names only for a blocking listener. The connection and the bytes it holds are lost, and the caller cannot tell this from its own error.

Evidence: a C probe (a non-blocking listener; a child that connects with `SO_NOSIGPIPE`, writes 5 bytes and closes; the parent's kqueue wait, then `accept` and the same `setsockopt`) gave `setsockopt: Invalid argument` 30 times out of 30, while `accept` succeeded 30 times. In agentdeck2's `lake test` a stand-in that wrote a report and closed made `acceptUnix` give EINVAL, and the next `acceptUnix` EAGAIN.

Consumer effect: agentdeck2's holder (`Ad2/Hold.lean`, `accept`) takes every error but EAGAIN and ECONNABORTED as fatal, so a window that connects and closes before the holder accepts ends the holder and its session.

Wanted: a peer gone before the accept is reported as ECONNABORTED, or the connection is given with what it holds (the `SO_NOSIGPIPE` failure of a closed peer not fatal); documented; with a test that connects, writes, closes, then accepts, and fails on the current code.

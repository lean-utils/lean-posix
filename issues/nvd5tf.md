lean-posix: strerror races on unknown numbers, and catchSignals accepts fault signals

Full code audit of 2026-11-29 at commit 666245b (consult rounds 20261129-013607-b62b and its sibling area rounds; sol, hydrogen, fable, argon). Each finding below was checked against the code by a separate agent; check it again on the current head first. Probe programs named below were temporary and are not in the repository.

### B6 CONFIRMED, low: `strerror` is not thread-safe for unknown numbers
- Where: `c/fd.c:155-157`.
- Scenario: macOS formats "Unknown error: N" into one static buffer (man page BUGS; reproduced). Two threads calling `Posix.strerror` on unknown values, such as the library's own `lockElsewhere` (0x10000), can get each other's or a mixed text. Known errnos are not affected.
- Fix: `char buf[128]; strerror_r((int)e, buf, sizeof buf); lean_mk_string(buf)` (on EINVAL the buffer is still filled).
- Test: two threads, 65536 and 65537, each checks its own number.
- Models: hydrogen-P H1, fable F7, hydrogen-R R4.

### B7 CONFIRMED (by reading and POSIX), low: `catchSignals` accepts fault signals
- Where: `c/kqueue.c:145-162`.
- Scenario: `catchSignals kq #[10]` (SIGBUS; also 11, 8, 4, 5) installs a handler that returns. A synchronous fault then re-executes the faulting instruction and the thread loops; it also replaces Lean's stack-overflow handler. Only for a caller that asks for such a signal.
- Fix: say so in the doc, or return EINVAL for synchronous fault signals (contract change, and an externally sent one can then no longer be forwarded).
- Test: `catchSignals kq #[10]` gives 22 and leaves the disposition.
- Models: sol S3.

Check: `lake test`.

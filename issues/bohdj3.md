lean-posix: reads and writes of 2 GiB or more fail or do nothing

Full code audit of 2026-11-29 at commit 666245b (consult rounds 20261129-013607-b62b and its sibling area rounds; sol, hydrogen, fable, argon). Each finding below was checked against the code by a separate agent; check it again on the current head first. Probe programs named below were temporary and are not in the repository.

### B4 CONFIRMED, low: a size of 2^31 or more reads nothing
- Where: `c/fd.c:65-72`, `c/fd.c:78-81`; `c/term.c` `lean_posix_term_read`.
- Scenario: macOS refuses `nbyte > INT_MAX` with EINVAL. `read fd (2^31)` and `readAt` give empty bytes, which reads as end of input / past the end, on a file with data; `readFileAt` and `termRead` give errno 22. "At most n bytes" promises otherwise. Needs a 2 GiB allocation to succeed. Related to bzwy6h (allocation size), but its fix does not cover the stream `read`.
- Fix: clamp the count passed to the syscall to INT_MAX; fold into bzwy6h.
- Test: `readAt file 0 (2^31)` of a 3-byte file gives the 3 bytes.
- Models: argon A3(b).

### A10. CONFIRMED (n > INT_MAX), low; EINTR part unproven. `termRead` large `n` and unretried `open`
- Where: `c/term.c:644-650`; same class in `c/fd.c:68,80,141`.
- Scenario: `termRead (2^31)` allocates 2 GiB and `read` fails EINVAL (probed on a pty and a pipe), giving `.failed 22` instead of the bytes. The `open` EINTR half: a nonblocking tty open is not known to sleep, so unproven.
- Fix: clamp the length to INT_MAX before allocation and read; fold into bzwy6h (whose decision does not mention the EINVAL).
- Test: `termRead (2^31)` on a pty with input gives `.bytes`.
- Models: T-hydrogen.

### A29. CONFIRMED (probed), low. `writeAll` of 2 GiB or more writes nothing
- Where: `c/spawn.c:81`.
- Scenario: `ByteArray` over INT_MAX: `write` gives EINVAL (probed on a file and `/dev/null`), nothing written, against "Writes all of `bytes`". The lost partial count on other errors is informational.
- Fix: cap each `write` at INT_MAX.
- Test: costs 2 GiB; a probe or none.
- Models: S-fable.

Check: `lake test`.

From the dropped item dkubuf: the short result changes what a read of more than 2^31-1 bytes returns, so a caller that takes one result as the whole tail (rr2 `Progress.lastIn`, as read on 2026-11-29) would need to check its length; say so in the doc comments and count it among the breaks of item c6yafn.

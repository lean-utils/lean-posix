lean-posix: readAt and readFileAt block for ever on a FIFO without a writer

Full code audit of 2026-11-29 at commit 666245b (consult rounds 20261129-013607-b62b and its sibling area rounds; sol, hydrogen, fable, argon). Each finding below was checked against the code by a separate agent; check it again on the current head first. Probe programs named below were temporary and are not in the repository.

### B2 CONFIRMED, medium: `readAt`/`readFileAt` block for ever on a writerless FIFO
- Where: `c/fd.c:86`, `c/fd.c:108`.
- Scenario: the path names a FIFO with no writer (anything able to write the directory can make one). `open(O_RDONLY)` waits for a writer, although `pread` can never succeed on it. The calling thread hangs; the doc promises an errno or empty bytes.
- Fix: add `O_NONBLOCK` to both opens (probe: then `pread` gives ESPIPE). Say what a character device now gives (possibly EAGAIN).
- Test: `mkfifo`; `readFileAt` returns `.error 29`, `readAt` returns empty. Run in a child under the suite's watchdog so the old code fails rather than hangs.
- Models: sol S2, hydrogen-P H2(b), fable F6.

### B3 PLAUSIBLE, low: `pread` in `read_from` is not retried on EINTR
- Where: `c/fd.c:78-81`.
- Scenario: the code asymmetry is real (`read`, `drain_now`, `append_line` retry). A signal with a handler lacking SA_RESTART during the `pread` would make `readAt` give empty bytes and `readFileAt` `.error 4`. Unproven: that `pread` on any file reachable here returns EINTR on macOS; local regular files are not interruptible, ttys and FIFOs are refused by `pread`; only slow devices or network/FUSE mounts remain.
- Fix: `do ... while (r < 0 && errno == EINTR)` in `read_from`.
- Test: interpose `pread` to fail once with EINTR; both calls succeed.
- Models: hydrogen-P H2(a), argon A3(a), hydrogen-R R8(a).

Check: `lake test`.

lean-posix: spawnLock is held while the helper is awaited, so one stalled spawn blocks every spawn and pipe

Full code audit of 2026-11-29 at commit 666245b (consult rounds 20261129-013607-b62b and its sibling area rounds; sol, hydrogen, fable, argon). Each finding below was checked against the code by a separate agent; check it again on the current head first. Probe programs named below were temporary and are not in the repository.

### A22. CONFIRMED (by reading), medium. `spawnLock` is held across the helper's greeting, `fsync` and exec
- Where: `Posix/Spawn.lean:288,313`; `c/spawn.c:287,227`.
- Scenario: one `record` spawn on a stalled filesystem, or a stopped helper, blocks every `Posix.pipe` and `trySpawn` in the process. This widens the accepted ndd5tm, acatpe and q2os2e, which speak of "a spawn" waiting; no item or doc says the others block with it.
- Fix: a C mutex held only from the creation of the pipes to the return of `posix_spawn` (and in `pipe_raw`), released before `read_upto`/`await_exec`; all internal descriptors are close-on-exec by then. Smaller: state it in the docs. Concurrency change: needs a design round.
- Test: helper held before its greeting or publish (seam as in atkubz); a second thread's `pipe` and `spawn` complete.
- Models: S-hydrogen.

Check: `lake test`.

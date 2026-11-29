lean-posix: spawn edge cases: low descriptors, PATH errors, large descriptor numbers, helper writes and environment

Full code audit of 2026-11-29 at commit 666245b (consult rounds 20261129-013607-b62b and its sibling area rounds; sol, hydrogen, fable, argon). Each finding below was checked against the code by a separate agent; check it again on the current head first. Probe programs named below were temporary and are not in the repository.

### A17. CONFIRMED (by reading), low. `above2` can take and close a stream put back concurrently
- Where: `c/spawn.c:25-33,131-159,375-382`.
- Scenario: the caller has 0 closed; `open("/dev/null")`, `pipe` or the cwd open gets 0; another thread `dup2`s its replacement onto 0 before the `F_DUPFD`; the spawn duplicates the replacement instead of its own object and closes the caller's 0. The comment at `c/spawn.c:205-208` admits it for the kqueue only. Needs a caller changing 0-2 during a spawn; severity low, not high.
- Fix: doc sentence in `trySpawn`: no other thread may change descriptors 0, 1, 2 during the call. (`Posix.pipe` does not call `above2`.)
- Test: none for a doc fix.
- Models: S-sol.

### A27. CONFIRMED (by reading), low. `Posix.pipe` may return 0, 1 or 2, which `trySpawn` refuses
- Where: `c/spawn.c:40`; `Posix/Spawn.lean:278-280,309-311`.
- Scenario: a process started with 0 closed: `pipe` gives `(0, n)`, `trySpawn (stdin := 0)` throws, though `pipe`'s doc says spawn makes the end the child's stream.
- Fix: `pipe_above2` in `lean_posix_pipe_raw` (check no test relies on the low number).
- Test: close 0, `pipe`, both ends above 2, spawn with the read end.
- Models: S-fable.

### A28. CONFIRMED (probed), low. PATH search stops at ELOOP and ENAMETOOLONG where `execvp` goes on
- Where: `c/spawn.c:475-483`, `helper/ctty.c:183-190`; `Posix/Spawn.lean:25-27`.
- Scenario: PATH `<symlink loop>:/usr/bin` or a 300-character component first: `execvp("true")` runs; `posix_spawn` on that candidate gives 62 / 63, which ends the library's search.
- Fix: pass both by in both loops and the docs.
- Test: that PATH, with and without `record`.
- Models: S-fable.

### A23. CONFIRMED (probed), trivial. Stream descriptors of 2^31 or more are not refused early
- Where: `Posix/Spawn.lean:278-280`, `c/spawn.c:352,364`.
- Scenario: `stdin := 0xFFFFFFFD` becomes -3, skips the open check, and fails only at `adddup2` (EBADF, probed) after `/dev/null`, cwd and pipes were opened. Stage and errno are right and nothing leaks; only "refused at `dup2` before anything is made" is false.
- Fix: require `fd < 0x80000000` in the Lean check (throws, as for `keep`; contract change in kind of failure), or reject `fds[i] < -2` in C with stage dup2, EBADF (keeps the contract).
- Test: spawn with that value.
- Models: S-hydrogen, S-fable.

### A21. PLAUSIBLE, low. Zero-progress write loses the record error
- Where: `helper/ctty.c:69-78,103`.
- Scenario: `write` returns 0 with `errno` 0: `publish` gets `e = 0`, skips `fsync`, and the program runs with an incomplete record. Unproven: that a write to a regular file returns 0 for a non-zero count.
- Fix: `else { if (r == 0) errno = EIO; return -1; }`.
- Test: interposed `write` in the helper returning 0.
- Models: S-sol, S-hydrogen.

### A19. CONFIRMED (by reading), low. The helper's refusal message can block the spawn
- Where: `helper/ctty.c:157-162`, `c/spawn.c:285-294`.
- Scenario: library and helper of different protocol versions, the child's stderr a full blocking pipe drained only after `trySpawn` returns: the helper blocks in `write(2)` before exiting, the parent waits for greeting or EOF under `spawnLock`. Needs both conditions.
- Fix: delete the write (the caller gets EPROTONOSUPPORT) and the two doc sentences; only newly built helpers benefit.
- Test: wrong marker with a full stderr pipe; spawn returns `ctty helper`.
- Models: S-sol.

### A20. CONFIRMED (probed), low. The target's `DYLD_*` also configures the helper
- Where: `c/spawn.c:279`.
- Scenario: `env` or the parent's environment holds `DYLD_INSERT_LIBRARIES` and the spawn uses `ctty`/`record`: the library's constructor runs in the helper and again in the target (probed: "ctor in lean-posix-ctty", "ctor in l"); for a platform-binary target, only in the helper.
- Fix: document it. Do not strip it: `Tests/Main.lean` and `Tests/exec_signal.c` rely on insertion into the helper.
- Test: none for docs.
- Models: S-sol.

Check: `lake test`.

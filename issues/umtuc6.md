lean-posix: delete dead code and needless work the audit found

Full code audit of 2026-11-29 at commit 666245b (consult rounds 20261129-013607-b62b and its sibling area rounds; sol, hydrogen, fable, argon). Each finding below was checked against the code by a separate agent; check it again on the current head first. Probe programs named below were temporary and are not in the repository.

### A6. CONFIRMED, trivial (deletion). `TermOp.code_no_signal` and `_Static_assert(NSIG == 32)` guard nothing
- Where: `Posix/Term.lean:247-252`, `c/term.c:601-603`; also named in `AGENTS.project.md:149-150`.
- Scenario: no failure. `termCtlRaw` and `TermOp.code` are private, signals enter `handler` only, and an unknown op returns 1, so disjointness from signal numbers protects no dispatch. `code_injective` is the useful theorem.
- Fix: delete both and the clause in `AGENTS.project.md` (check the repository's rule on removing theorems first).
- Test: `lake test` builds.
- Models: T-sol, T-hydrogen, T-fable.

### A16. CONFIRMED, trivial (deletion). `fcntl(posted, F_SETFD, FD_CLOEXEC)` is dead
- Where: `c/term.c:170`.
- Evidence: a new kqueue already has F_GETFD = 3 (close-on-exec and close-on-fork); the call sets it to 1, clearing close-on-fork, with no effect since a forked child gets EBADF anyway (probed). `spawn.c:428-434` is satisfied either way.
- Fix: delete the line.
- Test: existing.
- Models: T-fable.

### A30. CONFIRMED, low (cost). `import Std.Tactic.BVDecide` in `Posix/Spawn.lean` grows executables
- Where: `Posix/Spawn.lean:2,345-360`.
- Evidence: a trivial program built with the toolchain: 2,380,944 bytes importing `Std.Sync.Mutex`, 3,327,120 adding `Std.Tactic.BVDecide` (+946 KB). Effect on a real consumer and build time unmeasured. `AGENTS.project.md` lists the import as allowed and wants theorems beside the decoder.
- Fix: prove the two theorems without `bv_decide`, or move them to a module `Posix.Spawn` does not import (architecture text changes).
- Test: size of a consumer before and after.
- Models: S-fable.

### B20 CONFIRMED in part, nit: needless duplication
- Where: `c/lock.c:57-60` vs `c/fd.c` close; `killNow`; `winSize`/`winSizeOf`; `readAt`/`readFileAt`; `ofFdRaw`, `except_*`, `pair` duplicated; `EV_RECEIPT` in `kill_round`; three similar lakefile targets; `termEnter`'s two Bools; v2 `startTime` records.
- Judgement: the duplication exists. Rejected: deleting `leaderRefusal_none` (a deliberate theorem that states the invariant, not dead code). Removing public names or the v2 parse changes consumers' contract (not checked here). No behaviour at stake.
- Models: hydrogen-P H6, fable F11, hydrogen-R R10.

### B19 CONFIRMED, nit: quadratic matching of exit events
- Where: `c/process.c:427-446`.
- Scenario: O(n*m) over a session's members; negligible at real sizes.
- Fix (optional): index in `udata`.
- Models: sol S8.

### B18 CONFIRMED, nit: `killSession` reads the pid before comparing boots
- Where: `Posix/Process.lean` `killSession` (`leaderRefusal leader boot (<- startAbstimeRaw sid)`, near line 365).
- Scenario: the nested action runs first, so a record of another boot makes one useless `proc_pid_rusage` of an unrelated process (may wait out its exec). Result and signals are unaffected.
- Fix: return `.otherBoot` before the lookup.
- Test: interpose and count, hardly worth it.
- Models: sol S7.

### B17 CONFIRMED, nit: `locks` leaks the `lockDir` descriptor
- Where: `Tests/Main.lean:971`.
- Scenario: the locked directory descriptor stays open for the rest of the test process. No test was shown to break.
- Fix: bind it and `unlock` it.
- Models: argon A7(1), hydrogen-R R7.

Check: `lake test`.

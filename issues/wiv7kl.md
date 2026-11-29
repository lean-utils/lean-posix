lean-posix: a failed pid listing reads as an empty session, so killSession reports success with members alive

Full code audit of 2026-11-29 at commit 666245b (consult rounds 20261129-013607-b62b and its sibling area rounds; sol, hydrogen, fable, argon). Each finding below was checked against the code by a separate agent; check it again on the current head first. Probe programs named below were temporary and are not in the repository.

### B1 CONFIRMED, high: a failed pid listing reads as an empty session
- Where: `c/process.c:119-138` (`all_pids`).
- Scenario: `proc_listallpids` returns 0 with errno on failure, so both `< 0` branches are dead. The count call gives n = 0, cap = 64, the fill call gives got = 0 < 64, and the listing succeeds with no pids. Under a sandbox that denies `process-info-listpids` (reproduced for libproc), `sessionMembers` gives `.ok #[]` and `killSession` gives `.ok {killed := 0, refused := #[], left := #[]}`, documented as "ended the session", with every member alive. The leader check does not stop it (it uses `proc_pid_rusage`, a different operation; that this one stays allowed under that profile was not run). A transient failure of the fill call in a later round does the same after partial killing.
- Fix: set `errno = 0` before each call and treat a result `<= 0` as failure (`errno ? errno : EIO`); the caller itself is always listed.
- Test: in `kill-faults`, interpose `proc_listallpids` to return 0 with EPERM; expect `.errno 1` and the member alive. Do it for the count call and for the fill call.
- Models: fable F1.

Check: `lake test`.

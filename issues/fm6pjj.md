lean-posix: waits accept pid 0, consume more exits than asked, and read a stop as an exit

Full code audit of 2026-11-29 at commit 666245b (consult rounds 20261129-013607-b62b and its sibling area rounds; sol, hydrogen, fable, argon). Each finding below was checked against the code by a separate agent; check it again on the current head first. Probe programs named below were temporary and are not in the repository.

### B10 CONFIRMED, low: the exit watches accept pid 0
- Where: `c/kqueue.c:74-85` (`session_watches`), `c/kqueue.c:236-239`.
- Scenario: `watchExit kq 0` returns 0 (reproduced: the kernel watches kernel_task), so `watchExits #[0]` lists 0 as watching and `wait` blocks for ever; `watchSession 0` never reports the exit. A zeroed or failed pid parse reaches this. `processStart 0` for a non-root caller gives EPERM, which its doc allows; the claim that it gives a start is false there (root not run).
- Fix: EINVAL for pid 0 (and above 2^31-1) in the watches; say it in the docs. For `watchExits` it lands in `failed`.
- Test: `watchExits #[0]` has `failed = #[(0, 22)]`.
- Models: fable F5.

### B5 CONFIRMED, low-medium: `awaitExits kq n` consumes more than n exits
- Where: `c/kqueue.c:247-260`.
- Scenario: `kevent` is always given room for 64. With two watched children already exited, `awaitExits kq 1` takes both one-shot events and returns 0; the next `awaitExits kq 1` blocks for ever. The doc says it "blocks until n exits ... have come". Not the accepted nfixjs limit (that is a consumed exit seen by `ExitWatch.wait`).
- Fix: pass `left < 64 ? left : 64` as the event count.
- Test: watch two children, wait until both have exited (WNOWAIT), then two calls with n = 1 both return.
- Models: sol S4.

### A18. CONFIRMED (probed), low. `waitpid` returns 255 for a stop and does not reap
- Where: `c/spawn.c:54-63`, doc `Posix/Spawn.lean:317-328`.
- Scenario: a child that called PT_TRACE_ME stops; `waitpid` without WUNTRACED returns it (probed: status 0x117f), the function gives 128+127 = 255, the child is alive, against "Waits for the child to exit and reaps it".
- Fix: define `waitpid` in Lean from `waitOutcome` and delete the C function (a traced child then blocks, as `waitOutcome` documents).
- Test: PT_TRACE_ME child that stops, is continued by the test (needs PT_CONTINUE), exits 23.
- Models: S-sol, S-hydrogen, S-fable.

Check: `lake test`.

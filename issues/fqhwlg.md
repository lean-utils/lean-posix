lean-posix: watchSession, ExitWatch and processStart report their real failures

Requires: none

Found in the audit of 2026-11-28 (round 20261128-162911-2f59: sol, fable). `lean_posix_watch_session` (`c/kqueue.c`) checks neither `kqueue()` nor the read and vnode registrations, and reads every failure of the process watch as "exited": under EMFILE the result is a bogus kqueue marked exited. `ExitWatch.wait` closes its kqueue while the value can still be used, so a second call closes a descriptor number reused since; an exit consumed by `kqWait` on that kqueue leaves `wait` blocked. `lean_posix_process_start_raw` does not clear errno, so a short `proc_pidinfo` result can report a stale one. `setWinSize` truncates a dimension above 65535 without a word.
`watchSession`'s result type changes (see also tzxwsb), so consumers move their pins in their own queues.
Check: `lake test`.
Added from round 20261128-164615-371e (fable, sol): `kqSetup` and `kqOpen` report nothing (`c/kqueue.c`): with stdin closed the first change fails and, as far as known (not verified on XNU), SIGWINCH stays unwatched, so `kqWait` never says `resized`; register each change on its own and return the errno. Take tzxwsb (`dir` as an Option) in the same change, so consumers move their pins once.

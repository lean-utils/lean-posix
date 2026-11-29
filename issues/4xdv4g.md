lean-posix: bind non-blocking descriptors, one read and write with errno, open, ttyname and an unreaped wait

Requires: none

Requested by lean-zio item bfl7c4, which rr2-deck's input path waits for (owner, 2026-11-29, in that item: add them to lean-posix and pin the new commit, from lean-posix main with item c6yafn). Queued at the top, and the queue run for it, on the owner's order of 2026-11-29 in a lean-posix session.

Add public bindings, each with its contract in a doc comment and a test: set or clear O_NONBLOCK on a descriptor; one read and one write that give the errno (EINTR retried); open a path with O_RDWR|O_NOCTTY|O_NONBLOCK|O_CLOEXEC, refusing a NUL byte; `ttyname_r` of a descriptor; `waitid` with WEXITED|WNOWAIT (wait for a child's end and leave it unreaped; EINTR retried). Existing public results do not change.

Reference implementation: lean-zio `c/test_support.c` at 50eb468. It is test code: this repository's rules apply to the new code (errno assertions, no inline externs, the architecture map).

Premise, at 847dfca: `git grep -nE 'O_NONBLOCK|ttyname|WNOWAIT|waitid' -- Posix c` finds only internal uses in `c/kqueue.c`, `c/spawn.c` and `c/term.c`.

Not part of this item: a pin tag, a push, and lean-zio's change of its pin (item c6yafn and lean-zio's queue).

Check: `lake build` and `lake test` pass with a test of each binding, its errno results included.

lean-posix: duplications the audit listed that are left

Question: what becomes of this proposal?
Options: drop it and leave the duplications | keep it as a proposal

Was asked: should any of the duplications left from audit finding B20 be removed, given that removing a public name or the v2 record parse changes the consumers' contract?
Offered: leave them all | remove the public duplicates and the v2 record parse, each consumer moving its pin in its own queue

Item umtuc6 removed only the C copies of `except_error`, `except_ok` and `pair` of `c/fd.c` and `c/process.c` (`c/object.h`). Left, as the audit listed them (finding B20, "nit", no behaviour at stake):

- public, so a contract change: `killNow` beside `kill`; `winSize` beside `winSizeOf`; `readAt` beside `readFileAt`; `termEnter`'s two Bools; the parse of v2 `startTime` records. Consumers were not checked.
- internal, left because removing each would couple files or modules that are now apart, or saves little: `unlock`'s C beside `close`'s (`c/lock.c`, `c/fd.c`); `ofFdRaw` in `Posix/Kqueue.lean` and `Posix/Lock.lean` (neither imports the other); the `EV_RECEIPT` registration in `kill_round`; three similar targets in `lakefile.lean`; `pair` of two `uint32_t` in `c/pty.c`.

`leaderRefusal_none` stays: a deliberate theorem.

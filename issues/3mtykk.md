lean-posix: an ExitWatch built by hand, or one whose kq the caller used, can still act on a reused descriptor number

Decided by user 2026-11-29 (round 20261129-022712-14ad): hide the descriptor: `ExitWatch`'s constructor, `kq` and state become private, with `close`, a first-exit operation (`waitAny`) and a stand-in constructor for tests. First step, before any code: read how rr2 uses `w.kq` (`git grep` in ~/personal_projects/rr2, read only); if it waits on `w.kq` together with other events, or needs an operation these do not give, end without the change and report it. `close` must not close under a blocked wait. Add a file that must fail to compile for the hidden parts. Not chosen: keeping the public parts documented.

What was seen, in item nfixjs (`Posix/Kqueue.lean`, `ExitWatch`'s doc comment; `docs/decisions/0009-exit-watch-taken.md`): the taken state stops a second close and a later `forget` for watches `watchExits` made. It does not cover:

- a value built by hand with a real descriptor: it has no state, so a second `wait` closes whatever took the number since (rr2's stand-ins use only 0xffffffff, which gives EBADF);
- a caller that closes `kq` itself (rr2 does, in `Rr2/Run.lean`, and then calls neither `wait` nor `forget`): a later `wait` or `forget` acts on another kqueue that took the number, and a close during a `wait` can come between the wait's end and its close;
- an exit read or a pid deleted through `kq` leaves `wait` blocked (the limit the item's decision named), and a pid added there may end it early.

The item's decision (round 20261129-000501-655d) kept the public parts and rejected the private owner because it breaks rr2's uses; it named only the consumed exit as a limit. Checks: `lake test`; rr2's build against the pin.

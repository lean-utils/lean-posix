lean-posix: an ExitWatch built by hand, or one whose kq the caller used, can still act on a reused descriptor number

Question: should `ExitWatch` keep a public `kq` and a public constructor, with the remaining ways to misuse the descriptor only documented?
Options: keep them documented | make the kqueue private with `waitAny`, `close` and a constructor for stand-ins, after rr2 adapts

What was seen, in item nfixjs (`Posix/Kqueue.lean`, `ExitWatch`'s doc comment; `docs/decisions/0009-exit-watch-taken.md`): the taken state stops a second close and a later `forget` for watches `watchExits` made. It does not cover:

- a value built by hand with a real descriptor: it has no state, so a second `wait` closes whatever took the number since (rr2's stand-ins use only 0xffffffff, which gives EBADF);
- a caller that closes `kq` itself (rr2 does, in `Rr2/Run.lean`, and then calls neither `wait` nor `forget`): a later `wait` or `forget` acts on another kqueue that took the number, and a close during a `wait` can come between the wait's end and its close;
- an exit read or a pid deleted through `kq` leaves `wait` blocked (the limit the item's decision named), and a pid added there may end it early.

The item's decision (round 20261129-000501-655d) kept the public parts and rejected the private owner because it breaks rr2's uses; it named only the consumed exit as a limit. Checks: `lake test`; rr2's build against the pin.

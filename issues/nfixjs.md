lean-posix: ExitWatch.wait can close a descriptor number reused since, and block on a consumed exit

Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): keep `kq` public and add only a taken state that stops a second close (a later wait gives EBADF); a never-opened watch gives its errno, not 0. An exit consumed through the public `kq` stays a documented limit. Not chosen: a private one-shot owner with `waitAny` and `close`, which breaks rr2's uses of the public parts; documenting only.

The part of item fqhwlg that was not done: its run changed neither `ExitWatch` nor `wait`. Both consult answers of round 20261128-205600-62e1 put consumer adaptation behind the owner's decision, and fable put removing the public `kq` and adding `waitAny` and `close` there too (another repository's contract and the item's scope).

Seen at 06eb35d: `ExitWatch` is a plain structure with a public `kq` (`Posix/Kqueue.lean:234-241`); `wait` awaits `watching.size` events on it and closes it (`Posix/Kqueue.lean:268-273`) while the value stays usable, so a second `wait` closes whatever took the number since. An exit consumed by `kqWait` on `kq`, which anyone holding the value can call, leaves `wait` blocked (`awaitExits`, `c/kqueue.c`). A watch whose kqueue could not be opened has `watching` empty, so `wait` returns 0, as if every process had exited (its `failed` says otherwise).

rr2 at 044928815d44 uses the public parts: `Rr2/Run.lean:668` `Posix.unwatchExit w.kq pid`, `Rr2/Run.lean:677` `Posix.awaitExits w.kq 1`, `Posix.ExitWatch.wait` as a function value (`Rr2/Run.lean:1204`), `Tests/Run.lean:446` and stand-ins in `Tests/StandIn.lean:556-575`. A private `kq` therefore needs a `waitAny`, a `close` and a public constructor for stand-ins.

Points the design has to settle, from the round: a state under a lock that holds the descriptor together with the live pid set (open, never opened with its errno, taken); a later wait gives EBADF (9); `forget` removes a pid only when the delete succeeded or the kernel says it is absent (check what XNU says for an exited, unread one), and `wait` counts the state's set, since a stale value after `forget` would otherwise block; a never-opened watch gives its errno, not 0, or `watchExits` gives `Except`; whether anyone relies on closing `kq` from another thread to cancel a blocked wait (unverified, check rr2); whether `awaitExits`, `watchExit` and `unwatchExit` stay public.

Check: `lake test`, with a test that fails on the current code for a second wait over a reused descriptor number.

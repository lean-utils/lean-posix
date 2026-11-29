# 0009: an `ExitWatch`'s kqueue is taken by one `wait`

Date: 2026-11-29 (item nfixjs)

Superseded in part by `0016-exit-watch-hidden.md`: the descriptor and the
constructor are private since, so the public parts are gone, and of the limits
below only that code closing a number it does not own can close the kqueue's.
The taken state stands.

## Context

`ExitWatch` was a plain structure. `wait` closed `kq` and left the value usable,
so a second `wait` closed whatever had taken the number since, and `forget` after
it deleted from that. A watch whose kqueue could not be opened had nothing
watched, so `wait` returned 0, as if every process had exited. A value from
before a `forget` waited for a pid the kqueue no longer reported.

## Decision

By the coordinator and the models (round 20261129-000501-655d): `kq` and the
other public parts stay; only a taken state is added, so a later `wait` gives
EBADF; a never-opened watch gives its errno. Not chosen: a private one-shot
owner with `waitAny` and `close`, which breaks rr2's uses of the public parts;
documenting only.

Details settled in this item (design round 20261129-003603-6e12: sol, hydrogen,
fable):

- `ExitWatch.state`, a `Std.Mutex` that every copy of a value shares, holds the
  descriptor and the pids still watched. It defaults to none, so a value built by
  hand (rr2's stand-ins) still compiles; such a value has no protection against a
  second `wait`, except that a `kq` of 0xffffffff gives EBADF. All three models
  chose the default.
- `wait` and `forget` count the state's pids, not the value's, so a stale value
  does not block.
- `forget` deletes under the lock and removes the pid only when the delete
  succeeded or said ENOENT. The lock is not held during the blocking wait, so a
  `forget` beside a `wait` changes nothing, as before it could not shorten it.
- A wait that gives EBADF closes nothing: the number is then no kqueue of the
  watch's, and a close could hit its new owner.

Measured on macOS 27.2: `EV_DELETE` of an exited, unread pid, reaped or not,
succeeds and drops the pending event; after the event was read, and for a pid
never watched, it gives ENOENT; on a closed kqueue EBADF. A `close` of a kqueue
by another thread ends a blocked `kevent` with EBADF. rr2 (at `bf2df01`) closes
no watch's `kq` during a wait.

## Limits

What is done through the public `kq` is not seen by the state: an exit read or a
pid deleted there leaves `wait` blocked, a pid added there may end it early, and
a caller that closes `kq` itself and calls `wait` or `forget` afterwards may act
on another kqueue that took the number. `ExitWatch`'s doc comment states these.

To undo: revert the commit that added this record.

# 0019: the spawn lock is not held over a wait for a helper

Date: 2026-11-29 (item xsglrt)

## Context

macOS has no `pipe2`: a pipe is made close-on-exec in a second call, and a spawn
in another thread in between would give its child the ends. A process-wide Lean
mutex, `Posix.spawnLock`, was therefore held around `pipe` and around the whole
C call of a spawn. A spawn through the helper (`ctty`, `record`) waits in that
call for the helper's greeting, its `fsync` of the record and the kernel's word
on its exec, so one stopped helper or stalled filesystem blocked every `pipe`
and spawn of the process (audit finding A22).

## Decision

The item's fix: the lock is a `pthread_mutex_t` in `c/spawn.c`, held

- by `pipe` while it makes its pipe;
- by a spawn from before it makes the helper's two pipes to the return of its
  `posix_spawn` (for a direct spawn, of all its tries along PATH), and, before it
  is let go, until the result pipe's write end is closed and the exec watch's
  kqueue made, moved above 2 and made close-on-exec.

Which of the parent's 0, 1 and 2 a spawn names to its child is decided under the
lock. A spawn checks that the descriptors its caller gives are open, and opens
`cwd` and `/dev/null`, before it takes the lock; a call refused by then never
takes it. Both opens, and their move above 2, are close-on-exec from the
call that makes the descriptor, so no other spawn's child keeps them; one that
sits for a moment on a closed 0, 1 or 2 is not named to another spawn's child,
since a spawn names only a descriptor without close-on-exec. The greeting, the
watch, the go byte, the wait and the reaping run unlocked. `Posix.spawnLock` is
removed: none of the consumers `AGENTS.project.md` lists names it.

## Consequences

- A helper that is stopped or stalled keeps its own spawn waiting and no other
  call. The waits of `docs/decisions/0008-exec-acknowledged.md` are unchanged.
- A `posix_spawn` that does not return still keeps every `pipe` and spawn
  waiting, since the pipes must stay apart from it.
- Spawns in several threads now run beside each other. The check that a caller's
  descriptor is open can be passed by a number the caller wrongly gives as open
  when a spawn in another thread holds it meanwhile, as was always so for any
  other file another thread opens. A caller that gives only open descriptors is
  not affected.

## Alternatives

- Only state the old behaviour in the doc comments (the item's smaller choice):
  leaves one spawn able to block all.
- Opening `cwd` under the lock: a stalled directory would block every call.
- A readers-writer lock with spawns as readers: a stalled `posix_spawn` would
  still block `pipe` and then, behind a waiting writer, other spawns.

Design round 20261129-100918-72cd (sol, hydrogen, fable). All three agreed with
releasing the lock before the greeting. Their concern that a descriptor of an
unlocked open on a closed 0, 1 or 2 could be named to another spawn's child does
not hold against the code, which names only a descriptor without close-on-exec.
Their findings led to the result pipe's write end being closed under the lock,
to the statement above on wrongly given numbers, and to tests of the lock's
exclusion in both directions. They flagged the removal of the public `spawnLock`
and the effect on wrongly given numbers as changes of the public contract; both
follow from the lock scope the approved item names.

Diff review round 20261129-102143-5cc1 (sol, hydrogen, fable) found the kqueue
made before the result pipe's write end was closed, so that a spawn one
descriptor short of the limit failed where it had succeeded, and a refused call
waiting for the lock; both are changed, and the tests cover the lock over the
helper's pipes and kqueue too.

To undo: revert the commit that adds this file.

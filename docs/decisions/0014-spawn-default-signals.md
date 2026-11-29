# 0014: a spawned child starts with SIGPIPE and SIGTSTP at their defaults

Date: 2026-11-29 (item mnbhzw)

## Context

`trySpawn` asked `posix_spawn` for no change of signals, so a signal the parent
ignores stayed ignored in the child, while Lean's `IO.Process.spawn` gives its
child every action at its default and an empty mask. Lean ignores SIGPIPE in
every program, and `termCtl .installHandlers` ignores SIGTSTP, each for the
program's own sake, so a spawned `/bin/sh -c 'kill -PIPE $$; echo survived'`
printed `survived`. The only way round was `defaultPipe` or `defaultSignals`
before the spawn, which change the whole process and undo `installHandlers`.

## Decision

Decided by the owner on 2026-11-28 (round 20261129-003440-edfc): reset SIGPIPE
and SIGTSTP, and only them, to their defaults in the child. The mask and every
other ignored signal stay inherited (a caught one is at its default, as after any
exec); the parent's are not touched.

- Every `posix_spawn` of `c/spawn.c` has `POSIX_SPAWN_SETSIGDEF` for the two,
  of the program and of the helper `lean-posix-ctty` alike.
- The helper ignores SIGPIPE from its start, so that a write whose reader is
  gone (greeting, record, failure report) is an error it handles, restores the
  default before its execve's and ignores it again when all of them failed.
- Protocol version 5: the library relies on that, and a helper of version 4
  would die by SIGPIPE where it should report.

On macOS 27.2 arm64 with nightly-2026-11-19, a child spawned from `main`, from a
task of Lean's pool and from a task on a thread of its own got an empty mask,
that of the spawning thread: Lean blocks neither signal in those threads.
`lake test` checks that those threads are found blocking neither, and that a
child gets the mask of the thread that spawns it, a signal each task blocked
first included.

## Alternatives

Not chosen by the owner: reset every signal and empty the mask (as Lean's spawn
does, which also drops what `nohup` or a shell's `&` set); an opt-in parameter
with the old default; keeping the behavior, documented.

## Consequences

- A public contract change for every consumer, which meets it at its own pin
  update: a child that relied on an inherited ignore of SIGPIPE (to get EPIPE
  from a broken pipe) or of SIGTSTP now gets the default.
- A parent that was itself started with SIGPIPE or SIGTSTP ignored no longer
  passes that on through `trySpawn`.
- The helper has SIGTSTP at its default before its exec, so a SIGTSTP can stop
  it while it is in the caller's session, also when the caller ignores the
  signal; the spawn then waits until it is continued or ends. That is the case of
  a `record` spawn without `setsid`, and of a `ctty` spawn: with `setsid` until
  the helper makes its own session, after its greeting, and without it until its
  exec. Seen with a probe, not a spawn of the library's: the helper in a process
  group that is not orphaned (one of its own in its parent's session) was stopped
  by signal 18 after its greeting; in a session of its own it was not stopped.

To undo: revert the commit that adds this file.

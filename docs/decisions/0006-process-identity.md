# 0006: a process identity, and a leader check in killSession

Date: 2026-11-28 (item svjnfu; the limits 1 and 4 of item d2vdz6's question)

## Context

A start time from `proc_pidinfo` is read from the clock, so after a clock set
back a process that takes a reused pid can have the same one.
`killSession sid` ended whatever session had that number, so a caller with a
recycled session id would end another's session. Neither was reproduced.

## What was found

Measured on macOS 27.2 arm64 (item d2vdz6's audit, and the tests here):
`ri_proc_start_abstime` of `proc_pid_rusage` is unchanged across exec and for a
zombie; ESRCH after the reap; EPERM for pid 1.

Read in `xnu-12377.121.6`, the newest published; the running kernel's source was
not published.

- A session's id is no new process's pid while the session lives: `forkproc`
  (`bsd/kern/kern_fork.c`) takes the next pid, under the process list's lock,
  only if no process, process group or session has that number
  (`session_find_locked`). A session leaves the hash only with its last
  reference (`session_destroy`, `bsd/kern/kern_proc.c`); each of its process
  groups holds one, and each member, a zombie until reaped
  (`reap_child_locked`, `bsd/kern/kern_exit.c`), holds its group.
- `proc_pid_rusage` (`bsd/kern/proc_info.c`) finds a live process, else a zombie,
  else says ESRCH; it checks that the caller may see it (same user, and the MAC
  policy). `proc_find` waits out an exec. An exiting process's usage is filled
  before it stops being findable as live, so ESRCH is not said of a process on
  its way to being a zombie.
- An exec keeps the start (`ps_start`), which `ri_proc_start_abstime` is.

Not verified: other macOS versions, Intel and Rosetta, root, a sandboxed caller.

## Decision

Round 20261128-183358-be05 (sol, fable), both for each point unless said.

- `ProcessIdentity` is the boot session's UUID, the pid and
  `ri_proc_start_abstime`, compared for equality only. `processStart` stays.
- The spawn record is `lpr3 PID SID BOOT ABSTIME` (helper protocol version 3),
  with no wall-clock start. `SpawnRecord.parse` reads it and the line of version
  2, `PID SID START`, as another constructor, which gives no identity: such a
  record keeps its own comparison (`processStart`) in whoever holds one.
- `killSession` takes the leader's identity, in place of the session id. It goes
  on only for this boot and when the process that holds the leader's pid is the
  leader or there is none; it refuses another holder, and one it cannot read
  (EPERM), once, before the first round.
- No public kill by session id alone. A member's refused `kill` is tested by
  interposing `kill` in a test child (sol asked for the refusal to be injected at
  the C boundary; fable proposed a second binding for the tests).
- The parser does not require `PID = SID` (sol proposed it): a record without
  `setsid` has another session. `sessionLeader?` gives no identity for it.

## Alternatives

- Keep the session id as the argument and add an optional identity: a caller
  could keep killing by number alone.
- End a session whose leader cannot be read: it cannot be told from a session
  that took the number.
- Keep the wall-clock start in the new record: a second comparison to fall back
  to, which is the one replaced.

## Consequences

- A breaking change for consumers: `killSession`'s argument and result type, and
  the record's line. The helper and the library must come from the same pin.
- Stated limits, in `killSession`'s doc: the check holds at its instant only; a
  session made under the same number after it, between rounds, or one whose
  leader is gone too, would be ended (each needs the old session empty and the
  pid space gone round). A caller that keeps its own child, the leader, unreaped
  until the call returns has none of these. The window between a member's second
  `getsid` and its `kill` stays (item 4cxhy4; since closed for a reused pid,
  `0007-kill-session-by-token.md`).
- A session whose leader another user owns, a setuid program such as `sudo`
  included, is not ended at all, this user's members in it included.
- A sandbox may refuse the read of the leader, with the same result.

To undo: revert the commit that adds this file.

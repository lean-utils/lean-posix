# 0008: a helper spawn succeeds only on the kernel's word that it executed

Date: 2026-11-28 (item hnqfnr)

## Context

`trySpawn` with `ctty` or `record` starts the helper `lean-posix-ctty`, which
executes the program. The parent took the end of the helper's result pipe, with
nothing on it after the greeting, as a successful exec. A helper that died
between the greeting and its exec closed the pipe the same way, so the spawn
returned a pid of a process that ran nothing, against the contract that the exec
has succeeded by then. A record line does not help: the helper publishes it
before the exec.

The helper cannot say "executed" itself: after a successful `execve` none of its
code runs. Only the kernel knows.

## Decision

Protocol version 4. The parent watches the helper for `NOTE_EXEC` and
`NOTE_EXIT` on a kqueue of its own and only then lets it execute, by a byte on a
second pipe, the go pipe. Success is `NOTE_EXEC` and nothing else; without it the
parent kills and reaps the helper, reads what it said on the result pipe without
waiting, and fails the spawn (the stage the helper named, else `the result pipe`
with EIO, or with the errno of the kqueue, watch or write that failed). The kill
comes before the go pipe is closed, as the helper takes the pipe's end as "go
on".

The helper waits for the byte, the go pipe's end or its caller's exit or exec
(`NOTE_EXIT` and `NOTE_EXEC` of its parent), whichever comes first, then
executes: a program whose caller died is still run, as before, also while a
process the caller started holds the go pipe's write end.

A session member `killSession` refused is told apart by its pid and its start
(`sysctl` `KERN_PROC_PID`, `p_starttime`, readable for any process), so a later
member that reuses the pid is tried (the same item; `0007`).

## What XNU says

Read in the `main` branch of apple-oss-distributions/xnu on 2026-11-28, not the
sources of the running kernel (Darwin 27.2); the behavior is covered by
`lake test` on the machine that runs it.

- `bsd/kern/kern_exec.c`: `proc_knote(p, NOTE_EXEC)` is posted when the exec is
  done, before `task_clear_return_wait` lets the new program run, so before it
  can exit.
- `proc_exec_switch_task` moves the knotes to the new `proc`
  (`proc_transfer_knotes`).
- An exec that fails after its point of no return reports success to the process
  and the kernel then ends it: `NOTE_EXEC` is posted for such a program too
  (except the `P_LTERM_DECRYPTFAIL` case). So success means the kernel's
  commitment to the program, not that it got far; it ends by a signal.
- `bsd/kern/kern_event.c`: attaching to a process that is gone fails with ESRCH;
  an exiting process is marked gone (`kern_exit.c`) before it posts
  `NOTE_EXIT`, so a watch is either refused or gets the event.

## Alternatives

- The end of the result pipe as the acknowledgement (the old code): it cannot
  tell an exec from a death.
- A message from the helper just before `execve`: it proves the attempt, not the
  exec.
- A watch without the go pipe: the exec can happen before the watch is made, and
  the event is then lost.
- The program saying it started: asks the program to cooperate.
- Reporting BLOCKED, as the item allows if no reliable acknowledgement exists:
  the kernel's event is one.

Design round 20261128-211446-f197 (sol, fable). Both found the kqueue event
sound subject to checks; sol held it until the XNU path was read (done, above).
The diff's review, round 20261128-212318-be8c (sol, fable), led to: the
caller's kqueue moved above 2, the helper watching its caller's exec too, and
tests that force their paths. From the design round: the kill before the close (fable), waiting on the event rather
than the pipe's end (both), the helper watching its caller's exit (sol), a
refused member identified by pid and start (fable's checks; sol asked for an
identity bound to the token, which macOS offers no public call for).

## Consequences

- The library and the helper must be of the same pin, as before; an older helper
  fails at `ctty helper` with EPROTONOSUPPORT.
- Each helper spawn makes one kqueue and one more pipe; the helper makes a
  kqueue too, so a child with no descriptor left fails the spawn at `the result
  pipe` with EMFILE, where version 3 ran it.
- Success is lost only if the caller's wait for the event fails after it let the
  helper go on: the program, which may have started, is killed.
- A caller that executes another program before the helper watches it, while
  another process holds the go pipe's write end, leaves the helper waiting for
  that process; so does a debugger that has taken the helper over from its caller.
- The wait for the greeting still ends only with the greeting or the result
  pipe's end: a helper that dies before greeting while a process another thread
  started holds the write end keeps the spawn waiting.
- A caller that reaps children it did not wait for (an ignored SIGCHLD) can lose
  the pid, as `trySpawn`'s contract already rules out.

To undo: revert the commit that adds this file.

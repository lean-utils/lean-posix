# 0013: `waitUnreaped` waits for a running child on a kqueue

Date: 2026-11-29 (item 4xdv4g)

## Context

The item asked for `waitid` with WEXITED|WNOWAIT: wait for a child's end and
leave it unreaped. On macOS 27.2 such a wait also returns a child that is
stopped (`CLD_STOPPED`) while no wait has taken the stop's report. The
reference (lean-zio's test C) therefore says a stopped child ended. With
WNOWAIT the report stays, so a loop that waits again returns at once, for as
long as the child is stopped. Seen with a C program that stops a child and calls
`waitid` three times; the test of `waitUnreaped` fails on a blocking `waitid`
alone.

Design round 20261129-051652-b0f5 (sol, hydrogen, fable): fable named the
report of a stopped child (golang/go#19314) and proposed a kqueue's
`NOTE_EXIT` for the wait.

## Decision

`waitid` with WNOHANG looks whether the child has ended, checking `si_code`. A
child still running is waited for by `EVFILT_PROC` `NOTE_EXIT` on a kqueue of
the call's own, then by a blocking `waitid`: XNU posts the event, and answers
ESRCH to a new watch, before the process is a zombie a wait finds
(`bsd/kern/kern_exit.c`, `proc_exit`: `proc_refdrain`, `proc_knote`, then
`p_stat = SZOMB`; read from apple-oss-distributions/xnu's `main`, not the
running kernel's source), so the watch loses no exit.

## Alternatives

- Take the stop's report (`waitid` WSTOPPED) and wait again: no descriptor, but
  a parent that watches its children's stops would not see that one.
- Return an error or a third result for a stopped child: the item asks for a
  wait for the end.

## Consequences

In a process that set SIGCHLD to SIG_IGN or SA_NOCLDWAIT the kernel reaps the
child (`sigaction` then reports SA_NOCLDWAIT; an ignore inherited across exec has
no such flag and leaves a zombie, seen on macOS 27.2), and a `waitid`
already blocked on it is woken only once no child is left (`proc_exit`,
`reap_child_locked`; a C program on macOS 27.2 with a second child alive did not
return from such a call). So after the watch, a process so set gets ECHILD with no
blocking `waitid`. This reads SIGCHLD's action then: one changed during the wait is
not handled.

Neither the exit status nor a stop's report is consumed. Waiting for a running
child takes a descriptor, so it can fail with EMFILE or another error of
`kqueue` or `kevent`.

To undo: revert the commit that added this record.

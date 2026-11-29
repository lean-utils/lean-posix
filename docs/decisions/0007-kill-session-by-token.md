# 0007: killSession signals each member by its audit token

Date: 2026-11-28 (item 4cxhy4)

## Context

`killSession` read a member's session with `getsid` and then killed it by pid. A
member that exited and whose pid another process took between the two calls would
have passed it the SIGKILL.

## Decision

Rounds 20261128-165203-476c (sol, fable), decided by the coordinator and the
models: a round watches the member's exit, takes its audit token, checks
`getsid` and signals by the token, with no fallback to a signal by pid; a member
whose token cannot be taken is listed again or reported refused; the test against
notifyd's session stays; ending a session is still not atomic. Duplicate pids of
one listing are dropped. Not chosen: accepting the window; a root-run fixture of
another uid.

How the errnos fall, settled in the implementation:

- The lookup's ESRCH and EAGAIN, and the signal's ESRCH: listed again. The exit
  is not waited for, as an ESRCH may be an exec's, the process living on.
- Any other errno of either, for a member still in the session: `refused`.
  Since item ybs2ri the lookup's EPERM is `refused` only when no token can be
  built for the member either (`0015-built-audit-token.md`).
- The signal's EPERM is first sent once more by the same token (below).
- macOS before 14.2: `killSession` says ENOSYS (78) before it signals anything.

Changed by item htczpn (2026-11-29, round 20261129-000501-655d, the coordinator
and the models): the token is taken first, then the exit is watched, then
`getsid` is checked and the signal sent. A signal by token that is sent means its
process held the pid from the lookup to the signal, so also when the watch was
made: the round waits for the process it signalled (as far as a token names one
process: `AuditToken`'s 32 bits of pid version). Not chosen: keeping the watch
first and stating the limit (below). The read of the member's start stays before
the token. `tests kill-faults` ends a process whose lookup, watch and signal of
the member come in another order; the reuse of the pid itself is not made to
happen in a test.

## What was found

Measured on macOS 27.2 arm64 (xnu-13432.41.4) with a C probe in the order of
2026-11-28 (watch, token, `getsid`, signal), the child executing itself 30 times
in a row:

- A signal by token that returned 0 ended the child in all of about 200 000
  sends; the watch, registered while the child execs, reported each exit.
- `proc_signal_with_audittoken` said EPERM for about 1 send in 10 000, of a live
  child of this process whose next token lookup succeeded. In 10 cases of 10 the
  same token, sent again at once, got ESRCH: the token was dead by then, so an
  exec is the likely cause, but why the kernel says EPERM was not read in any
  source, nor that a second send always says ESRCH. Without the second send such a
  member would be `refused` and left running.
- Lookups of a process on its way out (20 000 children killed) gave a token or,
  once no live process had the pid, ESRCH; never EPERM or EAGAIN.
- `/usr/bin/top`, setuid root, started by this user: the lookup said EPERM,
  while `kill` by pid with SIGKILL succeeded.

Since item dl6pfd (2026-11-29, round 20261129-000501-655d, the coordinator and
the models) the doc comments of `signalAuditToken` and `AuditToken` say that the
signal's EPERM may be an exec's, and `AuditToken`'s recipe for an unreaped child
sends the same token once more, as `killSession` does, before it gives up. Not
chosen: sending once more inside `signalAuditToken`. Not measured: whether a
send that said EPERM delivered anything; the recipe and `killSession` take it as
not sent, as the errno says.

Not verified: other macOS versions, Intel and Rosetta, root, a sandboxed caller,
the ENOSYS path.

## Consequences

- A member that runs a setuid program whose token macOS refuses (measured: `top`)
  is now `refused`, where a kill by pid ended it. Other setuid programs were not
  measured. Superseded by item ybs2ri (2026-11-29): such a member is signalled by
  a built token (`0015-built-audit-token.md`).
- A member that execs without a pause, or whose exit is held up while it gives no
  token or takes no signal, can use up the rounds and be reported in `left`; a
  round that sends no signal does not wait.
- Two EPERM in a row from the signal, or two refused lookups, of an execing
  member would report it `refused`; neither was seen, neither is ruled out. Since
  item ybs2ri two refused lookups lead to a built token instead.

Round 20261128-193012-7ac1 (sol, fable), the diff's review, led to: the signal's
EAGAIN is a refusal; the limit below on the wait; tests that fail where they
would have passed or hung.

- Until item htczpn (above) the watch was made before the token (the order
  decided then), so it held the process that had the pid then. Had the pid
  passed to another member before the token was taken, that member was signalled
  and not waited for; the next listing had it while it lived. A child it was
  forking when signalled could then be missed by a last listing. It needed the
  pid space to go round between two calls.

Since item hnqfnr a refused member is told apart by its pid and its start, so a
later member that reuses the pid is tried (`0008-exec-acknowledged.md`).

To undo: revert the commit that adds this file.

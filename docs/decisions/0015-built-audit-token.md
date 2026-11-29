# 0015: killSession builds a token for a member macOS refuses one

Date: 2026-11-29 (item ybs2ri)

## Context

Since `0007-kill-session-by-token.md` a member whose `task_name_for_pid` macOS
refuses, such as a setuid program this user started, was reported `refused` and
left running, where a signal by pid had ended it.

## Decision

The owner's (2026-11-28, round 20261129-003440-edfc; the trust in the
undocumented flavor and layout, 2026-11-29): when the lookup of a member's token
says EPERM, `killSession` reads the pid version with `proc_pidinfo` flavor 17
(`PROC_PIDUNIQIDENTIFIERINFO`) and builds the token, `val[5]` the pid, `val[7]`
that version, the other words 0. Everything after is as for a token taken
normally: the exit watch, then `getsid`, then SIGKILL by the token, a signal's
EPERM sent once more by it. A reply that is not 56 bytes leaves the member
`refused` with the lookup's EPERM. The token exists in `c/process.c` only:
`processAuditToken` builds none, and no caller gets one.

This amends 0005, which did not build a token, and 0007, which left this member
refused.

## Alternatives

Keeping such a member refused (the consumer loses control of it unless it acts on
`refused`), and signalling it by pid (a pid may be another process's by then).
Not chosen by the owner.

Order, from the queue review of 2026-11-29 (round 20261129-013607-b62b: sol,
hydrogen, fable): the version is read where the token is taken, before the watch
and `getsid`, so a built token that passes the check names the process checked or
a dead one, as a taken one does.

## What was found

- The declaration (`c/uniqid.h`) is copied from `bsd/sys/proc_info_private.h` of
  xnu-12377.121.6, read on 2026-11-29; macOS 27.2's own source was not read.
  There `proc_pidinfo` asks no same-user check for the flavor
  (`bsd/kern/proc_info.c`), fills it from `proc_pidversion`, and without an
  argument finds no zombie.
- `proc_find_audit_token` (`bsd/kern/kern_proc.c`) looks the process up by
  `val[5]` (`get_audit_token_pid`, `bsd/kern/kern_prot.c`) and compares `val[7]`
  with its pid version; the signal's permission is
  then asked of that process, as for any token.
- Measured by `lake test` on macOS 27.2 arm64 (xnu-13432.41.4): flavor 17 of
  this process and of a child holds the version their audit tokens hold in
  `val[7]` (`pidVersions`); a built token with the next version is ESRCH to the
  kernel (`killFaults`); `/usr/bin/top`, setuid root, as a child and as a
  grandchild of the leader, is refused its token and ended with its session
  (`setuidMember`).
- Not measured: `sudo`, `ps`, another macOS, Intel and Rosetta, root, a
  sandboxed caller.

## Consequences

- The build checks only that the declaration is 56 bytes with the version at 32,
  and the token eight words. That the running kernel agrees is seen by `lake
  test` alone, not by a consumer at run time. Should macOS change the reply's
  size, such a member is `refused` again; should it change a layout and keep the
  size, the built token is expected, not assured, to match no process (ESRCH),
  and the member to be listed in every round and end in `left`, after rounds that
  do not wait for it.
- A member macOS lets this process neither take a token of nor signal (another
  real user's) is still `refused`, with the signal's errno.

To undo: revert the commit that adds this file.

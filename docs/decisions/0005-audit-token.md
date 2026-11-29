# 0005: signalling a process by its audit token

Date: 2026-11-28 (item u7ijrz, for rr2's item 7vebdh)

## Context

`kill` names a process by pid, and a pid may be another process's by the time
the signal is sent. macOS has `proc_signal_with_audittoken`. The item asked for
a probe first, and for the API only if it passed: the kernel resolves a token to
one process atomically, an unsigned binary can get a token, and the behaviour
across exec is known.

## What was found

### Probe

A C probe on macOS 27.2 arm64 (xnu-13432.41.4), a binary with only the linker's
ad hoc signature (the same binary with the signature removed does not start on
arm64), disposable children and pipe acknowledgements, no timed waits:

- `task_name_for_pid` and `task_info(TASK_AUDIT_TOKEN)` give the token of this
  process, of a child, of a stopped child (the same token) and of the parent;
  they fail (kr 5) for pid 1, a zombie and a reaped pid.
- A live token's signal succeeds (0). Signal 0 and `NSIG` are EINVAL.
- A token with the pid version altered, sent with SIGKILL: ESRCH, and the child
  answers. With the euid field altered: accepted.
- A signal to pid 1 (a token built by hand for the probe): EPERM.
- A zombie's token: ESRCH (`kill(pid, 0)` says 0). A reaped child's: ESRCH.
- Across exec: the pid version changed; the old token, sent with SIGKILL, is
  ESRCH and the new program answers; a token taken again works.
- A token taken at once at the end of file of a close-on-exec pipe after a
  child's exec, and one taken as `posix_spawn` returns, worked in 3000 rounds
  of each.
- Pid reuse: pid 19200 came back after 72 291 forks (bound: 300 000); the old
  token, sent with SIGKILL, was ESRCH, the new process answered, and its own
  token ended it.
- `proc_pidinfo` flavor 17 gives the same pid version, but no public header
  declares it, and a token built from it would rest on the token's layout.
  Since item ybs2ri (2026-11-29) `killSession` builds such a token, for a member
  whose token macOS refuses and for nothing else
  (`0015-built-audit-token.md`).
- `kern.bootsessionuuid` is readable.

### Kernel source

Read in `xnu-12377.121.6`, the newest published; the running kernel's source was
not published.

- `psignal_by_audit_token` (`bsd/kern/proc_info.c`) finds the process by the
  token's pid and compares the pid version (`proc_find_audit_token`), records
  pid, unique id and pid version, asks the MAC policy, looks the process up
  again checking both (`proc_find_ident`), and holds that reference across
  `psignal`. The reference is to one process object, so the signal cannot reach
  another process.
- An exec makes a second process object and puts it under the pid only after the
  old one's references are drained (`proc_exec_switch_task`,
  `proc_refdrain_will_exec`).
- The switch replaces the old process object with the new one in the pid hash
  under the process list's lock (`phash_replace_locked` in
  `proc_exec_switch_task`, `bsd/kern/kern_exec.c`), so a live process in an exec
  stays findable by its pid. `getsid` asked 15.8 million times of a child that
  did nothing but exec never said ESRCH.
- The exec's close-on-exec descriptors are left out of the new process's table
  (`fdt_fork`) and closed in the old one's exit (`fdt_invalidate`).
  `__mac_execve` calls `ipc_task_enable` for the new task before it terminates
  the old one, so a pipe's end of file comes after the new program holds the pid
  with its new version and an open task port.
- A lookup that meets an exec can fail. In 15.8 million lookups of that child:
  `task_name_for_pid` refused (kr 5; never twice in a row), or `task_info` on
  the port it gave said `KERN_INVALID_ARGUMENT`, `MACH_SEND_INVALID_DEST` or
  `MIG_SERVER_DIED`. The comment at `ipc_task_enable` names one such window. The
  tests' child that execs 200 times in a row met it 4 times in 659 000 lookups.
- `proc_signal_with_audittoken` is in libproc from macOS 14.2
  (`xnu-10002.61.3`; not in 14.1's `xnu-10002.41.9`). The built object refers to
  it weakly (`nm -m`: `weak external _proc_signal_with_audittoken`).

Not verified: macOS below 27.2 (the ENOSYS path has not run), Intel and Rosetta,
a sandboxed caller, root, an exit watch across exec. The tests do not provoke a
signal's EPERM (the probe did).

## Choices

Round 20261128-174337-eba5 (design; sol, fable).

- Signals and errnos are `UInt32`, as everywhere in this library; the item's
  `Signal` and `Errno` name no type here. Options: `UInt32` | new types.
  Decided by sol and fable, both `UInt32`.
- `AuditToken` has no equality and no accessor, and its bytes are private.
  Options: none (sol) | `sameProcess` and `pid` (fable) | `BEq` (neither). The
  models split; the item asks for none, and either can be added later.
- The lookup's errno: after a failure, `getsid` tells a pid with no live process
  (ESRCH) from a live one, which is looked up once more and then reported EPERM,
  EAGAIN (the `task_info` results listed above, and `KERN_TERMINATED`) or EIO
  (any other, so that a lasting failure does not invite a retry; round
  20261128-175046-8bd8, the diff's review). That list is what macOS 27.2 showed,
  not known to be complete. EPERM takes two refusals: after one, with the other
  lookup failed otherwise, it is EAGAIN (round 20261128-180019-56ce). Options:
  this (fable) | one unspecific errno, no second lookup by
  pid (sol). The models split; ESRCH is what ends a caller's retaking of a
  child's token, so it is kept apart. `getsid` looks the pid up again, so the
  errno tells of the pid during the call, not of one instant of it.
- The call is weakly linked and `signalAuditToken` says ENOSYS where macOS lacks
  it, so no program stops loading on an older macOS (sol, fable). No fallback to
  a signal by pid.
- Persistence (a serialized form bound to the boot) is not added: the item lists
  three functions. Both models recommend adding it; it is proposed as its own
  item. Without it, a consumer that restarted takes the token by pid and checks
  the recorded start time before it signals.

To undo: revert the commit that adds this file.

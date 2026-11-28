/-!
# Processes: exec, killing a process, a group or a session, signals, audit tokens, start times, resources

Lean's `IO.Process` spawns and waits; it cannot become another program in the same
process, kill a process group or a session, put signals back to their defaults, or
signal a process by an identity a reused pid does not carry.
The numbers are macOS's: EPERM 1, ESRCH 3, EIO 5, EINVAL 22, EAGAIN 35, ENOSYS 78.
The C is `c/process.c`, which takes `struct proc_bsdinfo`, `struct rusage`,
`struct kevent`, `audit_token_t` and every constant from the SDK's headers; `execResume`'s is in `c/term.c`, beside the terminal
hand-over it protects.
-/

namespace Posix

/-- Becomes the command `argv` (looked up on `PATH`, `argv[0]` its name), in this
process with this environment. Should that fail it says why after `what` on
stderr, and returns. -/
@[extern "lean_posix_exec"]
opaque exec (argv : @& Array String) (what : @& String) : IO Unit

/-- Executes `path` as `path --resume`, in this process, with this environment;
returns only when that fails, with the errno. A terminal handed over
(`termCtl .handOver`, or one this build was started with and has not taken) goes to
the new program as `LEAN_POSIX_TERMIOS`, in an environment made for this exec: this
process's own is never changed. That environment is read from this process's during
the call, so no other thread may change it (`setenv`, `unsetenv`, `putenv`)
meanwhile.

`successorTakes` says that the program at `path` is built with a lean-posix whose
constructor takes a handed terminal and unblocks the signals: give it only for
such a program, as any other starts with those signals blocked and, unless it
unblocks them, cannot be ended by them. With it, and the terminal handed over
(`termCtl .handOver`; without a hand-over held it changes nothing), the signals that end a
process and come from outside the running code (SIGHUP, SIGINT, SIGQUIT,
SIGPIPE, SIGALRM, SIGTERM, SIGXCPU, SIGXFSZ, SIGVTALRM, SIGPROF, SIGUSR1,
SIGUSR2; never a fault's) are blocked in this thread across the `execv`, and one
another thread is given meanwhile, its action the default or
`installHandlers`'s, is sent on to this thread: it stays pending until the new
program has taken the terminal. An ignored one, and one the program handles
itself, keep their actions, as does one this thread had blocked before the call.
Not covered, the signal then lost, and the terminal perhaps left halfway by its
handler: one given to another thread that the `execv` ends before that thread has
sent it on, or, for one this thread had blocked, before it has ended the process.
When the `execv` fails, the actions and this thread's mask are put back as they
were and the hand-over is dropped (`dropHanded`'s effect, on one another thread
made meanwhile too; without `successorTakes` it stays held), before a pending signal is delivered. With the hand-over, when
`installHandlers`'s handler is already ending the process on another thread, this
call ends it, the screen left, with no `execv`. No other thread may set those
signals' actions during the call: putting them back would undo it. The C is
`lean_posix_exec_resume` in `c/term.c`. -/
@[extern "lean_posix_exec_resume"]
opaque execResume (path : @& String) (successorTakes : Bool := false) : IO UInt32

/-- SIGKILL to `pid`; `pid` negative is a process group. -/
@[extern "lean_posix_kill_now"]
opaque killNow (pid : Int32) : IO Unit

/-- Sends signal `sig` to `pid` (`pid` below -1 is the process group `-pid`, 0 the
caller's group, -1 every process the caller may signal, as macOS's `kill(2)` says;
`sig` 0 only checks that the process can be signalled): 0 when it was sent,
or the errno: ESRCH (3) when no process has that pid; EPERM (1) when it is not the
caller's to signal; EINVAL (22) for no such signal. A child that exited and is not
reaped yet still has its pid: the signal is "sent" (0) and does nothing (measured on
macOS 27), so ESRCH means the pid is free, and may already be another process's. -/
@[extern "lean_posix_kill"]
opaque kill (pid : Int32) (sig : UInt32) : IO UInt32

/-- SIGALRM after `seconds`, or none with zero. Its default ends the process. -/
@[extern "lean_posix_alarm"]
opaque alarm (seconds : UInt32) : IO Unit

/-- The defaults of SIGHUP, SIGINT, SIGQUIT, SIGPIPE, SIGTERM and SIGTSTP, for a child
before it executes its command: an ignored signal survives exec, Lean ignores SIGPIPE,
and `termCtl .installHandlers` ignores SIGTSTP. -/
@[extern "lean_posix_default_signals"]
opaque defaultSignals : IO Unit

/-- The default of SIGPIPE alone, for a process about to execute another program in
its place that keeps every other signal as its parent gave it: Lean ignores SIGPIPE
in every program it builds, and an ignored signal survives exec, while a signal its
parent ignored, such as SIGINT and SIGQUIT in a shell's `&` job, stays ignored. -/
@[extern "lean_posix_default_pipe"]
opaque defaultPipe : IO Unit

/-- When process `pid` started, in microseconds since the Unix epoch, as macOS's
`proc_pidinfo` (`PROC_PIDTBSDINFO`) gives it, with the high bit clear; or the high
bit or-ed with the errno when it cannot be read (ESRCH: no live process has that
pid). `processStart` gives the two apart. -/
@[extern "lean_posix_process_start_raw"]
private opaque processStartRaw (pid : UInt32) : IO UInt64

/-- When process `pid` started, in microseconds since the Unix epoch: a process and
the pid it holds are told from a later one that took the pid by this, as two
processes that held one pid in turn started at different times. The time is set
once, when the process is made, and does not follow the clock after. The errno
when it cannot be read: ESRCH (3) when no live process has the pid, a process that
exited and is not reaped yet included (measured on macOS 27); another one, such as
EPERM, says nothing of whether it lives. -/
def processStart (pid : UInt32) : IO (Except UInt32 Nat) := do
  let r ← processStartRaw pid
  return if r &&& ((1 : UInt64) <<< 63) == 0 then .ok r.toNat else .error (r &&& 0xffffffff).toUInt32

@[extern "lean_posix_session_members"]
private opaque sessionMembersRaw (sid : UInt32) : IO (Except UInt32 (Array UInt32))

/-- The pids of the live processes whose session is `sid` (`getsid`), the caller
excluded, from one pass over `proc_listallpids`: a process made or ended during
the pass may be missed or listed. A process that exited and is not reaped yet is
no member (macOS's `getsid` says ESRCH for it, measured on macOS 27). A session
outlives its leader: its other processes keep it, and macOS gives no new process
a pid that is still a live session's id. The errno when the listing fails, or
EINVAL (22) for `sid` 0 or above 2^31-1. -/
def sessionMembers (sid : UInt32) : IO (Except UInt32 (Array UInt32)) :=
  sessionMembersRaw sid

@[extern "lean_posix_kill_session_raw"]
private opaque killSessionRaw (sid rounds : UInt32) : IO (Except UInt32 (UInt32 × Array UInt64 × Array UInt32))

/-- What `killSession` did and left. It ended the session when both arrays are
empty. -/
structure SessionKill where
  /-- How many processes SIGKILL was sent to. -/
  killed : Nat
  /-- Members SIGKILL could not be sent to, each with the errno (EPERM, 1, for a
  process not the caller's to signal); not tried again. -/
  refused : Array (UInt32 × UInt32)
  /-- Members still there after the last round, `refused` aside: some process of
  the session made new ones faster than the rounds ended them. -/
  left : Array UInt32
  deriving Repr, BEq

/-- Ends every process of session `sid`, as macOS has no `pkill -s`. In rounds,
at most `rounds` of them: each lists the members (`sessionMembers`), watches each
one's exit (kqueue `NOTE_EXIT`), reads its session again and sends it SIGKILL,
then blocks until every process it killed has exited, so the next round sees
what they forked before they died. It ends when a round finds no member left to
kill. A process SIGKILL cannot end at once (one in an uninterruptible wait in the
kernel) keeps the call blocked until it exits: a caller that needs a deadline
calls this on a thread of its own. Members that exit meanwhile, zombies and an
exited leader are no trouble: the session's processes are found by their
session id.

Not atomic: a member that exits and whose pid another process takes between the
second `getsid` and the `kill` gets the signal instead, as macOS signals by pid
only; that needs the whole pid space to wrap around in that window.

The errno when listing or watching fails (some members may be killed by then),
or EINVAL (22) for `sid` 0 or 1 (launchd's), above 2^31-1, or the caller's own
session, which it would end. -/
def killSession (sid : UInt32) (rounds : UInt32 := 100) : IO (Except UInt32 SessionKill) := do
  return (← killSessionRaw sid rounds).map fun (killed, refused, left) =>
    { killed := killed.toNat, refused := refused.map fun (r : UInt64) => (r.toUInt32, (r >>> 32).toUInt32), left }

/-- A process's audit token, the kernel's name for one run of one program in one
process: of its fields, macOS compares the pid and the pid version, which a fork
gives anew and every exec changes (a counter of 32 bits for the whole system,
from the boot on, that goes round after 2^32 of them: a token kept that long could
match a later process with its pid). Only `selfAuditToken` and `processAuditToken`
make one.

What it is and is not:

- An identity, not an authority: holding a token permits nothing, and a signal by
  token is permitted as one by pid is.
- One process: not its process group, not its session, not its children. Ending
  a session by tokens would be no more atomic than `killSession` is: members fork
  or leave between the listing and the signals, and a session id that was freed
  and taken again names the wrong session.
- Dead after the process execs: a signal by it is then ESRCH though the process
  lives on. A program may exec at any time (a shell script's `exec`, `env`,
  macOS's own `/bin/sh`), so take the token when the program meant is known to
  run, and read ESRCH as "that run is gone", not as "the process has ended".
- Of this boot: pid versions start again with the next one. A token has no
  serialized form here; one that is kept across a reboot would need the boot's
  identity (`kern.bootsessionuuid`) beside it.

Who takes it. After `trySpawn` returns, the parent: the child runs the program
spawned by then, with `ctty` or `record` too, whose record is written before that
program's exec and so can carry no token. The library stores none. After a
process execs again (`execResume`), the new program takes its own
(`selfAuditToken`) and hands it to whoever holds the old one, or its parent takes
it by pid once the new program has said it runs.

By pid. Taking a token by pid is itself by pid, and may name a process that took
the pid. Take the token, then check by pid that the process is the one meant (its
`processStart`, which an exec keeps, and its session), then signal by that token.
When the check passes, the signal reaches the process checked or none: a token
taken from an earlier holder of the pid is dead, as that one was gone before the
checked one had the pid. A child of this process that is not reaped keeps its pid and needs
no check (with SIGCHLD not ignored, no SA_NOCLDWAIT, and no other wait that may
reap it). For such a child, an ESRCH from `signalAuditToken` is followed by
taking the token again and signalling by it, and an EAGAIN of that lookup by the
lookup again, at once. That ends when a signal is sent, at any other errno of the
lookup (ESRCH: the child has exited; EPERM; EIO) and at any errno of the signal but
ESRCH; a caller that watches for the child's exit ends it on that too. -/
structure AuditToken where
  private mk ::
  private raw : ByteArray

@[extern "lean_posix_self_audit_token"]
private opaque selfAuditTokenRaw : IO (Except UInt32 ByteArray)

@[extern "lean_posix_process_audit_token"]
private opaque processAuditTokenRaw (pid : UInt32) : IO (Except UInt32 ByteArray)

@[extern "lean_posix_signal_audit_token"]
private opaque signalAuditTokenRaw (token : @& ByteArray) (sig : UInt32) : IO UInt32

/-- This process's audit token (`task_info`, `TASK_AUDIT_TOKEN`), good until it
execs; a child it forks has another. EIO should macOS refuse it. -/
def selfAuditToken : IO (Except UInt32 AuditToken) :=
  return (← selfAuditTokenRaw).map AuditToken.mk

/-- The audit token of the process that has pid `pid` during the call
(`task_name_for_pid`, then `task_info`), for this process or one of the same
effective and real user (root: any, by the source, not measured), no entitlement
or signature needed beyond what runs the program. The errno otherwise:

- ESRCH (3): the lookup failed and no live process had the pid when `getsid` was
  asked after it; one that exited and is not reaped yet is not live, though it
  still holds the pid.
- EPERM (1): a live process whose token macOS refused this one both times: another
  user's, such as a child that executed a setuid program (which leaves no way to
  it by token), or, by the source, one a sandbox denies. macOS may refuse a
  lookup that meets an exec in the same way; two such refusals in a row were not
  seen in 15.8 million lookups of a child that did nothing but exec, and are not
  ruled out.
- EAGAIN (35): the process has the pid but gave no token: an exec was under way
  (seen 4 times in 659 000 lookups of such a child), or, not seen, an exit.
  Taken again once the exec is done, or never once the process has exited (ESRCH).
- EINVAL (22): `pid` 0 or above 2^31-1. EIO (5): another failure of Mach's.

A lookup that fails on a pid that has a live process is made once more before it
is reported, for one that met the pid passing to its next owner. -/
def processAuditToken (pid : UInt32) : IO (Except UInt32 AuditToken) :=
  return (← processAuditTokenRaw pid).map AuditToken.mk

/-- Sends signal `sig` to the process `token` names, and to no other with another
pid or pid version (`AuditToken`: how far the version goes;
`proc_signal_with_audittoken`); never by pid, whatever the failure. The errno when
it was not sent:

- ESRCH (3): no live process runs the program the token was taken from: it
  exited (reaped or not), it execs or has exec'd (`AuditToken`: the process may
  live on).
- EPERM (1): the process is not this one's to signal.
- EINVAL (22): `sig` 0 or no signal. There is no check by signal 0, unlike
  `kill`'s.
- ENOSYS (78): macOS before 14.2, which lacks the call.

A signal sent is no word on its effect: wait for the exit to know of it. One sent
while the process execs may reach the new program or be refused, but reaches no
other process: the kernel looks the pid up, compares the pid version, and holds
that process while it delivers. That is XNU's `psignal_by_audit_token` as read
in xnu-12377.121.6; the source of macOS 27's kernel was not published, and there
it is measured only (`docs/decisions/0005-audit-token.md`). -/
def signalAuditToken (token : AuditToken) (sig : UInt32) : IO (Except UInt32 Unit) := do
  let e ← signalAuditTokenRaw token.raw sig
  return if e == 0 then .ok () else .error e

/-- The process's peak resident set, in bytes, as macOS's `getrusage` gives it. -/
@[extern "lean_posix_peak_rss"]
opaque peakRss : IO USize

end Posix

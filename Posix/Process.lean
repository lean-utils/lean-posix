/-!
# Processes: exec, killing a process, a group or a session, signals, identities, audit tokens, start times, resources

Lean's `IO.Process` spawns and waits, and its `Child.kill` sends SIGKILL or SIGTERM
to the group of a child it started with `setsid`; it cannot become another program in the same
process, signal any other process group or a session, put this process's signals
back to their defaults, or signal a process by an identity a reused pid does not
carry.
The numbers are macOS's: EPERM 1, ESRCH 3, EIO 5, EINVAL 22, EAGAIN 35, ENOSYS 78.
The C is `c/process.c`, which takes `struct proc_bsdinfo`, `struct rusage`,
`struct rusage_info_v0`, `struct kevent`, `audit_token_t` and every constant from the SDK's headers; `execResume`'s is in `c/term.c`, beside the terminal
hand-over it protects.
-/

namespace Posix

/-- Becomes the command `argv` (looked up on `PATH`, `argv[0]` its name), in this
process with this environment. Should that fail it says why after `what` on
stderr, and returns. So it does, with no `execvp`, for an empty `argv`, which names
no command, and for a word of `argv` with a NUL byte, at which the program would
get it cut (both EINVAL), and when there is no memory for the array `execvp` takes
(ENOMEM). `what` is only the message's start, never refused: it is printed up to
its first NUL byte, if it holds one. -/
@[extern "lean_posix_exec"]
opaque exec (argv : @& Array String) (what : @& String) : IO Unit

/-- Executes `path` as `path --resume`, in this process, with this environment;
returns only when that fails, with the errno. A `path` with a NUL byte fails so
with EINVAL (22), nothing executed and no signal's action or mask changed; with
`successorTakes` the hand-over is dropped, as after a failed `execv`, but another
process's (below). A terminal handed over
(`termCtl .handOver`, or one this build was started with and has not taken) goes to
the new program as `LEAN_POSIX_TERMIOS`, in an environment made for this exec: this
process's own is never changed. That environment is read from this process's during
the call, so no other thread may change it (`setenv`, `unsetenv`, `putenv`)
meanwhile.

Another process's hand-over is one held that names a pid other than this one's:
one this build was started with (a child that inherited the variable) and neither
took nor replaced, or one a parent held across a `fork`. For it `successorTakes` changes nothing: it is passed on, no
signal blocked or sent on, and stays held when the exec fails, as the program at
`path` holds it for `takeHanded` and unblocks nothing.

`successorTakes` says that the program at `path` is built with a lean-posix whose
constructor takes a handed terminal and unblocks the signals: give it only for
such a program, as any other starts with those signals blocked and, unless it
unblocks them, cannot be ended by them. With it, and the terminal handed over
(`termCtl .handOver`; without a hand-over held, or with another process's, it
changes nothing), the signals that end a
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

/-- SIGKILL to the process `pid`, or, `pid` below -1, to the process group `-pid`:
`kill`'s result and refusals with `sig` 9. 0 when it was sent, or the errno. -/
@[extern "lean_posix_kill_now"]
opaque killNow (pid : Int32) : IO UInt32

/-- Sends signal `sig` to the process `pid`, or, `pid` below -1, to the process
group `-pid` (`sig` 0 only checks that it can be signalled): 0 when it was sent,
or the errno: ESRCH (3) when no process has that pid; EPERM (1) when it is not the
caller's to signal; EINVAL (22) for no such signal, and for `pid` 0, -1 and
-2^31, which are refused with nothing signalled. To macOS's `kill(2)` 0 is the
caller's group and -1 every process the caller may signal, which a number gone
wrong (a sentinel 0xFFFFFFFF as an `Int32` is -1) would name by accident; there
is no call here that signals either. Every other negative number is taken as a
group, one from a wrong conversion too. A child that exited and is not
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
the pid it holds are told from a later one that took the pid by this, while the
clock only goes forward. The time is set once, when the process is made, and
does not follow the clock after; but it is read from the clock, so a clock set
back can give a later process that holds the pid the same one: `processIdentity`
cannot be repeated so. The errno
when it cannot be read: ESRCH (3) when no live process has the pid, a process that
exited and is not reaped yet included (measured on macOS 27); another one, such as
EPERM, says nothing of whether it lives. -/
def processStart (pid : UInt32) : IO (Except UInt32 Nat) := do
  let r ← processStartRaw pid
  return if r &&& ((1 : UInt64) <<< 63) == 0 then .ok r.toNat else .error (r &&& 0xffffffff).toUInt32

/-- A process's identity: the boot it runs in, its pid and when it started on the
kernel's absolute time, which no clock step changes and which starts again with
each boot. A fork gives the child its own; an exec keeps it; a process that
exited and is not reaped yet still has it (measured on macOS 27). It is
compared for equality only: `startAbstime` orders nothing across boots, and its
unit is the kernel's. It assumes that no two processes of one boot get the same
pid and start (the pid space would have to go round within one tick). It is
data, not authority, and may be stored and made again from what was stored
(`SpawnRecord.parse`); `killSession` trusts whoever gives it one. -/
structure ProcessIdentity where
  /-- The boot session's UUID (`kern.bootsessionuuid`). -/
  boot : String
  pid : UInt32
  /-- `ri_proc_start_abstime` of `proc_pid_rusage`. -/
  startAbstime : UInt64
  deriving DecidableEq, Repr

@[extern "lean_posix_boot_session_raw"]
private opaque bootSessionRaw : IO (Except UInt32 String)

@[extern "lean_posix_start_abstime_raw"]
private opaque startAbstimeRaw (pid : UInt32) : IO (Except UInt32 UInt64)

/-- The identity of the process that has pid `pid` during the call. It names the
process meant only while the caller knows that pid to be its: its own, or a
child's it has not reaped (with `AuditToken`'s conditions on that). The errno
otherwise: ESRCH (3) when no process holds the pid, one reaped included (one
still being made also says it); EPERM (1) for another effective user's process,
launchd included (measured), and so a child that executed a setuid program (read
in XNU's source, not measured); EINVAL (22) for
`pid` 0 or above 2^31-1; or what reading the boot's UUID failed with. -/
def processIdentity (pid : UInt32) : IO (Except UInt32 ProcessIdentity) := do
  if pid == 0 || pid > 0x7fffffff then return .error 22
  match ← bootSessionRaw with
  | .error e => return .error e
  | .ok boot => return (← startAbstimeRaw pid).map fun start => { boot, pid, startAbstime := start }

/-- The line a `record` spawn writes (`trySpawn`), by its format. -/
inductive SpawnRecord where
  /-- `lpr3 PID SID BOOT ABSTIME`: the child's identity and its session. -/
  | identity (process : ProcessIdentity) (sid : UInt32)
  /-- `PID SID START`, which the helper of protocol version 2 wrote: the start in
  microseconds since the epoch, to be compared with `processStart`. It has no
  identity, and none is to be made up for it from the process that has the pid
  now. -/
  | startTime (pid sid : UInt32) (startUs : Nat)
  deriving DecidableEq, Repr

/-- The identity `killSession` takes, for a record of a child that leads its
session (`setsid`); none for one in another's session, and none for a
`startTime` record. -/
def SpawnRecord.sessionLeader? : SpawnRecord → Option ProcessIdentity
  | .identity process sid => if process.pid = sid then some process else none
  | .startTime .. => none

/-- `s` as a decimal number of at most `max`: ASCII digits only, no leading
zero. -/
private def decimal? (max : Nat) (s : String) : Option Nat :=
  let c := s.toList
  if c.isEmpty || !c.all Char.isDigit || (c.length > 1 && c.head? == some '0') then none
  else s.toNat?.filter (· ≤ max)

/-- A pid or session id: 1 to 2^31-1. -/
private def id? (s : String) : Option UInt32 := do
  let n ← decimal? 0x7fffffff s
  if n == 0 then none else some n.toUInt32

/-- Whether `s` has a UUID's form: 36 characters, hex digits but for the `-` at
8, 13, 18 and 23. -/
private def isUUID (s : String) : Bool :=
  let c := s.toList
  c.length == 36 && c.zipIdx.all fun (x, i) =>
    if i == 8 || i == 13 || i == 18 || i == 23 then x == '-'
    else x.isDigit || ('A' ≤ x && x ≤ 'F') || ('a' ≤ x && x ≤ 'f')

/-- A record file's text as a record: one whole line, ended by its newline (a
failed or killed write may leave the start of one, which is none), in one of the
two formats; none for anything else. It assumes the file held nothing where the
line was written: a write cut short over an older line may leave a mix of both
that reads as a record. -/
def SpawnRecord.parse (text : String) : Option SpawnRecord := do
  guard (text.endsWith "\n")
  match (text.dropEnd 1).toString.splitOn " " with
  | ["lpr3", pid, sid, boot, start] =>
    guard (isUUID boot)
    let pid ← id? pid
    let sid ← id? sid
    let start ← decimal? 0xffffffffffffffff start
    some (.identity { boot, pid, startAbstime := start.toUInt64 } sid)
  | [pid, sid, start] =>
    let pid ← id? pid
    let sid ← id? sid
    let start ← decimal? 0xffffffffffffffff start
    some (.startTime pid sid start)
  | _ => none

@[extern "lean_posix_session_members"]
private opaque sessionMembersRaw (sid : UInt32) : IO (Except UInt32 (Array UInt32))

/-- The pids of the live processes whose session is `sid` (`getsid`), the caller
excluded, from one pass over `proc_listallpids`: a process made or ended during
the pass may be missed or listed; each pid is listed once. A process that exited and is not reaped yet is
no member (macOS's `getsid` says ESRCH for it, measured on macOS 27). A session
outlives its leader: its other processes keep it, and macOS gives no new process
a pid that is still a live session's id (`docs/decisions/0006-process-identity.md`:
read in XNU's published source). The errno when the listing fails, EIO (5) when
it gives no pid and no errno (a failed listing is not an empty session), or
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
  /-- Members SIGKILL was not sent to, each with the errno of taking its audit
  token (`processAuditToken`'s) or of the signal (`signalAuditToken`'s), ESRCH
  and the lookup's EAGAIN aside, and a lookup's EPERM aside when a token could be
  built (`killSession`); that process is not tried again. A later member
  that takes its pid, told from it by when it started (`processStart`'s time,
  with that doc's limit on a clock set back), is another: it is tried, may be in
  `left`, and may be listed here a second time under the same pid (as may one
  that took the pid between the read of that start and the refused call). EPERM (1) is a member the
  caller may not signal, or one whose token macOS refuses this process and whose
  pid version it does not give either. -/
  refused : Array (UInt32 × UInt32)
  /-- Members still there after the last round, `refused` aside: some process of
  the session made new ones faster than the rounds ended them, or a member gave
  no token or took no signal in any round that listed it (it execs again and
  again, or its exit is held up). -/
  left : Array UInt32
  deriving Repr, BEq

/-- Why `killSession` ended nothing, or stopped. -/
inductive SessionKillError where
  /-- The identity is of another boot: its session is gone, and whatever has its
  number now is not it. Nothing was signalled. -/
  | otherBoot
  /-- Another process than the identity's holds the pid that is the session's id.
  When the identity was the leader's, its session is gone: the pid is given again
  only after. Nothing was signalled. -/
  | otherLeader
  /-- Whether the process that holds that pid is the leader cannot be told, the
  read of its start having failed with this errno, not ESRCH: EPERM (1) when it
  is another effective user's, the leader itself once it executed a setuid
  program such as `sudo` included. Nothing was signalled. -/
  | leaderUnreadable (errno : UInt32)
  /-- EINVAL (22) for a session no caller may name; ENOSYS (78) on macOS before
  14.2, which cannot signal by audit token, nothing signalled; or reading the
  boot's UUID, listing, watching or reading a member's start failed, some members
  perhaps killed by then. -/
  | errno (errno : UInt32)
  deriving DecidableEq, Repr

/-- Why the session of `leader` is not to be ended, if so, in boot `boot`, with
`start` what reading the start of the process that holds `leader.pid` gave. -/
private def leaderRefusal (leader : ProcessIdentity) (boot : String) (start : Except UInt32 UInt64) :
    Option SessionKillError :=
  if leader.boot = boot then
    match start with
    | .ok s => if s = leader.startAbstime then none else some .otherLeader
    | .error e => if e = 3 then none else some (.leaderUnreadable e)
  else some .otherBoot

/-- The session goes on to be ended exactly when the identity is of this boot and
the process holding its pid is the leader, or the read said ESRCH (3, no process
holds it). That what the kernel said still holds afterwards is not claimed. -/
private theorem leaderRefusal_none (leader : ProcessIdentity) (boot : String) (start : Except UInt32 UInt64) :
    leaderRefusal leader boot start = none ↔
      leader.boot = boot ∧ (start = .ok leader.startAbstime ∨ start = .error 3) := by
  unfold leaderRefusal
  by_cases h : leader.boot = boot
  · cases start <;> simp [h]
  · simp [h]

/-- Ends every process of the session `leader` leads or led, its id `leader.pid`,
as macOS has no `pkill -s`.

First, once, it checks the leader: the identity must be of this boot, and the
process that holds `leader.pid` must be `leader` (alive, or exited and not reaped)
or there must be none; a leader that is gone leaves its session to the members
that remain, which are ended. Otherwise nothing is signalled
(`SessionKillError`). A session whose leader this process may not read (another
effective user's) is therefore not ended at all, this user's members included.

Then, in rounds, at most `rounds` of them: each lists the members
(`sessionMembers`), and for each one reads when it started (`sysctl`'s
`KERN_PROC_PID`), takes its audit token, watches its exit (kqueue `NOTE_EXIT`),
reads its session again and sends it SIGKILL by that token
(`signalAuditToken`), never by pid; then it blocks until every process it sent
the signal to has exited, so the next round sees what they forked before they
died. The exit watched is that of the process signalled: the token was taken
first, and a signal by it that is sent finds its process still holding the pid
(`AuditToken`, whose 32 bits of pid version bound this too).
It ends when a listing finds no member left but the refused ones, or after
the last round. A refused one is told by its pid and when it started, so a later
process with that pid is no refused one.

A member whose token macOS refuses with EPERM, as one running a setuid program
(measured: `/usr/bin/top`, setuid root), is signalled by a token the call builds
from the pid and the pid version (`proc_pidinfo` flavor 17,
`PROC_PIDUNIQIDENTIFIERINFO`), in the same order and with the same rules; when
`proc_pidinfo` gives anything but that flavor's size, it stays refused. No public
header declares the flavor, and where a token holds the two is not in the type:
macOS may change either. `lake test` checks on the macOS it runs on the size and
the two words this uses; at run time only the size is checked. The kernel signals
only a process whose pid and version match the token's, so a changed layout is
expected, not assured, to leave such a member in `left` or `refused` rather than
to end another. Both are trusted for this alone
(`docs/decisions/0015-built-audit-token.md`); `processAuditToken` builds none.

A member that gives no token because it is exiting or in an exec
(ESRCH, EAGAIN), or whose token is dead by the signal (it exec'd meanwhile), is
listed again by the next round; a round counts among `rounds` also when it sent
no signal, and then does not wait. A member whose token is refused and cannot be
built, or whose signal is refused, is in `refused`; a signal that says EPERM is first sent once more by the same
token, as one to an execing child was seen to say it (macOS 27.2,
`docs/decisions/0007-kill-session-by-token.md`; two such in a row are not ruled
out: such a member is then in `refused` though it could be killed). A
process SIGKILL cannot end at once (one in
an uninterruptible wait in the kernel) keeps the call blocked until it exits: a
caller that needs a deadline calls this on a thread of its own. Members that exit
meanwhile, zombies and an exited leader are no trouble: the session's processes
are found by their session id.

What the check does not cover. While any process of the session is left, a zombie
too, its id is no new process's pid (`sessionMembers`). So these need the session
to have emptied, and the pid space to go round to its number and a new session to
be made with it:

- after the check, before a round: that session's processes are ended;
- between two rounds: the same;
- before the check, when that later session's leader is gone too: it cannot be
  told from the session of a gone `leader`, and its processes are ended.

A caller whose own child leads the session, and who leaves it unreaped until this
returns, is exposed to none of the three.

A member that exits and whose pid another process takes before the signal does
not pass it the signal: the token was taken before the session was read again, so
it names a process that was found in the session, or a dead one (`AuditToken`,
whose 32 bits of pid version bound this). Ending the session is still not atomic:
members fork or leave it between a listing and the signals, and one that leaves
it (`setsid`) after its session was read is signalled all the same.

`.errno` 22 (EINVAL) for a session id 0 or 1 (launchd's), above 2^31-1, or the
caller's own session, which it would end (said once the leader check passed). -/
def killSession (leader : ProcessIdentity) (rounds : UInt32 := 100) : IO (Except SessionKillError SessionKill) := do
  let sid := leader.pid
  if sid ≤ 1 || sid > 0x7fffffff then return .error (.errno 22)
  match ← bootSessionRaw with
  | .error e => return .error (.errno e)
  | .ok boot =>
    -- Before the read of the pid: another boot's record names no process here.
    if leader.boot ≠ boot then return .error .otherBoot
    if let some why := leaderRefusal leader boot (← startAbstimeRaw sid) then return .error why
    match ← killSessionRaw sid rounds with
    | .error e => return .error (.errno e)
    | .ok (killed, refused, left) =>
      return .ok { killed := killed.toNat, refused := refused.map fun (r : UInt64) => (r.toUInt32, (r >>> 32).toUInt32), left }

/-- A process's audit token, the kernel's name for one run of one program in one
process: of its fields, macOS compares the pid and the pid version, which a fork
gives anew and every exec changes (a counter of 32 bits for the whole system,
from the boot on, that goes round after 2^32 of them: a token kept that long could
match a later process with its pid). Only `selfAuditToken` and `processAuditToken`
make one (`killSession` builds one of its own for a member macOS refuses it, which
no caller gets).

What it is and is not:

- An identity, not an authority: holding a token permits nothing, and a signal by
  token is permitted as one by pid is.
- One process: not its process group, not its session, not its children.
  `killSession`, which signals each member by token, is not atomic for that:
  members fork or leave between the listing and the signals, and a session id that
  was freed and taken again names the wrong session.
- Dead after the process execs: a signal by it is then ESRCH though the process
  lives on (one that meets the exec may say EPERM: `signalAuditToken`). A program
  may exec at any time (a shell script's `exec`, `env`, macOS's own `/bin/sh`),
  so take the token when the program meant is known to run, and read ESRCH as
  "that run is gone", not as "the process has ended".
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
checked one had the pid. A child of this process that is not reaped keeps its pid
and needs no check (with SIGCHLD not ignored, no SA_NOCLDWAIT, and no other wait
that may reap it). For such a child, an ESRCH from `signalAuditToken` is followed
by taking the token again and signalling by it, and an EAGAIN of that lookup by
the lookup again, at once. An EPERM from the signal may be an exec's too
(`signalAuditToken`): the same token is then sent once more, at once. This ends
when a signal is sent, at any other errno of the lookup (ESRCH: the child has
exited; EPERM; EIO), when that second send says EPERM too, and at any errno of the
signal but ESRCH and EPERM; a caller that watches for the child's exit ends it on
that too. A child that execs without a pause can keep it going. Two EPERM in a row
from one token of an execing child were not seen and are not ruled out: the caller
would then give up on a child it may signal. -/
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
  user's, such as a child that executed a setuid program (to which this function
  gives no token; `killSession` signals such a member by one it builds, seen to
  end `top`), or, by the source, one a sandbox denies. macOS may refuse a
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
- EPERM (1): the process is not this one's to signal; or it is, and macOS said so
  all the same, so one EPERM does not tell which. The latter was seen on macOS
  27.2 arm64, about once in 10 000 sends to a child of the caller that executed
  itself again and again, the next lookup of its token succeeding; in 10 cases of
  10 the same token, sent again at once, said ESRCH, so the send had likely met an
  exec. The cause was read in no kernel source, and neither that a second send
  says ESRCH nor that two EPERM do not come in a row is assured
  (`docs/decisions/0007-kill-session-by-token.md`; `AuditToken` says what to do
  for an unreaped child).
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

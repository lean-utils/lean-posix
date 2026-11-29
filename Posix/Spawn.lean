import Posix.Fd

/-!
# Spawning a program that says whether its exec failed

`spawn` starts the program with `posix_spawn`, which on macOS returns the exec's
own errno: when the exec fails, no child is left, and the failure comes back as a
value, its stage and errno. Lean's `IO.Process.spawn`, on this repository's
toolchain (leanprover/lean4:nightly-2026-11-19, libuv's `uv_spawn` since
https://github.com/leanprover/lean4/pull/16418), throws when the program cannot
be started (a file the system cannot run directly it gives to `/bin/sh`), and its
child inherits no descriptor beyond 0, 1 and 2 and starts with every signal at
its default and none blocked; it has no `ctty`, `keep` or `record`. Before that
change it forked, and a child whose `execvp` failed printed "could not execute
external process" and exited 255
(nightly-2026-10-25's `src/runtime/process.cpp`), like a program that ran and
died at once.

No `fork`: every Lean program has threads, and on macOS `fork` runs libSystem's
atfork handlers in the child before its own code; with other threads inside
libnotify's first calls, children were killed by SIGKILL inside `fork` itself
(item tuvst2, `lake exe spawnstress`). The parent builds everything first: the
program's paths from PATH, as `execvp` would try them (an empty entry is the
current directory; with no PATH, `/usr/bin:/bin`), and its environment, and
tries each path with `posix_spawn`: one that gives ENOENT or ENOTDIR is passed
by, and for a name looked up on PATH so is one that gives ELOOP or ENAMETOOLONG.
Unlike `execvp`, a file the kernel will not execute (ENOEXEC, a script with no
`#!`) is not run through `/bin/sh`: it is a failed exec.

macOS's `posix_spawn` has `POSIX_SPAWN_SETSID` but no attribute for a
controlling terminal, so a spawn with `ctty` starts the helper `lean-posix-ctty`
(`helper/ctty.c`, the Lake target of that name, with the protocol in its
header), which does `setsid`, `ioctl(TIOCSCTTY)` and the `execve`s, and reports
a failure through a pipe (`docs/decisions/0001-ctty-helper.md`). That the exec
happened the parent learns from the kernel: it watches the helper for
`NOTE_EXEC` on a kqueue and only then lets it execute, through a second pipe, so
a helper that dies before its exec fails the spawn
(`docs/decisions/0008-exec-acknowledged.md`). A spawn with `record` goes through it
too: no code of the caller's runs in a `posix_spawn` child before its exec, so
the helper writes the child's identity (pid, session, boot and start) to the
descriptor given, durably, before it executes the program
(`docs/decisions/0002-spawn-record.md`). The helper is looked for next to
`IO.appPath`: a program that spawns with `ctty` or `record` installs it there.

macOS has no `pipe2`, so a pipe (`pipe`, and the result and go pipes of a `ctty`
or `record` spawn) is made close-on-exec in a second call, and a spawn in another thread in
between that hands its child the parent's descriptors gives it the pipe's ends,
without close-on-exec. One lock of `c/spawn.c` is held while a `pipe` or a
spawn here makes its pipes and over every `posix_spawn` of a spawn here, so they
cannot leak into each other. A spawn lets it go before it waits for its helper,
and opens `cwd` and `/dev/null` before it takes it: a helper that is stopped, or
whose `fsync` stalls, keeps its own spawn waiting and no other call. A
`posix_spawn` that does not return, on a stalled filesystem say, still keeps
every `pipe` and spawn here waiting
(`docs/decisions/0019-spawn-lock-scope.md`). A spawn by something else (C code's `fork` and exec,
or a `posix_spawn` without `POSIX_SPAWN_CLOEXEC_DEFAULT`) in that window gives
its child such copies, and the write end's delays the end of the pipe until every
process that holds it has closed it or exited (of the helper's pipes only the
wait for its greeting meets that: the exec is not told by a pipe's end, and the
helper watches for its caller's exit and exec too, once it has that watch). Lean's own spawn gives its child
none.

The child starts with SIGPIPE and SIGTSTP at their defaults
(`POSIX_SPAWN_SETSIGDEF`): Lean ignores SIGPIPE and `termCtl .installHandlers`
SIGTSTP, for this program's own sake, and an ignored signal survives exec
(`docs/decisions/0014-spawn-default-signals.md`). Nothing else about signals is
changed, unlike with Lean's spawn: any other signal the parent ignores stays
ignored in the child, one it catches is at its default there (as after any
exec), and the child blocks what the calling thread blocks. The parent's own
actions and mask are left as they are. A helper starts the same way, ignores
SIGPIPE itself and puts the default back before it executes the program. Until
that exec a SIGTSTP can stop it while it is in the caller's session, also when the
caller ignores that signal (`trySpawn`). Descriptors the parent has
open without close-on-exec stay open in the child, unlike with Lean's spawn,
unless the spawn names the ones it keeps (`keep`): then the child has its 0, 1
and 2 and those only (`POSIX_SPAWN_CLOEXEC_DEFAULT`,
`posix_spawn_file_actions_addinherit_np`), each kept one at its own number and
open across the child's exec, while the parent's stays as it is, close-on-exec
included, so no copy is made and none is left behind on a failure. An inherited
0, 1 or 2 that is close-on-exec in the parent is closed in the child
(`trySpawn`).

With `cwd`, the child starts in that directory. The parent opens it first
(`O_SEARCH`) and the spawn changes the child's directory by that descriptor
(`posix_spawn_file_actions_addfchdir`, its `_np` name on a deployment target
below macOS 26), so a directory that is missing, no directory or not searchable
fails the spawn at `chdir` with its own errno and starts nothing, where a
`posix_spawn` child's failed `chdir` would come back as the exec's errno along
PATH (ENOTDIR passed by for the next path, and said as ENOENT).

All of it is C in `c/spawn.c`, which takes every constant and the wait-status
macros from the SDK's headers.
-/

namespace Posix

/-- What `spawn` uses for a standard stream the child inherits. -/
def inherit : UInt32 := 0xFFFFFFFF

/-- What `spawn` uses for a standard stream on `/dev/null`, read and written. -/
def devNull : UInt32 := 0xFFFFFFFE

@[extern "lean_posix_spawn"]
private opaque spawnC (paths argv env : @& Array String) (stdin stdout stderr : UInt32) (setsid ctty : Bool)
  (only : Bool) (keep : @& Array UInt32) (record : UInt32) (helper : @& String) (hasCwd : Bool)
  (cwd : @& String) : IO UInt64

/-- The name of the ctty helper's executable, which `trySpawn` looks for in the
directory of `IO.appPath`. -/
def cttyHelperName : String := "lean-posix-ctty"

/-- The helper's path next to `IO.appPath`, or "", which no spawn finds, when
`IO.appPath` fails. -/
private def cttyHelperPath : IO String := do
  match ← IO.appPath.toBaseIO with
  | .ok app => return ((app.parent.getD ".") / cttyHelperName).toString
  | .error _ => return ""

/-- The `posix_spawn` of `spawn`. `paths` are the program's paths to try in order,
`argv` its arguments with its name first, `env` the `NAME=value` entries, of
distinct names, that come before the parent's environment and replace its entries
of the same names; an entry without `=` is a name whose entry the child does not
get. Each of
`stdin`, `stdout` and `stderr` is a descriptor above 2, made the child's 0, 1 or 2,
or `inherit` or `devNull`. The pid; or, with the high bit set, what failed in bits
32 to 39 (0 the exec, 1 opening `/dev/null`, 2 `dup2`, 3 `setsid`, 4 `pipe`, 6 a
result pipe that failed or gave a record cut short, or a helper that ended
without executing the program or saying why (EIO), or whose exec could not be
watched for or waited for, the child then killed, 7
`ioctl(TIOCSCTTY)`, 8 the ctty helper, 9 the identity record, 10 opening `cwd` or
adding the change to it) and its errno in
the low 32 bits; 3 only with `ctty`, since a spawn without it makes the session with
`POSIX_SPAWN_SETSID`, whose failure comes back as the exec's. A source
descriptor that is not open, any number of 2^31 or more but `inherit` and
`devNull` included (EBADF), is refused at `dup2` before anything is made, so no
descriptor made by this call can take its number (one of a spawn running in
another thread can, `trySpawn`). A child whose setup or exec failed is
reaped before this returns. A string of `argv`, `env` or `cwd` with a NUL byte is
refused with EINVAL before anything is made (`trySpawn`). With `ctty`, the child is started through the helper
`cttyHelperName` next to `IO.appPath`, and so with `record`, a descriptor above 2
and below 2^31 that is neither a stream's source nor kept, which the caller makes
sure of (`trySpawn` throws otherwise). With `keep` some descriptors, each above
2 and below 2^31, which the caller makes sure of as for the three streams
(`trySpawn` throws otherwise), and open (one that is not is refused at `dup2`
like a source), the child has
its 0, 1 and 2 (an `inherit` one that is close-on-exec in the parent closed) and
those only; `none` leaves it every descriptor the parent has
without close-on-exec. With `cwd`, the child (or the helper) starts in that
directory, opened by the parent first. -/
private def spawnRaw (paths argv env : @& Array String) (stdin stdout stderr : UInt32) (setsid ctty : Bool)
    (keep : Option (Array UInt32) := none) (record : Option UInt32 := none)
    (cwd : Option System.FilePath := none) : IO UInt64 := do
  spawnC paths argv env stdin stdout stderr setsid ctty keep.isSome (keep.getD #[]) (record.getD 0)
    (← if ctty || record.isSome then cttyHelperPath else pure "") cwd.isSome ((cwd.map (·.toString)).getD "")

/-- The paths `execvp` would try for `name`, from `path`, the value of PATH. -/
def candidates (name : String) (path : Option String) : Array String :=
  if name.isEmpty then #[]
  else if name.contains '/' then #[name]
  else ((path.getD "/usr/bin:/bin").splitOn ":").toArray.map fun d =>
    (if d.isEmpty then "." else d) ++ "/" ++ name

/-- Why `spawn` started no program: what failed, and its errno. -/
structure SpawnFailure where
  /-- `exec` when the program could not be executed, or `posix_spawn` failed
  for it (macOS returns both as one errno), and with EINVAL, nothing made, for a
  word of `argv` or an entry of `env` with a NUL byte; otherwise the step of the
  setup before it that failed: `open /dev/null`, `dup2`, `setsid`, `TIOCSCTTY`,
  `pipe`, `chdir` when the working directory `cwd` could not be opened (ENOENT,
  ENOTDIR, EACCES without search permission; EINVAL for one with a NUL byte),
  `the result pipe` for a record
  cut short, and with EIO for a helper that ended after its greeting without
  executing the program or saying why (killed, say), or with the errno of the
  kqueue, watch or write that kept the parent from learning of the exec (the
  program then not run) or of a wait for it that failed (the program, which may
  have started by then, its process killed, not any it made), `record` when the identity
  record of a `record` spawn could not be obtained, written, synced or closed (the
  program then not run), or `ctty helper` when the helper of a `ctty` or `record`
  spawn could not be started (the errno of its `posix_spawn`, ENOENT when it is
  missing) or did not greet in this library's protocol version
  (EPROTONOSUPPORT: a helper of another version, or one that died before
  greeting). `setsid` is said only with `ctty`: without it the session is made
  by `posix_spawn`, whose failure is said as `exec`. -/
  stage : String
  errno : UInt32
  deriving Repr, BEq

def SpawnFailure.ofStage : UInt32 → String
  | 0 => "exec"
  | 1 => "open /dev/null"
  | 2 => "dup2"
  | 3 => "setsid"
  | 4 => "pipe"
  | 7 => "TIOCSCTTY"
  | 8 => "ctty helper"
  | 9 => "record"
  | 10 => "chdir"
  | _ => "the result pipe"

/-- Starts `argv` (its first word the program, looked up on PATH as `execvp` does
unless it holds a `/`) with the parent's environment, `env`'s `NAME=value` entries
(of distinct names) replacing the entries of their names, an entry `NAME` without
`=` removing that name's, and `stdin`, `stdout` and `stderr` each a
descriptor above 2 that becomes the child's own, `inherit` or `devNull`; in a
session of its own, leading its process group, with `setsid`; with `ctty` too, its
stdin, which must then be a terminal no session controls, becomes its controlling
terminal (`TIOCSCTTY`), so it gets SIGWINCH when the terminal's size is set, as
`login_tty` does; such a spawn goes through the helper `cttyHelperName`, found
next to `IO.appPath`, and fails at `ctty helper` without it. The child's pid once
the program runs: the exec has succeeded by then, by the kernel's word for it
(`posix_spawn`'s return, or through the helper its `NOTE_EXEC`). That is the
kernel's commitment to the program, not that it got far: one the kernel ends
while loading it still counts, and ends by a signal. Or why no program runs, the child
being reaped already.

The program starts with SIGPIPE and SIGTSTP at their defaults, whatever this
process has them at, directly and through the helper. Every other signal this
process ignores stays ignored in it, one caught is at its default, and its mask
is the calling thread's, SIGPIPE and SIGTSTP included if that blocks them. This
process's actions and mask are left as they are. A helper has SIGTSTP at its
default too before it executes the program, so one sent to it, or to its process
group, can stop it then, also when this process ignores SIGTSTP, and the call
waits until it is continued or ends. Not once it is in a session of its own,
whose process group is orphaned, where the stop is discarded: with `setsid`
without `ctty` it starts there; with `ctty` it starts in this process's session
and group, `setsid` or not, and with `setsid` makes its own only after its
greeting.

A name looked up on PATH is tried at each of its paths in turn, in `execvp`'s
order: one that gives ENOENT, ENOTDIR, ELOOP (a loop of symlinks) or
ENAMETOOLONG is passed by, any other errno but EACCES ends the search, and when
none ran the errno is EACCES if some path gave EACCES (a file that would not
execute, or a directory that cannot be searched; for the latter `execvp` says
ENOENT), else ENOENT. A name that holds a `/` is one path: its ELOOP or ENAMETOOLONG is the
errno given, while its ENOTDIR is given as ENOENT.

A stream's descriptor must be open: one that is not, a number of 2^31 or more
other than `inherit` and `devNull` included, fails the spawn at `dup2` with
EBADF before anything is made. As with any file another thread opens, a number
the caller wrongly gives as open, here or in `keep` or `record`, may meanwhile
be a descriptor that a spawn in another thread holds while it runs (a pipe's
end, a kqueue, its `cwd` or `/dev/null`): it then passes this check, the child
gets that descriptor, and the other spawn may be disturbed.

Calls in several threads run beside each other: a spawn waiting for its helper
blocks no other spawn and no `pipe`. One whose `posix_spawn` does not return
blocks them all (the module's doc comment).

The descriptors 0, 1 and 2 are the caller's to leave alone during the call: no
other thread may change one (close it, or put a descriptor on it with `dup2`) or
use one that is closed (an `IO.println` to a closed 1 included). A descriptor
made here can hold a closed one's number for a moment: such a use reaches this
call's file, a close there closes it, and a file `dup2` puts there is taken for
this call's own and closed.

The caller's descriptors stay open and its own: close the
child's ends after the spawn, whatever its result. The pid is the caller's to reap
(`waitpid`), once. For that the program must not ignore SIGCHLD (an ignored one
is inherited across exec too) or set SA_NOCLDWAIT, and nothing else in it may
reap its children: otherwise a child that ended may be gone before the caller
waits, the wait finds no child (ECHILD), with SIGCHLD ignored perhaps only after
the other children have ended too, and its pid may be another process's by then.
Nothing here checks this.

With `ctty` or `record` the helper runs with the child's whole environment, `env`
applied, and nothing is removed from it: the loader reads `DYLD_*` for the helper
too, under its own rules for each executable. A library `DYLD_INSERT_LIBRARIES`
names that the helper's loader takes is loaded there, its initializers running
before the greeting with the child's stderr (where they, and the loader's own
messages, can block the helper and so this call), and again into the program if
the program's loader takes it, which macOS's does not for some (such as
`/usr/bin/true`, with System Integrity Protection on). One that the helper's
loader takes and that is missing ends the helper before its greeting, and the
spawn fails.

The environment, PATH included, is read from this process during the call, with no
lock another's writer would hold: no other thread may change it (`setenv`,
`unsetenv`, `putenv`) meanwhile, as that can crash the process or give the child a
wrong environment. Nothing in this library changes it once the program has
started. Throws, starting nothing, when a descriptor is 0, 1 or 2, which
the child's own setup would overwrite.

A NUL byte in a word of `argv`, in an entry of `env` (a name to remove included)
or in `cwd` would reach the child, or the system, as the string cut at it: such a
spawn fails with EINVAL before anything is made, at `chdir` for `cwd` and at
`exec` for the others (`cwd`'s said first when both).

With `keep := some fds`, the child gets its 0, 1 and 2 (`stdin`, `stdout` and
`stderr` as given; one given as `inherit` that the parent has closed, or whose
number holds a close-on-exec descriptor in the parent, is closed in the child:
such a descriptor, a pipe end or a kqueue opened after the stream was closed,
is not the caller's stream, and a caller whose stream is close-on-exec gives it
to the child by clearing that flag) and the descriptors `fds` at their own
numbers, open across its exec, and no other: none of the parent's, whether close-on-exec or not, and with
`ctty` none of the helper's. The parent's descriptors stay as they are, `fds`
close-on-exec ones included: nothing is copied, so nothing is left open on a
failure. Each of `fds` must be open, else the spawn fails at `dup2` with EBADF
before anything is made; the caller keeps them open until this returns. With
`keep := none`, the child also gets every descriptor the parent has open without
close-on-exec. Throws, starting nothing, when a kept descriptor is 0, 1 or 2 or
not below 2^31.

With `record := some fd`, the child publishes its own identity before its
program runs: it is started through the helper, which, once the session is made
(`setsid`) and the terminal taken (`ctty`), writes the line
`lpr3 PID SID BOOT ABSTIME\n` (the child's pid, which the program keeps; its
session, the pid itself with `setsid`; and the boot and start of its
`ProcessIdentity`, as `processIdentity` gives them; `SpawnRecord.parse` reads
the line) to `fd` at its offset (the caller gives a file that holds nothing
there, `SpawnRecord.parse`), `fsync`s it and closes its copy,
and only then executes the program, which never holds `fd`. When that fails,
the program does not run and the spawn fails at `record` with the errno. The
line proves that the identity was published, not that the program was executed: a
failed exec after it, or a helper that dies after writing it and before its exec,
leaves the line of a process that ran nothing, and the spawn fails. `fd` is the
caller's, and stays open in the caller. The line is in the file before any code
of the program runs, whatever becomes of the caller meanwhile; the `fsync` is no
promise against a loss of the disk's own cache. An exclusive `flock` the caller
holds on `fd` (`lockFile`) is held by the child's copy too until the line is
written: a process that takes that lock on the file once the caller has let go
of it (closed its descriptor, or died) finds the whole line there when the
program ran (and perhaps when none ran); else nothing, or the start of a line, without its newline, that a
failed or killed write left: only a line that ends in its newline is a record. Throws, starting nothing, when `fd` is 0, 1 or 2, not below 2^31, a
stream's source or kept.

With `cwd := some dir`, the child starts in `dir` (with `ctty` or `record`, the
helper does, and executes the program there); the caller's own directory is
left as it is. The parent opens `dir` before anything else is made: when that
fails (ENOENT, ENOTDIR, EACCES), the spawn fails at `chdir` with its errno and
starts nothing. The child changes to the directory so opened, even if `dir` is
renamed or replaced meanwhile; should that change still fail in the child
(the directory's permissions changed in between, say), the failure comes back
as the exec's, or with `ctty` or `record` as the helper's (`ctty helper`),
since it is the helper's start that fails then. A program path that holds a `/` but does not start with
one, and a relative entry of PATH (an empty one is `.`), are looked up from
`dir`, as Lean's `IO.Process.spawn` with `cwd` does; PATH itself is the
caller's. With `cwd := none`, the child starts in the caller's directory. -/
def trySpawn (argv : Array String) (env : Array String := #[]) (stdin stdout stderr : UInt32 := inherit)
    (setsid ctty := false) (keep : Option (Array UInt32) := none) (record : Option UInt32 := none)
    (cwd : Option System.FilePath := none) :
    IO (Except SpawnFailure UInt32) := do
  for fd in [stdin, stdout, stderr] do
    unless fd == inherit || fd == devNull || fd > 2 do
      throw (IO.userError s!"Posix.spawn: descriptor {fd} is one of the child's 0, 1 and 2: give inherit")
  for fd in keep.getD #[] do
    unless fd > 2 && fd < 0x80000000 do
      throw (IO.userError s!"Posix.spawn: descriptor {fd} cannot be kept: it is one of the child's 0, 1 and 2, or no descriptor")
  if let some fd := record then
    unless fd > 2 && fd < 0x80000000 && ![stdin, stdout, stderr].contains fd && !(keep.getD #[]).contains fd do
      throw (IO.userError s!"Posix.spawn: descriptor {fd} cannot take the record: it is one of the child's 0, 1 and 2, a stream's source, kept, or no descriptor")
  let paths := candidates (argv[0]?.getD "") (← IO.getEnv "PATH")
  let r ← spawnRaw paths argv env stdin stdout stderr setsid ctty keep record cwd
  if r >>> 63 == 0 then return .ok r.toUInt32
  return .error { stage := SpawnFailure.ofStage ((r >>> 32) &&& 0xff).toUInt32, errno := r.toUInt32 }

/-- `trySpawn`, throwing why no program runs: `cannot execute NAME: REASON`, or
`cannot start NAME: STAGE: REASON` for a failure of the setup before the exec. -/
def spawn (argv : Array String) (env : Array String := #[]) (stdin stdout stderr : UInt32 := inherit)
    (setsid ctty := false) (keep : Option (Array UInt32) := none) (record : Option UInt32 := none)
    (cwd : Option System.FilePath := none) :
    IO UInt32 := do
  match ← trySpawn argv env stdin stdout stderr setsid ctty keep record cwd with
  | .ok pid => return pid
  | .error f =>
    let name := argv[0]?.getD ""
    let why ← strerror f.errno
    throw (IO.userError (if f.stage == "exec" then s!"cannot execute {name}: {why}"
      else s!"cannot start {name}: {f.stage}: {why}"))

@[extern "lean_posix_pipe_raw"]
private opaque pipeRaw : IO UInt64

/-- A pipe, its read end and its write end, both close-on-exec and above 2:
`spawn` makes the one given to a child its own 0, 1 or 2. A 0, 1 or 2 the caller
has closed stays closed, so either end can be given to `trySpawn`. Under
`spawn`'s lock, so no spawn here leaks it: the call waits while another thread's
spawn is in its `posix_spawn`, not for that spawn's helper. During the call no other thread may
change 0, 1 or 2 or use a closed one, as for `trySpawn`: an end can hold a closed
one's number for a moment. Throws, leaving no end open, when the pipe cannot be
made or an end cannot be moved above 2 (EMFILE when no number is free there). -/
def pipe : IO (UInt32 × UInt32) := do
  let r ← pipeRaw
  if r >>> 63 != 0 then throw (IO.userError s!"pipe: {← strerror r.toUInt32}")
  return (r.toUInt32, (r >>> 32).toUInt32)

/-- How a child ended: it exited with a code, or a signal ended it. Unlike
`waitpid`'s number, a child that exits with 130 and one that SIGINT ends are
told apart. -/
inductive ExitOutcome where
  | exited (code : UInt8)
  | signaled (sig : UInt8)
  deriving DecidableEq, Repr, Inhabited

/-- Decodes a wait status from `waitpid(2)`: low 7 bits 0 is an exit, its code
in bits 8 to 15 (WIFEXITED, WEXITSTATUS); otherwise the low 7 bits are the
signal (WTERMSIG), the core-dump bit 0x80 dropped. Assumes the status is no
stop report (low 7 bits 0x7f), which `waitOutcome` never passes on. -/
def ExitOutcome.ofStatus (s : UInt32) : ExitOutcome :=
  if s &&& 0x7f == 0 then .exited ((s >>> 8) &&& 0xff).toUInt8 else .signaled (s &&& 0x7f).toUInt8

/-- Every exit code decodes to itself, as an exit. -/
theorem ExitOutcome.ofStatus_exited (code : UInt8) :
    ExitOutcome.ofStatus (code.toUInt32 <<< 8) = .exited code := by
  have hc := code.toNat_lt
  have hs : (code.toUInt32 <<< 8).toNat = code.toNat * 256 := by
    simp only [UInt32.toNat_shiftLeft, UInt8.toNat_toUInt32, Nat.shiftLeft_eq, UInt32.reduceToNat,
      Nat.reducePow, Nat.reduceMod]
    omega
  have h1 : code.toUInt32 <<< 8 &&& 0x7f = 0 := by
    apply UInt32.toNat_inj.mp
    rw [UInt32.toNat_and, hs]
    simp only [UInt32.reduceToNat]
    rw [Nat.and_two_pow_sub_one_eq_mod _ 7]
    omega
  have h2 : ((code.toUInt32 <<< 8 >>> 8) &&& 0xff).toUInt8 = code := by
    apply UInt8.toNat_inj.mp
    rw [UInt32.toNat_toUInt8, UInt32.toNat_and, UInt32.toNat_shiftRight, hs]
    simp only [UInt32.reduceToNat, Nat.reduceMod, Nat.shiftRight_eq_div_pow]
    rw [Nat.and_two_pow_sub_one_eq_mod _ 8]
    omega
  simp [ofStatus, h1, h2]

/-- Every signal (1 to 0x7e) decodes to itself, as a signal, with or without
the core-dump bit, so it is never taken for an exit code. -/
theorem ExitOutcome.ofStatus_signaled (sig : UInt8) (core : Bool) (h0 : sig ≠ 0) (h : sig < 0x7f) :
    ExitOutcome.ofStatus (sig.toUInt32 ||| (if core then 0x80 else 0)) = .signaled sig := by
  have hs : sig.toNat < 127 := UInt8.lt_iff_toNat_lt.mp h
  have low : (sig.toUInt32 ||| (if core then 0x80 else 0)) &&& 0x7f = sig.toUInt32 := by
    apply UInt32.toNat_inj.mp
    have bit : (if core then 0x80 else 0 : UInt32).toNat &&& 127 = 0 := by cases core <;> rfl
    rw [UInt32.toNat_and, UInt32.toNat_or]
    simp only [UInt32.reduceToNat, UInt8.toNat_toUInt32]
    rw [Nat.and_or_distrib_right, bit, Nat.or_zero, Nat.and_two_pow_sub_one_eq_mod _ 7]
    omega
  have h1 : (sig.toUInt32 == 0) = false :=
    beq_false_of_ne fun e => h0 (UInt8.toNat_inj.mp (by simpa using congrArg UInt32.toNat e))
  simp [ofStatus, low, h1]

@[extern "lean_posix_wait_status"]
private opaque waitStatus (pid : UInt32) : IO UInt32

/-- Waits for the child `pid` to exit and reaps it (a traced child excepted, see
below), past any EINTR: whether it exited, with its code, or a signal ended it,
with the signal. Throws EINVAL, waiting for and reaping nothing, when `pid` is 0
or above 2^31-1: as a `pid_t` those name no one process, and `waitpid(2)` takes
0 and the negative ones as any child of a group or of all (-2^31 it refuses
itself). Throws also when `pid` is no child of this process to wait for, which a
child is not once something else has reaped it, or when SIGCHLD is ignored or
has SA_NOCLDWAIT: the program must see to it that neither is so (`trySpawn`).
Not for a child of Lean's `IO.Process.spawn`, which Lean reaps itself: its
`Child.wait` never returns if other code reaps the child (Lean's documentation).
A stop is reported without WUNTRACED only for a traced child; this wait passes
such a report by and resumes nothing, so a child this process traces (one that
called PT_TRACE_ME) stays stopped, the wait blocked, until something else
continues it. Nor does one call reap such a child: the exit of one that had
stopped and was continued, and of one that never stopped, was given to two
waits, the second reaping it (observed on macOS 27.2; a signal's end was not
tried). `waitpid` gives the same end as one number. -/
def waitOutcome (pid : UInt32) : IO ExitOutcome :=
  ExitOutcome.ofStatus <$> waitStatus pid

/-- `waitOutcome` as one number: the exit status, or 128 plus the signal that ended
the child, as Lean's `Child.wait` gives them. It waits, reaps and throws as
`waitOutcome` does. -/
def waitpid (pid : UInt32) : IO UInt32 := do
  match ← waitOutcome pid with
  | .exited code => return code.toUInt32
  | .signaled sig => return 128 + sig.toUInt32

/-- Waits for the child `pid` to end, by an exit or a signal, and leaves it
unreaped (`waitid`'s WEXITED|WNOWAIT), past any EINTR; at once when it has ended
already. This call reaps nothing and takes no report of a stop: how the child
ended is still `waitOutcome`'s or `waitpid`'s to give, which reaps it, and until
then its pid is no other process's, as long as nothing else reaps it. A stopped
child is waited for further: macOS's `waitid` gives a stop not yet taken even
when asked for exits only, so while the child runs this waits on a kqueue of its
own for the exit (`EVFILT_PROC`), which no child inherits and which is closed
before the return. It blocks the calling thread.

Or the errno: EINVAL (22), waiting for nothing, when `pid` is 0 or above 2^31-1,
as `waitOutcome` refuses them; ECHILD (10) when `pid` is no child of this process to
wait for, one already reaped included, or something else reaped it during the
wait; ECHILD too, once the child has ended, when the kernel reaps this process's
children itself, because the process set SIGCHLD to be ignored, or SA_NOCLDWAIT
(`trySpawn`). (No
blocking `waitid` is made then, which on macOS may not return while another child
lives. A SIGCHLD ignore only inherited across exec does not make the kernel reap:
the child stays, as with the default action. A change of SIGCHLD's action during
the wait is not handled: the call may then never return, or leave the child
unreaped.) For a child still running also EMFILE (24) when this process has no
descriptor left for the kqueue, or another of `kqueue`'s or `kevent`'s. Not for a
child of Lean's `IO.Process.spawn` that its `Child.wait` may reap meanwhile, nor
for one this process traces. -/
@[extern "lean_posix_wait_unreaped"]
opaque waitUnreaped (pid : UInt32) : IO (Except UInt32 Unit)

/-- Writes all of `bytes` to `fd`, past any EINTR and short write, however many
they are, in writes of at most 2^31-1 bytes (macOS refuses more at once): 0, or the
errno of the write that failed (EPIPE when the reader is gone, as Lean ignores SIGPIPE). -/
@[extern "lean_posix_write_all"]
opaque writeAll (fd : UInt32) (bytes : @& ByteArray) : IO UInt32

end Posix

import Posix.Fd
import Std.Sync.Mutex

/-!
# kqueue: file, process and signal events

Lean's library has no file watching and no process-exit event. These are the four
kinds of waiting a program built on this library uses, each one blocking `kevent`:

- a process and its output pipe (`watchSession`, `nextEvent`): its end is the
  process exiting (EVFILT_PROC, NOTE_EXIT), not its output closing, which an orphan
  holding the pipe can put off for ever; and a directory, written to by others;
- stdin, the window size, a continue after a stop, files, the exits of processes
  and any descriptor becoming readable or writable (`kqOpen`, `kqSetup`,
  `watch`, `watchExit`, `watchRead`, `watchWrite`, `kqWait`, `kqWaitFor`), for a
  full-screen program that wakes on events only, or also when a given time has
  passed;
- the exits of processes that need not be this program's children
  (`watchExits`, `ExitWatch.wait`, `ExitWatch.waitAny`), which nothing else in
  Lean or POSIX can wait for;
- catchable signals as events (`catchSignals`, `nextSignal`), for a program
  that passes them on to a child instead of dying of them.

The C is `c/kqueue.c`, which takes `struct kevent`, `struct sigaction` and every
constant from the SDK's headers.
-/

namespace Posix

/-- A result of `openEvents`, `kqOpen`, `watch` or `nextEvent`, encoded: the
value, or 0x80000000 or-ed with the errno. A value is a descriptor, a
nonnegative `int`, or `nextEvent`'s 0 to 3, so its high bit is clear. -/
private def ofFdRaw (r : UInt32) : Except UInt32 UInt32 :=
  if r &&& 0x80000000 == 0 then .ok r else .error (r &&& 0x7fffffff)

@[extern "lean_posix_open_events"]
private opaque openEventsRaw (path : @& String) : IO UInt32

/-- A descriptor of `path` for its events only, which no child inherits, or the
errno when it cannot be opened; EINVAL (22), nothing opened, for a `path` with a
NUL byte.

The open is non-blocking (O_NONBLOCK), so it does not wait for a FIFO's writer. The
call then reads the descriptor's flags and, having them, asks to take that one off,
ignoring the answer; a failed read leaves it on, and is no error either. On every
file tried (macOS 27.2) the flag was off afterwards, on two devices that answered
with an error too.

A FIFO opens with a writer or without one, and until the descriptor is closed it is
a reader of the FIFO: a writer's open does not wait for another reader (one already
waiting goes on, a non-blocking one succeeds), and a write succeeds with nothing
reading it. What is written stays in the FIFO's buffer, so a writer that fills it
waits, or gets EAGAIN, and what nothing has read is lost at the last close of the
FIFO. -/
def openEvents (path : @& String) : IO (Except UInt32 UInt32) :=
  ofFdRaw <$> openEventsRaw path

/-- What `watchSession` made: the kqueue, and whether `pid` had exited already. -/
structure SessionWatch where
  /-- The kqueue, which no child inherits; close it when done. -/
  kq : UInt32
  /-- `pid` had exited already (or no live process had that pid, ESRCH): its exit
  is not watched, only `fd` and `dir` are, so no event of that exit comes. -/
  exited : Bool
  deriving Repr, DecidableEq

/-- `watchSession`'s result, encoded: the kqueue, bit 32 set when `pid` had
exited; or the high bit or-ed with the errno. `dir` counts when `hasDir`. -/
@[extern "lean_posix_watch_session"]
private opaque watchSessionRaw (pid fd : UInt32) (hasDir : Bool) (dir : UInt32) : IO UInt64

/-- A kqueue, which no child inherits, that reports `fd` readable, `pid`'s exit,
and, with `dir` (a descriptor from `openEvents`), a write to that directory; `fd`
is made non-blocking, a flag of the open file, which its other descriptors share.
With `exited`, `pid` had exited already and only `fd` and `dir` are watched.

Or the errno of what failed, no kqueue left open: EINVAL (22), nothing made or
changed, when `pid` is 0 or above 2^31-1, which name no one process (the kernel
would watch 0, its own task, whose exit never comes); EBADF (9) for `fd` or `dir`
not open, EMFILE (24) when this process has no descriptor left for the kqueue, or
that of a watch or of the change of `fd`'s flags, which comes last: a failure
before it leaves them as they were. Of the process watch's failures only ESRCH is
`exited`. During the call no other thread may close `fd` or `dir`, and nothing
else (a thread, or a process that shares it) may change the flags of `fd`'s open
file: the change reads them, then writes them. -/
def watchSession (pid fd : UInt32) (dir : Option UInt32) : IO (Except UInt32 SessionWatch) := do
  let r ← watchSessionRaw pid fd dir.isSome (dir.getD 0)
  return if r &&& ((1 : UInt64) <<< 63) == 0 then .ok { kq := r.toUInt32, exited := r &&& ((1 : UInt64) <<< 32) != 0 }
    else .error (r &&& 0xffffffff).toUInt32

/-- `nextEvent`'s result, encoded as `ofFdRaw` reads it. -/
@[extern "lean_posix_next_event"]
private opaque nextEventRaw (kq : UInt32) : IO UInt32

/-- Blocks until the kqueue of `watchSession` has news: 0 the output is readable, 1
the output closed with nothing left in it, 2 the process exited, 3 the directory
was written to. A signal that interrupts the wait does not end it.

Or the errno of a failed wait, EBADF (9) for `kq` not open or no kqueue, and EIO
(5) for a wait that gave neither an event nor an errno: an error says nothing
about the process, which may still be live. -/
def nextEvent (kq : UInt32) : IO (Except UInt32 UInt32) :=
  ofFdRaw <$> nextEventRaw kq

/-- Stops reporting `fd` readable on `kq`: the watch of `watchSession` (whose
writers are all gone), of `watchRead`, or for descriptor 0 of `kqSetup`. A
failure is not said, and neither is that `kq` held no such watch. -/
@[extern "lean_posix_unwatch_read"]
opaque unwatchRead (kq fd : UInt32) : IO Unit

/-- `kqOpen`'s result, encoded as `ofFdRaw` reads it. -/
@[extern "lean_posix_kq_open"]
private opaque kqOpenRaw : IO UInt32

/-- A kqueue that no child inherits, or the errno when none can be had (EMFILE,
24, when this process has no descriptor left), nothing left open. -/
def kqOpen : IO (Except UInt32 UInt32) :=
  ofFdRaw <$> kqOpenRaw

/-- `kqSetup`'s result, encoded: 0 or an errno. -/
@[extern "lean_posix_kq_setup"]
private opaque kqSetupRaw (kq : UInt32) : IO UInt32

/-- Watches stdin for input, SIGWINCH and SIGCONT on `kq`, each on its own: one
that cannot be watched does not keep the others from being tried. The errno of the
first that failed, which does not say which one, nor whether the others did:
EBADF (9), for one, comes with stdin closed, which leaves the signals to be
watched, and for `kq` not open, where nothing is. EINVAL (22), measured on macOS
27.2, comes when `kq` itself is descriptor 0, as a `kqOpen` with stdin closed
makes it, which leaves the signals to be watched too. Neither signal's disposition is changed: at their defaults (SIGWINCH
ignored, SIGCONT continuing a stopped process) both still reach the kqueue. -/
def kqSetup (kq : UInt32) : IO (Except UInt32 Unit) := do
  let e ← kqSetupRaw kq
  return if e == 0 then .ok () else .error e

/-- Watches the signals `sigs` on `kq` and catches each with a handler that does
nothing (a plain C `void (int)`, with SA_RESTART and an empty mask), so that it no longer ends, stops or is ignored by this process but arrives
on `kq` (EVFILT_SIGNAL): 0, or the errno of the first signal that failed, those
before it watched and caught (EINVAL (22) for SIGKILL, SIGSTOP or a number that is
no signal). Each is watched on `kq` before it is caught, so one that comes in
between still has the effect it had before the call (its default, unless the
program changed it), never a lost event. `nextSignal` reads them; `kqWait` would report
any of them but SIGCONT (`continued`) as `resized`, a new window size, so give them
a kqueue of their own (from `kqOpen`) when the program also uses `kqWait`.

Caught, not ignored: an ignored signal stays ignored across exec, so a program
started afterwards by `spawn`, `trySpawn`, `exec` or a `posix_spawn` that resets
no signal would not die of SIGINT on Ctrl-C; exec resets a caught signal to its
default, so such a program gets SIGHUP, SIGINT, SIGTERM and the others at their
default disposition (the child of Lean's `IO.Process.spawn` gets every signal at
its default, none blocked, whatever this process does). This call does not change
the signal mask, and a kqueue is not inherited. With SIGCHLD caught so, Lean's
`Child.wait` still returns, for a child started before the call and one after
(`lake test` checks it on the toolchain and macOS it runs on).

A wrapper that forwards SIGTERM and SIGHUP to its child calls this before it starts
the child: a signal before the call ends the wrapper while there is no child to
orphan, and one after it reaches `kq`, to be passed on with `kill`. With SIGINT
caught too, a Ctrl-C reaches the child in the same process group and leaves the
wrapper running to reap it. The handlers are process-wide and stay until the
program changes them (`defaultSignals`, `termCtl .installHandlers`). -/
@[extern "lean_posix_catch_signals"]
opaque catchSignals (kq : UInt32) (sigs : @& Array UInt32) : IO UInt32

/-- `nextSignal`'s result, encoded: the signal's number, or the high bit or-ed with
the errno. -/
@[extern "lean_posix_next_signal_raw"]
private opaque nextSignalRaw (kq : UInt32) : IO UInt64

/-- Blocks until a signal watched on `kq` by `catchSignals` arrives, and gives its
number. One signal sent again before it is read comes once (the count is not
kept). Different signals come in no promised order, the order they were sent in
or another (macOS's `kevent(2)` promises none). The errno when the wait fails,
or EINVAL (22) when `kq` gave an event that is not a signal's: `kq` holds signal
watches only. -/
def nextSignal (kq : UInt32) : IO (Except UInt32 UInt32) := do
  let r ← nextSignalRaw kq
  return if r &&& ((1 : UInt64) <<< 63) == 0 then .ok r.toUInt32 else .error (r &&& 0xffffffff).toUInt32

@[extern "lean_posix_watch"]
private opaque watchRaw (kq : UInt32) (path : @& String) (tag : UInt32) : IO UInt32

/-- Opens `path` for events only, which no child inherits, and watches it for
writes, growth, deletion and renames, tagged with `tag` (0 or not: `kqWait` tells
the two apart, `changed` and `tagged`); the descriptor, or the errno when it cannot be opened or watched
(the descriptor is then closed); EINVAL (22), nothing opened or watched, for a
`path` with a NUL byte. Closing the descriptor ends the watch.

It opens `path` as `openEvents` does, waiting for no FIFO's writer. A watch of a
FIFO reports a write to it, a rename and its deletion, and not a writer's open
(observed on macOS 27.2); its descriptor is a reader of the FIFO, with what
`openEvents` says of that. -/
def watch (kq : UInt32) (path : @& String) (tag : UInt32) : IO (Except UInt32 UInt32) :=
  ofFdRaw <$> watchRaw kq path tag

/-- `watchRead`'s result, encoded: 0 or an errno. -/
@[extern "lean_posix_watch_read"]
private opaque watchReadRaw (kq fd : UInt32) : IO UInt32

/-- Watches `fd` on `kq` (from `kqOpen`) for something to read: `kqWait` lists it in
`readable`, but descriptor 0 it gives as `input` and never in `readable`, whatever
0 is open on (a pty's master, when it was opened with stdin closed): `kq` has one
watch of it, whether this call or `kqSetup` made it. A pipe whose writers are all
gone counts, and a pty's master whose slave is closed; a regular file counts
while its offset is not at its end, so also when it was truncated below the offset,
with nothing to read (observed on macOS 27.2).

It is reported for as long as it is so, not once for each arrival, though with more
than 64 events a wait leaves some for the next (`kqWait`).

`unwatchRead` ends the watch, and so does closing `fd`, for later waits: a
`KqEvents` already given may still list the number, which a new descriptor may have
taken. A second call for a watched descriptor changes nothing. The descriptor's
flags are left alone: `readOnce` reads what there is, and `setNonblocking` keeps a
read from waiting when another reader was faster.

The errno when it cannot be watched, nothing changed: EBADF (9) for `fd` or `kq`
not open, or that of a kind of file that macOS does not watch (EINVAL, 22, for
`/dev/null`). -/
def watchRead (kq fd : UInt32) : IO (Except UInt32 Unit) := do
  let e ← watchReadRaw kq fd
  return if e == 0 then .ok () else .error e

/-- `watchWrite`'s result, encoded: 0 or an errno. -/
@[extern "lean_posix_watch_write"]
private opaque watchWriteRaw (kq fd : UInt32) : IO UInt32

/-- Watches `fd` on `kq` (from `kqOpen`) for room to write: `kqWait` lists it in
`writable`, descriptor 0 too. A pipe whose readers are all gone counts, and a
write to it takes nothing (`writeOnce` says how it ends).

It is reported for as long as it is so, which for most descriptors is nearly
always: watch it only while there is something left to write, after a `writeOnce`
that took a part or gave EAGAIN, and end the watch with `unwatchWrite` once all is
written, or each wait returns at once. Closing `fd` ends the watch too, as
`watchRead` says. It is apart from `watchRead`'s: a descriptor may have either or
both, and ending one leaves the other. The descriptor's flags are left alone: a blocking one (`setNonblocking`) may
still wait in a write of more than there is room for.

The errno when it cannot be watched, as `watchRead` says. -/
def watchWrite (kq fd : UInt32) : IO (Except UInt32 Unit) := do
  let e ← watchWriteRaw kq fd
  return if e == 0 then .ok () else .error e

/-- Stops reporting `fd` writable on `kq` (`watchWrite`). A failure is not said, and
neither is that `kq` held no such watch. -/
@[extern "lean_posix_unwatch_write"]
opaque unwatchWrite (kq fd : UInt32) : IO Unit

/-- What `kqWait` and `kqWaitFor` found on the kqueue: each flag set once however
often its kind of event came, each descriptor and pid listed once for each event
that names it. Every field at its default is the empty record (`{}`): a poll that
found nothing, or a timed wait whose time ran out with nothing happened. -/
structure KqEvents where
  /-- stdin, descriptor 0, is readable (watched by `kqSetup` or `watchRead`). -/
  input : Bool := false
  /-- SIGWINCH came, a new window size (watched by `kqSetup`), or another signal
  but SIGCONT watched on the kqueue. -/
  resized : Bool := false
  /-- SIGCONT came (watched by `kqSetup`): the process was continued, or was sent
  the signal while running. A full-screen program takes its terminal again
  (`termCtl (.reenter mouse)`) before it reads input or draws, then reads what
  `termRead` has, which may raise no `input`. -/
  continued : Bool := false
  /-- The descriptors of the files watched with tag 0 (`watch`) that changed. -/
  changed : Array UInt32 := #[]
  /-- A file watched with another tag changed. -/
  tagged : Bool := false
  /-- The pids of the processes watched with `watchExit` that exited. -/
  exited : Array UInt32 := #[]
  /-- The descriptors watched with `watchRead` that are readable, as it says, but
  descriptor 0, which is `input`. -/
  readable : Array UInt32 := #[]
  /-- The descriptors watched with `watchWrite` that can be written to, or whose
  readers are gone. -/
  writable : Array UInt32 := #[]
  deriving Repr, DecidableEq

/-- `kqWaitUntil`'s result, encoded: or-ed, 1 input, 2 a signal other than SIGCONT,
32 SIGCONT, 8 a file with a
tag other than 0 (4, 16, 64 and 128 mark the descriptors and pids that follow), or
0x80000000 or-ed with the errno when the wait failed; the descriptors of the files
of tag 0 that changed; the pids that exited; the descriptors other than 0 that are
readable; those that are writable. -/
private def ofWaitRaw :
    UInt32 × Array UInt32 × Array UInt32 × Array UInt32 × Array UInt32 → Except UInt32 KqEvents
  | (m, changed, exited, readable, writable) =>
    if m &&& 0x80000000 != 0 then .error (m &&& 0x7fffffff)
    else .ok { input := m &&& 1 != 0, resized := m &&& 2 != 0, continued := m &&& 32 != 0, changed,
               tagged := m &&& 8 != 0, exited, readable, writable }

/-- The wait of `kqWait` and `kqWaitFor`: with `forever`, until something happens;
otherwise for at most `ms` milliseconds from the call, an interrupted wait
resuming with what is left of them (CLOCK_MONOTONIC), so a signal never stretches
it; one that interrupts the last, zero-length look ends the wait with nothing. -/
@[extern "lean_posix_kq_wait_until"]
private opaque kqWaitUntil (kq : UInt32) (forever : Bool) (ms : UInt32) :
    IO (UInt32 × Array UInt32 × Array UInt32 × Array UInt32 × Array UInt32)

/-- Waits until something happens on `kq`, or with `poll` only looks at what has:
the events, or the errno when the wait fails. At most 64 events a call; the rest
wait for the next. With `poll` and nothing new, the empty record. -/
def kqWait (kq : UInt32) (poll : Bool) : IO (Except UInt32 KqEvents) :=
  ofWaitRaw <$> kqWaitUntil kq (!poll) 0

/-- `kqWait` that waits at most `ms` milliseconds: what happened first, as
`kqWait` gives it, or the empty record when the time ran out with nothing
happened (every event sets a field, so the empty record is only that). A signal
that interrupts the wait does not lengthen it: it goes on for what is left of
`ms`. `ms` 0 is `kqWait`'s `poll`. -/
def kqWaitFor (kq : UInt32) (ms : UInt32) : IO (Except UInt32 KqEvents) :=
  ofWaitRaw <$> kqWaitUntil kq false ms

/-- Watches the exit of process `pid` on `kq` (from `kqOpen`), once: 0 when it is
watched, ESRCH (3) when no live process has that pid, one that exited and is not
reaped yet included, EINVAL (22), nothing watched, when `pid` is 0 or above
2^31-1, which name no one process, or the errno of another failure. The watch
holds the process, not its pid: a process that takes the pid after this one exited
is not reported.

`kq` holds one watch of a pid. A call for a pid whose watch it still holds, no
exit of it read, keeps that watch: 0 while the process lives, and ESRCH once it
has exited, reaped or not, the exit left to be read. Such a call makes a kqueue of
its own and closes it: when none can be had, it gives the errno of that (EMFILE,
24, when this process has no descriptor left), whether the process lives or not,
the watch on `kq` kept.

Known defect (reproduced by a probe on macOS 27.2, not in `lake test`): when a new
process has taken the pid while the old one's exit is unread, the call gives 0
and `kq` still holds the old watch. The one event that comes is the old exit,
under the pid the new process now has, and the new process's exit never comes from
this watch. -/
@[extern "lean_posix_watch_exit"]
opaque watchExit (kq pid : UInt32) : IO UInt32

/-- `unwatchExit`'s result: 0 or the errno of the delete. -/
@[extern "lean_posix_unwatch_exit"]
private opaque unwatchExitRaw (kq pid : UInt32) : IO UInt32

/-- Stops watching the exit of `pid` on `kq`; an exit that came and was not read
is dropped with the watch. A failure is not said. -/
def unwatchExit (kq pid : UInt32) : IO Unit :=
  discard <| unwatchExitRaw kq pid

/-- Blocks until `n` exits watched on `kq` have come: 0 then, or the errno of a
failed wait. With 0 it has taken those `n` events and no more: further exits
stay on `kq` for a later wait. A failure does not put back events already taken.
`kq` holds exit watches only; every event it gives counts as one. -/
@[extern "lean_posix_await_exits"]
opaque awaitExits (kq n : UInt32) : IO UInt32

/-- What an `ExitWatch` still owns, shared by every copy of the value. -/
private inductive ExitState where
  /-- The kqueue, to be closed by whoever takes it, and the pids it watches. -/
  | live (kq : UInt32) (watching : Array UInt32)
  /-- No kqueue could be opened. -/
  | unopened (errno : UInt32)
  /-- A `wait`, `waitAny` or `close` took the kqueue, or the watch is a
  stand-in, which never had one. -/
  | taken

/-- The exits `watchExits` watches, and what it found of each pid it was given.

A watch of `watchExits` owns a kqueue, which no child inherits and whose number it
does not give out. The copies of a watch (`forget`'s result is one) share it and the pids still
watched: `forget`, `wait`, `waitAny` and `close` act on those, whatever `watching`
of the value says. Only one `wait`, `waitAny` or `close` ever has the kqueue, and
whoever has it closes it, once; a watch is waited on once. One that is neither
waited on nor closed keeps its kqueue open.

A value comes only from `watchExits`, `forget` and `standIn`: the constructor is
private. This assumes that no other code closes the kqueue's number, which it was
not given: after such a close these calls act on whatever took the number
since. -/
structure ExitWatch where
  private mk ::
  /-- What the watch still owns. -/
  private state : Std.Mutex ExitState
  /-- Live when watched, those `forget` removed left out. -/
  watching : Array UInt32
  /-- No live process had the pid: it has exited already, or never was. -/
  gone : Array UInt32
  /-- Not watched, each with the errno of why. -/
  failed : Array (UInt32 × UInt32)

/-- Watches the exits of `pids`, each pid once however often it is given. A pid
that `watchExit` refuses, 0 or above 2^31-1 with EINVAL (22) among them, is in
`failed`. A kqueue that cannot be opened fails every pid with the errno of why,
which `wait` and `waitAny` then give. -/
def watchExits (pids : Array UInt32) : IO ExitWatch := do
  let kq ← match ← kqOpen with
    | .ok kq => pure kq
    | .error e =>
      let failed := pids.foldl (init := #[]) fun f pid =>
        if f.any (·.1 == pid) then f else f.push (pid, e)
      let state ← Std.Mutex.new (ExitState.unopened e)
      return { state, watching := #[], gone := #[], failed }
  let mut watching : Array UInt32 := #[]
  let mut gone : Array UInt32 := #[]
  let mut failed : Array (UInt32 × UInt32) := #[]
  for pid in pids do
    if watching.contains pid || gone.contains pid || failed.any (·.1 == pid) then continue
    match ← watchExit kq pid with
    | 0 => watching := watching.push pid
    | 3 => gone := gone.push pid
    | e => failed := failed.push (pid, e)
  let state ← Std.Mutex.new (ExitState.live kq watching)
  return { state, watching, gone, failed }

/-- A watch with no kqueue that says what it is given, for a consumer's tests, in
place of one that `watchExits` gave: `wait` and `waitAny` give EBADF (9), not the
errno that a watch whose kqueue could not be opened gives; `forget` gives it back
unchanged, `close` does nothing, and none of them touches a descriptor. -/
def ExitWatch.standIn (watching gone : Array UInt32 := #[])
    (failed : Array (UInt32 × UInt32) := #[]) : IO ExitWatch := do
  let state ← Std.Mutex.new ExitState.taken
  return { state, watching, gone, failed }

/-- Deletes the watch of `pid` from `kq`: whether no event of it can come any
more, because it was deleted or `kq` holds none (ENOENT, 2: its exit was read). -/
private def dropExit (kq pid : UInt32) : IO Bool := do
  let e ← unwatchExitRaw kq pid
  return e == 0 || e == 2

/-- Stops watching `pid`: the value given back has it out of `watching`, and no
`wait` or `waitAny` of this watch, of an older copy either, waits for it. A pid
whose watch cannot be deleted stays; for a pid not watched nothing is deleted. The
`watching` given back is what the watch still holds, which another `forget` may
have made smaller than `w`'s. After a `wait`, `waitAny` or `close` took the
kqueue, one still blocked included (that wait is not changed), and for a watch
that has no kqueue, nothing is done and `w` comes back. -/
def ExitWatch.forget (w : ExitWatch) (pid : UInt32) : IO ExitWatch :=
  -- Under the lock, so that no other call closes `kq` before the delete.
  w.state.atomically do
    let .live kq watching ← get | return w
    unless watching.contains pid do return { w with watching }
    unless ← dropExit kq pid do return { w with watching }
    let watching := watching.filter (· != pid)
    set (ExitState.live kq watching)
    return { w with watching }

/-- Takes the kqueue: gives the state before the call, and no later call gets the
kqueue. A watch whose kqueue could not be opened stays as it was. -/
private def ExitWatch.take (w : ExitWatch) : IO ExitState :=
  w.state.atomically <| modifyGet fun
    | .unopened e => (.unopened e, .unopened e)
    | s => (s, .taken)

/-- Waits for `n` exits on `kq` and closes it, but not on EBADF (9): the number
is then no kqueue of the watch's to close, and may be another's descriptor. -/
private def awaitAndClose (kq n : UInt32) : IO UInt32 := do
  let r ← if n == 0 then pure 0 else awaitExits kq n
  unless r == 9 do close kq
  return r

/-- `wait` and `waitAny`: takes the kqueue and waits for `count` of the number of
pids still watched. -/
private def ExitWatch.await (w : ExitWatch) (count : Nat → Nat) : IO UInt32 := do
  match ← w.take with
  | .live kq watching => awaitAndClose kq (count watching.size).toUInt32
  | .unopened e => return e
  | .taken => return 9

/-- Blocks until every process still watched has exited, then closes the kqueue: 0
when each has, or the errno of a failed wait, after which some may live. The
kqueue is closed then too: a watch is waited on once. A later `wait` or
`waitAny`, or one beside it, gives EBADF (9) and touches no descriptor, as does
one after `close`, and one of a `standIn`. A watch whose kqueue could not be
opened gives the errno of why, each time. A failed wait that says EBADF closes
nothing. -/
def ExitWatch.wait (w : ExitWatch) : IO UInt32 :=
  w.await id

/-- `wait` that blocks only until one of the processes still watched has exited,
one that exited after it was watched and before the call included, and not at all
when none is watched. Which one exited is not said. It closes the kqueue as `wait`
does, so the others are no longer watched (watch them anew with `watchExits`), and
it gives what `wait` gives. A `forget` beside it does not change what it waits
for. -/
def ExitWatch.waitAny (w : ExitWatch) : IO UInt32 :=
  w.await (min · 1)

/-- Closes the kqueue of a watch that no call has taken: a later `wait` or
`waitAny` then gives EBADF (9), and `forget` does nothing. Beside or after a
`wait` or `waitAny` it does nothing: it neither ends that wait nor closes the
kqueue under it, which the wait closes when it ends. A second `close` does
nothing, and so does one of a watch with no kqueue, whose `wait` gives what it
gave before. -/
def ExitWatch.close (w : ExitWatch) : IO Unit := do
  if let .live kq _ ← w.take then Posix.close kq

end Posix

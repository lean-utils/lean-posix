/-!
# A full-screen terminal in raw mode, restored on every exit that can be caught

`termCtl` holds the terminal as found and the signal handlers in one place, so the
terminal is put back however the program ends: on its own, on an error, and on
every signal that ends a process and can be caught, but one `installHandlers`
found ignored, which stays ignored and puts nothing back, even where `abort` or a
fault raises it (see `TermOp.installHandlers`). A program can also hand the
terminal as found to the next build of itself that it executes in the same process
(`Posix.execResume`), in the environment variable `LEAN_POSIX_TERMIOS`.

## The hand-over

The hand-over is held in memory, not in this process's environment, which nothing
here changes once the program has started: another thread may be reading it, as a
spawn does. `handOver` holds it, `execResume` gives it to the next build as
`LEAN_POSIX_TERMIOS` in an environment made for that one exec, and the next build's
constructor copies it and takes the variable out of its environment. So no child
spawned by either gets it, and once the constructor has run `getenv` of it gives
nothing; a variable something sets after the start is never read.

## The next build

A program that links `c/term.c` runs a constructor before Lean's runtime starts.
It always unsets `LEAN_POSIX_TERMIOS`. When the variable held a handed terminal
that names this process's pid (or none, as an older build wrote it) and stdin is a
terminal left raw (not in canonical mode) with this process in its foreground (or
is not its controlling terminal), the constructor takes it as `takeHanded` does and
installs the handlers as `installHandlers` does, an ignored signal staying ignored
(Lean's start then ignores SIGPIPE, in place of a handler of it installed here).
For a
variable that cannot be read, a terminal so left raw gets the system's default
cooked mode flags, its control characters as they are, and the full screen left. In
both cases, and when this process may not take the terminal (the hand-over is then
held for `takeHanded`), it unblocks the signals `Posix.execResume` blocks, whatever
blocked them: one that arrived during the hand-over is delivered there, and every
later thread and child inherits them unblocked. A hand-over naming another pid (a
child that inherited the variable) is held for `takeHanded` and nothing else is
done, the mask left too; `execResume` passes such a one on and blocks nothing for
it, whatever `successorTakes` says. So a signal in the hand-over finds the terminal as handed
and puts it back.

Not covered, the terminal then left as it was: a signal in the new program before
its constructor runs, when the old build did not block it (`successorTakes` not
given, or an older build); one pending when the new program may not take the
terminal, which ends it with the full screen entered if it was started in the
background; SIGKILL. The handlers the constructor installs for SIGSEGV and
SIGBUS keep Lean's runtime from installing its own stack-overflow message there.

## After a stop

A process stopped by SIGSTOP finds, when it is continued, the terminal in whatever
mode the shell left it. Nothing here reclaims it from a signal handler, which could
write in the middle of a frame: `Posix.kqSetup`'s kqueue reports SIGCONT
(`KqEvents.continued`) and the program's own loop calls `termCtl (.reenter mouse)`,
then repaints. A shell's `fg` of a job that runs in the background sends no
SIGCONT, so a program continued in the background should call it at once and not
draw until it returns; it then reads until `termRead` gives `.nothing`. A read of the terminal in that loop is `termRead`, which
never waits for a line when the terminal is not raw.

The C is `c/term.c`, with the SDK's headers, which asserts the errnos written
here as numbers, `termRead`'s EWOULDBLOCK (35) among them.
-/

namespace Posix

/-- Which mouse reports entering the full screen turns on. -/
inductive TermMouse where
  /-- None, so the terminal's own text selection keeps working. -/
  | off
  /-- SGR reports of the buttons: clicks, releases and drags. -/
  | buttons
  /-- SGR any-motion reports (`?1003h`): besides the buttons, the pointer moving
  with no button held. -/
  | anyMotion
  deriving DecidableEq, Repr

/-- What `termCtl` does to the terminal at stdin and stdout:

- `enter mouse` enters the full screen (the alternate screen, no cursor, no
  autowrap, cleared) in raw mode, with the mouse reports `mouse` names. The
  terminal as found is read when the screen is not entered; entered already, it
  stays the one read then (or handed), so a later `leave` puts that back. 1 when
  reading the terminal as found fails (stdin no terminal) or the change to raw
  mode fails: `enter` then writes nothing, and the screen stays as it was, not
  entered, or entered with the terminal as found kept (an ending signal handled
  during the call leaves the screen as if it were entered). In a background
  process group that is not orphaned, with SIGTTOU at its default and unblocked,
  the kernel stops the group in that change, and on macOS the call fails (EINTR)
  once the process is continued, so `enter` gives 1 even if the process is in the
  foreground by then. A write of the screen, here and in `reenter`, that is short
  or that a signal interrupts (EINTR) is followed by writes of what is left; any
  other failure of a write drops the rest of that sequence, is not reported, and
  the next sequence is still written. No write is begun after a check finds that
  the screen no longer counts as entered; a signal handled between that check and
  the write is not held off. An interrupted write is not made again where, once
  it has returned, stdout's terminal has TOSTOP, this process group is not in its
  foreground, and SIGTTOU is caught by a handler of the program's and not blocked
  by the calling thread, so that the signal would interrupt every further try, the
  rest of that sequence is dropped as after any other failure. The next sequence
  is tried all the same, so a call whose writes all find that state, in a group
  that is not orphaned (an orphaned one gets EIO and no signal), sends the group
  SIGTTOU from them once for each of its sequences, at most four, and returns,
  having drawn nothing; a sequence is dropped even if the group gets the
  foreground just after that check. The program has to take the screen again once
  in the foreground. With SIGTTOU at its default the signal stops the group
  instead, and an interrupted write is made again;
- `reenter mouse` takes the full screen again after the process was stopped: raw
  mode made from the terminal as found (the current mode is never read, as it may
  be the shell's), then the end of a partial escape sequence and of synchronized
  output (CAN, ST, `ESC [ ? 2026 l`), then every mouse report `enter` can turn on
  turned off, whichever the screen was entered with, then what `enter mouse`
  writes, which clears the screen: the program repaints it all, and then reads
  with `termRead` until it gives `.nothing`, as input typed while the terminal
  was in canonical mode raises no event on `Posix.kqSetup`'s kqueue when raw mode
  makes it readable. The mode is set first, with SIGTTOU at
  its default action and unblocked (both put back after), so in the background
  the kernel stops the process group there, nothing written, again each time it is
  continued in the background, and the call goes through only in the foreground;
  an interrupted call is retried. 0 on success; 1 when the full screen is not
  entered, nothing done, or when a signal left it during the call and did not end
  the process (another thread having changed that signal); else the errno, nothing written: EIO (5) when the process
  group is orphaned in the background, so no shell will ever continue it there;
  the screen is then given up (a later `leave` or signal writes nothing and leaves
  the terminal alone) and the program should end without writing to the terminal.
  The check of the foreground (the kernel's, in the change of mode) and the writes
  after it are not atomic: a process stopped and put in the background between them
  writes there. A signal the last `installHandlers` gave the handler, sent while
  it is stopped, whichever thread it is delivered to, ends the process here, the
  screen left, before it would stop again, unless the calling thread blocks that
  signal or the program has since ignored it or caught it elsewhere. A signal
  without the handler is left to the kernel. For that, `installHandlers` keeps a
  kqueue that records those signals, and no other, as they are sent (`reenter`
  makes it where `installHandlers` could not): one it found ignored is not
  recorded until a later call gives it the handler, and without
  `installHandlers` none is. So a recorded signal that the program then ignored or caught elsewhere, was sent, and later gave back its
  default or this handler, with no `installHandlers` or `reenter` between, ends
  the process at the next `reenter`. Not covered, the process then staying stopped
  until continued once more: a signal sent between that check and a change of mode
  that stops the process; a kqueue that could not be made; and a process stopped
  inside another call on the terminal (`termRead`, a write under TOSTOP,
  `leave`). And a signal handled on another thread while `enter` or `reenter`
  changes the mode or writes is not held off: the process may end with the
  terminal raw or the full screen entered. The `continued` of the SIGCONT that ended a stop here is still reported
  by the program's kqueue afterwards, and a second `reenter` for it is harmless;
- `leave` leaves it, turning every kind of mouse report off and putting the
  pointer shape back to the terminal's default whichever way it was entered (a
  build started by `execResume` does not know how its predecessor entered it),
  and puts the terminal back as found. The mode is put back first, then the
  screen is written away (a failed write is not reported), beginning with what
  ends a partial escape sequence and synchronized output, as `reenter` does; so
  a signal that ends the process during that write, and a write that blocks, find
  the mode put back. Called in the background it is stopped by SIGTTOU like any
  change of the terminal's mode; with SIGTTOU at its default and unblocked, in a
  group that is not orphaned, that happens before anything is written, and on
  macOS the change then fails (EINTR) once the process is continued. 0 on
  success, and when the full screen is not entered (nothing is then written or
  changed on the terminal); else the errno of the failed restore of the mode,
  nothing written. The full screen then still counts as entered, for every op and
  for the handler, and has not been left: the terminal as found is kept, so a
  later `leave`, or a signal the handler gets in the foreground, tries to put it
  back, an `enter` meanwhile does not read the mode then on the terminal, and
  `handOver` hands the screen to the next build. After a failed `leave` the
  screen is left by a later `leave` that succeeds (after the EINTR above, one can
  once the process is in the foreground; with a lasting errno none does), or as
  the process is ended by the handler, or by `reenter` or `execResume` where they
  end it. A program that ends in another way, as by returning from `main`, leaves
  the terminal in the full screen;
- `installHandlers` installs a handler of every signal that ends a process and
  can be caught, but one it finds ignored, which stays ignored, in this process
  and, as an ignored signal survives exec, in those it later becomes or starts
  with `spawn` or `trySpawn` (SIGPIPE and SIGTSTP excepted, which those start at
  their defaults): SIGPIPE, which Lean ignores (so `Posix.writeAll`
  to a pipe with no reader still gives EPIPE), and SIGINT, SIGQUIT or SIGHUP
  that a shell's `&` or `nohup` set to ignored. A signal put back to its default
  before the call, as `Posix.defaultPipe` does SIGPIPE, gets the handler; one
  put back after it has none, and ends the process with the terminal as it is.
  With SIGABRT found ignored, `abort` still ends the process, and with a
  fault's signal found ignored the fault is not handled (POSIX leaves what
  follows undefined; on macOS 27 a bad memory access with SIGSEGV ignored had
  not ended the process after 60 s): in neither is the terminal put back. No
  other thread may change those signals' actions during the call: the call may
  undo the change. The handler runs on an alternate signal stack.
  `installHandlers` changes no signal mask: a signal blocked, by the program or
  by the one that started it, stays blocked, and, unless ignored, gets the
  handler all the same. A block the program makes covers the calling thread and
  those it makes after: a signal sent to the process may be given to a thread
  that does not block it, such as the process's first thread, which Lean leaves
  waiting with the mask the program started with, and the handler then ends the
  process. The signals `Posix.execResume` blocks over its `execv` are unblocked
  by the next build's constructor, not here. It also
  ignores SIGTSTP (so `kill -TSTP` cannot stop the program
  with the terminal raw); an ignored signal survives exec, so SIGTSTP stays
  ignored in a program this one later becomes (`Posix.exec`, `execResume`);
  `Posix.defaultSignals` puts it back before an `exec` (a child of `spawn`,
  `trySpawn` or Lean's `IO.Process.spawn` gets it at its default). The helper of
  a `ctty` or `record` spawn has it at its default too, so while it is in this
  process's group (a `record` spawn without `setsid`; a `ctty` spawn until the
  helper makes a session of its own, which it does with `setsid` only) a
  `kill -TSTP` of that group can stop it and keep `trySpawn` waiting, the terminal
  as it is (`trySpawn`). An
  ending signal arriving leaves the full screen, then ends the process
  by that signal, which the handler has set to the default. Unlike `leave`, the
  handler, and `reenter` and `execResume` where they end the process, write what
  leaves the screen even where the restore of the mode fails. A stack overflow
  runs the handler too, on a thread that has an alternate stack: every thread
  of Lean's has one, the calling thread gets one if it has none, and a thread
  something else made without one ends with the terminal as it is. In the
  foreground the handler tries to put the mode back before it writes anything, and does
  not set the signal being handled to its default before it has tried to. So that
  signal delivered again before then runs the handler again, which tries to put
  the mode back before it ends the process. The handler sets the default before the
  write, so, where the restore succeeds, a signal that ends the process during the
  write finds the mode put back: the one being handled sent again, or,
  with stdout a broken pipe and SIGPIPE given this handler, the SIGPIPE that the
  write raises, and its handler's write again; the process then ends by SIGPIPE,
  or, when another thread is given that signal, by it or the one handled. What
  leaves the screen may then be unwritten. Another signal arriving while the
  terminal is being restored restores it again before it ends the process. A
  thread given the signal again before the default is set runs the handler on top
  of the one running, on the same alternate stack; a fault of that signal inside
  the handler before then runs it again likewise. Not covered: so many such runs,
  each begun before the one before it has set the default, that the alternate
  stack overflows, as a fault that recurs or a sender that repeats the signal
  without pause can cause (the sender observed on macOS 27). The process may then
  end by another signal (SIGILL there), possibly with the terminal as it is; the
  stack the calling thread is given here has no guard page, so such an overflow
  may instead, or first, write over other memory. In the
  background (stdin the controlling terminal, its foreground another process
  group's) it writes what leaves the full screen, with SIGTTOU blocked, and
  leaves the terminal's mode as it is, so the signal ends the process instead of
  SIGTTOU stopping it. A stopped process runs the handler only once it is
  continued (a shell's `kill` of a stopped job sends SIGCONT too);
- `handOver` holds the terminal as found, with this process's pid and the mouse
  mode the screen was entered with, for the next build `execResume` starts, which
  gets it as `LEAN_POSIX_TERMIOS` in hex (1 when the full screen was not entered),
  and `dropHanded` drops it, and one held for `takeHanded`, when that build did not
  start. The process's environment is not changed, so `Posix.exec` and a spawn pass
  nothing on;
- `takeHanded`, in that next build, takes the terminal as found from the hand-over
  held and holds it as its own, the terminal being in the full screen already, so
  nothing is written and nothing cleared, and drops the hand-over. 0 also when the
  constructor or an earlier call took it and it is still held (not left since); an
  `enter` then keeps the terminal as handed, never reading the raw mode into it,
  and such a call drops a hand-over held too. 1 when there is none (a variable
  that could not be read the constructor has dealt with), and while this
  process's own `enter` holds the full screen (not left since), whether the
  hand-over held is this process's or another's: the terminal as found stays the
  one that `enter` read, and the hand-over stays held, as before the call
  (`execResume` passes it on, `dropHanded` drops it). A successor the constructor could not let
  take the terminal calls `takeHanded` before `enter`, which would read the mode
  the predecessor left and have the hand-over refused, and before
  `installHandlers`, so that no handler runs before the terminal is held. -/
inductive TermOp where
  | enter (mouse : TermMouse)
  | reenter (mouse : TermMouse)
  | leave
  | installHandlers
  | handOver
  | dropHanded
  | takeHanded
  deriving DecidableEq, Repr

/-- The number `lean_posix_term_ctl` in `c/term.c` dispatches on, private to this
module: the one place the numbers are written on the Lean side. -/
private def TermOp.code : TermOp → UInt32
  | .enter .buttons => 0
  | .enter .off => 1005
  | .enter .anyMotion => 1006
  | .reenter .buttons => 1007
  | .reenter .off => 1008
  | .reenter .anyMotion => 1009
  | .leave => 1000
  | .installHandlers => 1001
  | .takeHanded => 1002
  | .handOver => 1003
  | .dropHanded => 1004

/-- Two ops never share a number, so the C does what the op names. Private, as
`TermOp.code` is: a check of the encoding, not something to apply outside. -/
private theorem TermOp.code_injective (a b : TermOp) (h : a.code = b.code) : a = b := by
  rcases a with ((_ | _ | _) | (_ | _ | _) | _ | _ | _ | _ | _) <;>
    rcases b with ((_ | _ | _) | (_ | _ | _) | _ | _ | _ | _ | _) <;>
    first | rfl | (simp [TermOp.code] at h)

/-- No op is a signal's number (1 to 31: macOS's `NSIG` is 32, asserted in
`c/term.c`). A signal reaches only the handler, never `termCtl`, whose C gives 1
for a number no op encodes; this keeps the two sets of numbers apart all the
same, so neither can be read as the other. Private, as `TermOp.code` is. -/
private theorem TermOp.code_no_signal (op : TermOp) : ¬ (1 ≤ op.code ∧ op.code ≤ 31) := by
  rcases op with ((_ | _ | _) | (_ | _ | _) | _ | _ | _ | _ | _) <;> decide

@[extern "lean_posix_term_ctl"]
private opaque termCtlRaw (op : UInt32) : IO UInt32

/-- Does `op` (see `TermOp`) to the terminal at stdin and stdout: 0 on success, 1
where `TermOp` says it fails, and for `reenter` and `leave` the errno of a failed
change of mode; the other ops always give 0.

Calls from several threads run one at a time, in no order promised, under a mutex
of `c/term.c`. So a call waits, holding its thread, while others hold the mutex,
for as long as they take: while one is blocked in a write the terminal does not
accept, a `leave` on another thread neither restores the terminal nor ends that
write. Neither the signal handlers, `Posix.execResume`
nor the constructor takes that mutex, so it keeps no ending signal's handler from
running, and orders none of the three against a call. What a signal handled on
another thread during `enter` or `reenter` may leave behind is under
`TermOp.reenter`.

Leaving resets the pointer shape a program may have set with OSC 22 by writing
`ESC ] 22 ; ESC \`, before leaving the alternate screen, whose shape stack is the
one a full-screen program sets. kitty's pointer-shapes protocol
(https://sw.kovidgoyal.net/kitty/pointer-shapes/) gives that string as its
example "Reset the pointer to default", and says "The terminal must maintain
separate shape stacks for the _main_ and _alternate_ screens".

The C is `lean_posix_term_ctl` in `c/term.c`, which keeps the terminal as found
whether the full screen is entered and the hand-over in statics, so the terminal
state is process-global. The handler `installHandlers` installs is a `void handler(int)`
there, with SA_ONSTACK and SA_NODEFER, which leaves the signal unblocked while it
runs. It has no SA_RESETHAND: the handler sets the default itself, never before
its try to put the mode back where it makes one, and again before `raise`, which
so ends the process by the default action. It is plain C that calls nothing of
Lean's, only `write`, `tcsetattr`, `tcgetpgrp`, `getpgrp`, `pthread_sigmask`, the
signal set operations, `signal` and `raise`, which are async-signal-safe; `raise` returns
only when the signal is ignored or blocked by then (another thread changing the
signal), and errno is then put back. -/
def termCtl (op : TermOp) : IO UInt32 :=
  termCtlRaw op.code

/-- Enters the full screen in raw mode, with SGR mouse reports when `mouse`
(`TermMouse.buttons`) or without them (`TermMouse.off`), and with any-motion
reports, the pointer moving with no button held, when `motion`
(`TermMouse.anyMotion`, which implies `mouse`); 1 as `TermOp.enter` says.
Leave it with `termCtl .leave`, which gives the errno when the terminal could not
be put back (`TermOp.leave`). -/
def termEnter (mouse : Bool := true) (motion : Bool := false) : IO UInt32 :=
  termCtl (.enter (if motion then .anyMotion else if mouse then .buttons else .off))

/-- What `termRead` found. -/
inductive TermRead where
  /-- The bytes that were there, at least one. -/
  | bytes (bytes : ByteArray)
  /-- Nothing to read now: in canonical mode, no whole line. -/
  | nothing
  /-- The end of the input: the terminal hung up, or in canonical mode the
  end-of-file character on an empty line. -/
  | ended
  /-- The errno: ENOTTY (25) when stdin is no terminal, EIO (5) in the background
  with SIGTTIN ignored or blocked or the process group orphaned, or that of the
  open or the read. -/
  | failed (errno : UInt32)

/-- `termRead`'s result from the C's: 35 is EWOULDBLOCK. -/
private def TermRead.ofRaw : Except UInt32 ByteArray → TermRead
  | .error e => if e == 35 then .nothing else .failed e
  | .ok b => if b.isEmpty then .ended else .bytes b

@[extern "lean_posix_term_read"]
private opaque termReadRaw (n : USize) : IO (Except UInt32 ByteArray)

/-- At most `n` bytes of the terminal at stdin, without ever waiting for them,
whatever mode the terminal is in: `Posix.read` of descriptor 0 waits for a whole
line when the shell has put the terminal back in canonical mode, even after a wait
that found input. It opens the terminal again, non-blocking, for the one read
(/dev/tty when stdin is the controlling terminal, so another user than the
terminal's owner can; else by its name), so the flags of descriptor 0, which the
shell shares, stay as they are.
In the background the kernel stops the process with SIGTTIN, as for any read of
the terminal, until it is continued. `n` 0 reads nothing (`.nothing`). Once the
terminal is open, all `n` bytes, at most 2^31-1 (the one read asks for no more:
macOS refuses it), are allocated before the read, however few there are to read:
when there is no memory for them the process ends. -/
def termRead (n : USize) : IO TermRead := do
  if n == 0 then return .nothing
  return TermRead.ofRaw (← termReadRaw n)

end Posix

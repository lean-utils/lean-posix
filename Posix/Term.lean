/-!
# A full-screen terminal in raw mode, restored on every exit that can be caught

`termCtl` holds the terminal as found and the signal handlers in one place, so the
terminal is put back however the program ends: on its own, on an error, and on
every signal that ends a process and can be caught. A program can also hand the
terminal as found to the next build of itself that it executes in the same process
(`Posix.execResume`), through the environment variable `LEAN_POSIX_TERMIOS`.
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
  autowrap, cleared) in raw mode, with the mouse reports `mouse` names; 1 when
  stdin is no terminal;
- `leave` leaves it, turning every kind of mouse report off and putting the
  pointer shape back to the terminal's default whichever way it was entered (a
  build started by `execResume` does not know how its predecessor entered it),
  and puts the terminal back as found;
- `installHandlers` installs a handler of every signal that ends a process and
  can be caught, and ignores SIGTSTP (so `kill -TSTP` cannot stop the program
  with the terminal raw); an ignored signal survives exec, so a child started
  after it inherits SIGTSTP ignored unless it calls `Posix.defaultSignals`
  first. Such a signal arriving leaves the full screen, then ends the process
  by that signal, as the handler has reset itself; a signal arriving while the
  terminal is being restored restores it again before it ends the process;
- `handOver` puts the terminal as found into the environment, as
  `LEAN_POSIX_TERMIOS` in hex, for the next build `execResume` starts (1 when the
  full screen was not entered), and `dropHanded` takes it out again when that
  build did not start;
- `takeHanded`, in that next build, takes the terminal as found from there and
  holds it as its own, the terminal being in the full screen already, so nothing
  is written and nothing cleared (1 when it is not there or not whole). -/
inductive TermOp where
  | enter (mouse : TermMouse)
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
  | .leave => 1000
  | .installHandlers => 1001
  | .takeHanded => 1002
  | .handOver => 1003
  | .dropHanded => 1004

/-- Two ops never share a number, so the C does what the op names. Private, as
`TermOp.code` is: a check of the encoding, not something to apply outside. -/
private theorem TermOp.code_injective (a b : TermOp) (h : a.code = b.code) : a = b := by
  rcases a with ((_ | _ | _) | _ | _ | _ | _ | _) <;> rcases b with ((_ | _ | _) | _ | _ | _ | _ | _) <;>
    first | rfl | (simp [TermOp.code] at h)

/-- No op is a signal's number (1 to 31: macOS's `NSIG` is 32, asserted in
`c/term.c`). A signal reaches only the handler, never `termCtl`, whose C gives 1
for a number no op encodes; this keeps the two sets of numbers apart all the
same, so neither can be read as the other. Private, as `TermOp.code` is. -/
private theorem TermOp.code_no_signal (op : TermOp) : ¬ (1 ≤ op.code ∧ op.code ≤ 31) := by
  rcases op with ((_ | _ | _) | _ | _ | _ | _ | _) <;> decide

@[extern "lean_posix_term_ctl"]
private opaque termCtlRaw (op : UInt32) : IO UInt32

/-- Does `op` (see `TermOp`) to the terminal at stdin and stdout: 0 on success, 1
where `TermOp` says it fails; the other ops always give 0.

Leaving resets the pointer shape a program may have set with OSC 22 by writing
`ESC ] 22 ; ESC \`, before leaving the alternate screen, whose shape stack is the
one a full-screen program sets. kitty's pointer-shapes protocol
(https://sw.kovidgoyal.net/kitty/pointer-shapes/) gives that string as its
example "Reset the pointer to default", and says "The terminal must maintain
separate shape stacks for the _main_ and _alternate_ screens".

The C is `lean_posix_term_ctl` in `c/term.c`, which keeps the terminal as found
and whether the full screen is entered in two statics, so the terminal state is
process-global. The handler `installHandlers` installs is a `void handler(int)`
there, with SA_RESETHAND, which resets it as the signal arrives, and SA_NODEFER,
which leaves the signal unblocked while it runs, so `raise` ends the process at
once with the default action. It is plain C that calls nothing of Lean's, only
`write`, `tcsetattr` and `raise`, which are async-signal-safe; `raise` returns
only when the signal is ignored or blocked by then (another thread changing the
signal), and errno is then put back. -/
def termCtl (op : TermOp) : IO UInt32 :=
  termCtlRaw op.code

/-- Enters the full screen in raw mode, with SGR mouse reports when `mouse`
(`TermMouse.buttons`) or without them (`TermMouse.off`), and with any-motion
reports, the pointer moving with no button held, when `motion`
(`TermMouse.anyMotion`, which implies `mouse`); 1 when stdin is no terminal.
Leave it with `termCtl .leave`. -/
def termEnter (mouse : Bool := true) (motion : Bool := false) : IO UInt32 :=
  termCtl (.enter (if motion then .anyMotion else if mouse then .buttons else .off))

end Posix

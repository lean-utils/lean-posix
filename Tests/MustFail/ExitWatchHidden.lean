import Posix

/-!
Must not compile. Each line marked `fails:` reaches a hidden part of
`Posix.ExitWatch` and must give an error holding the marked text; no other line
may give one. `tests` compiles this file and checks that (`hiddenParts`, in
`Tests/Main.lean`); no Lake target builds it.
-/

open Posix

-- The public parts compile.
def publicParts (w : ExitWatch) : IO (Array UInt32 × Array UInt32 × Array (UInt32 × UInt32) × UInt32 × UInt32) := do
  let w ← w.forget 1
  let first ← w.waitAny
  let all ← w.wait
  w.close
  let s ← ExitWatch.standIn
  return (w.watching, s.gone, w.failed, first, all)

def readKq (w : ExitWatch) := w.kq -- fails: Invalid field `kq`
def readState (w : ExitWatch) := w.state -- fails: is private
def readFirst (w : ExitWatch) := w.1 -- fails: is private
def anonymous (pids : Array UInt32) : IO ExitWatch := return ⟨pids, pids, pids, #[]⟩ -- fails: is marked as private
def update (w : ExitWatch) : ExitWatch := { w with gone := #[] } -- fails: is marked as private
def named := @ExitWatch.mk -- fails: Unknown constant
def pattern (w : ExitWatch) : Nat := match w with | ⟨_, a, _, _⟩ => a.size -- fails: is marked as private
def stateType := ExitState.taken -- fails: Unknown identifier

lean-posix: a hand-over written by another process is not taken by takeHanded, and does not stay for grandchildren

Found in the audit of 2026-11-28 (round 20261128-172831-5a28, fable and sol, reading item 3pbobp's uncommitted diff; check against what that item integrates). The new constructor returns early for a variable another pid wrote and leaves it in the environment, so grandchildren inherit it, and `take_handed` parses it without the pid check, so a later `takeHanded` adopts another process's terminal state.
Fix: decide whether `takeHanded` refuses a foreign pid (a zero pid stays accepted for older predecessors) and whether the constructor unsets such a variable. Changes the contract 3pbobp states.
Check: `lake test`, events only.

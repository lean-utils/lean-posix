lean-posix: publish main with its breaking changes, after the consumers' adaptations are verified

Question: how should the unpublished commits on main, which hold breaking changes, be published?
Options: once, after the queued breaking items land and rr2's and lean-tui's adaptations pass their checks | push main now without any pin tag | push main and a pin tag now, without the consumer check Rule 6 asks for

Holds the merged items pye4nf (push for wd54aa), cl4upm (push for 3pbobp), c6yafn (nmze72) and 426fnd (fqhwlg). The coordinator and the models recommend the first option (round 20261129-000501-655d, sol, hydrogen and fable). lean-posix has no entry in the owner's rr2 registry, so no standing approval covers a push.

Earlier ruling, 2026-11-28, in items wd54aa and 3pbobp: after each is integrated, push `main` (fast-forward only) and its `pin/<sha12>` tag to origin once the checks pass on that head and the outgoing diff is reviewed for secrets; no force-push. It did not cover the breaking changes integrated after it.

Breaking results already on main: `dupPrivate : IO (Except UInt32 UInt32)` and `dup2 : IO (Except UInt32 Unit)` (nmze72); `watchSession` takes `dir : Option UInt32` and gives `IO (Except UInt32 SessionWatch)`, `kqOpen : IO (Except UInt32 UInt32)`, `kqSetup : IO (Except UInt32 Unit)` (fqhwlg). Queued items that change contracts: 4uft6y, nfixjs, izq5r3, zszqle, jr7cxd, jkzky7, gcygzj.

Seen with `git grep` on 2026-11-28: callers of the changed results in rr2 (at 044928815d44: `Rr2/Agent.lean`, `Rr2/Run.lean`, `Rr2/Viewer/Driver.lean`, tests) and `kqSetup` in lean-tui (at 5d4fdd54f57a, `Tui/Term.lean:59`); none in ffprogress. `Rr2/Agent.lean:2296` relies on a thrown error from `dupPrivate`, and `Rr2/Agent.lean:1020` calls `kqOpen` in a `try` that the new `.error` does not reach.

Steps for the first option: on the integrated candidate run `lake build` and `lake test`, review `git diff origin/main..main` for secrets, verify the consumers against it, then tag `pin/<sha12>` and push the tag and `main` fast-forward only. The consumers' adaptations are items in their own repositories.

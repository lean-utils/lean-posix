lean-posix: publish main with its breaking changes, after the consumers' adaptations are verified

Decided by user 2026-11-28: once, after the queued breaking items land and rr2's and lean-tui's adaptations pass their checks. Not chosen: push main now without any pin tag | push main and a pin tag now, without the consumer check Rule 6 asks for.

Holds the merged items pye4nf (push for wd54aa), cl4upm (push for 3pbobp), c6yafn (nmze72) and 426fnd (fqhwlg). The coordinator and the models recommend the first option (round 20261129-000501-655d, sol, hydrogen and fable). lean-posix has no entry in the owner's rr2 registry, so no standing approval covers a push.

Earlier ruling, 2026-11-28, in items wd54aa and 3pbobp: after each is integrated, push `main` (fast-forward only) and its `pin/<sha12>` tag to origin once the checks pass on that head and the outgoing diff is reviewed for secrets; no force-push. It did not cover the breaking changes integrated after it.

Breaking results already on main: `dupPrivate : IO (Except UInt32 UInt32)` and `dup2 : IO (Except UInt32 Unit)` (nmze72); `watchSession` takes `dir : Option UInt32` and gives `IO (Except UInt32 SessionWatch)`, `kqOpen : IO (Except UInt32 UInt32)`, `kqSetup : IO (Except UInt32 Unit)` (fqhwlg). Queued items that change contracts: 4uft6y, nfixjs, izq5r3, zszqle, jr7cxd, jkzky7, gcygzj.

Seen with `git grep` on 2026-11-28: callers of the changed results in rr2 (at 044928815d44: `Rr2/Agent.lean`, `Rr2/Run.lean`, `Rr2/Viewer/Driver.lean`, tests) and `kqSetup` in lean-tui (at 5d4fdd54f57a, `Tui/Term.lean:59`); none in ffprogress. `Rr2/Agent.lean:2296` relies on a thrown error from `dupPrivate`, and `Rr2/Agent.lean:1020` calls `kqOpen` in a `try` that the new `.error` does not reach.

Steps for the first option: on the integrated candidate run `lake build` and `lake test`, review `git diff origin/main..main` for secrets, verify the consumers against it, then tag `pin/<sha12>` and push the tag and `main` fast-forward only. The consumers' adaptations are items in their own repositories.

Queue review of 2026-11-29 (round 20261129-013607-b62b, sol, hydrogen, fable), with item ke4lq5 merged here: the list of breaks above is incomplete. Before publishing, inventory signatures and behaviour from the last public pin to the candidate, including `nextEvent` (4uft6y; rr2's callers include its tests), `trySpawn`'s SIGPIPE and SIGTSTP defaults (mnbhzw), `killSession`'s `refused` (ybs2ri) and the terminal changes; build and test rr2, lean-tui and ffprogress on that exact commit from a clean build.

Item ke4lq5's text: `git log --diff-filter=D -p -- issues/ke4lq5.md`.

Also a break to adapt: item 3mtykk hides `ExitWatch`'s descriptor and constructor.

Decided by user 2026-11-29: publish now, replacing the ruling of 2026-11-28 above: after `lake build`, `lake test` and a secret scan on the head, push `main` and tag `pin/<sha12>`, without waiting for the other queued breaking items; consumers stay on their old pins and their adaptations are not verified first. Not chosen: verify rr2 and lean-tui first | follow the earlier ruling | nothing for now.

Ordered by user 2026-11-29, after the decision above: first a full code audit with the models; push and tag only after it.

Audit done 2026-11-29 on d5a7c1f (consult rounds 20261129-065336-88ef, 20261129-065337-71f9, 20261129-065337-650a, 20261129-065338-75eb, 20261129-065338-59c0). The allocation overflow in `read` and `termRead` that two models gave as a blocker was refuted by a probe (the runtime panics). New findings: items yn3kcg, 4drocr, 5zemt5, ztty7u.

Decided by user 2026-11-29: publish 8c55362cad3b now, with fm6pjj, bntbig and the new findings still in it; later pins carry the fixes. Not chosen: fix the hangs first | fix all five items first.

Published 2026-11-29: `main` fast-forward from 847dfca to 8c55362cad3b6b19e6d65b305532c015aa6f48f5, with the annotated tag `pin/8c55362cad3b`, checked on the remote in its peeled form. lake build and lake test PASS; consumer lean-zio PASS (runner 40ef69ad01b2, e2e7c2d with only the dependency source changed). Pushed by hand: lean-posix is not in rr2's registry. Secret scan of the outgoing patches by patterns: no secret.

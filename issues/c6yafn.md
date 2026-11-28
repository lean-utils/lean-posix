lean-posix: publish nmze72's breaking dupPrivate and dup2 change, paired with rr2's adaptation

Question: how should nmze72's breaking change reach rr2, which has to adapt its code before it can pin it?
Options: queue an rr2 item that adapts its calls and verifies the integrated candidate, then tag and push | wait for the other audit items (fqhwlg, hnqfnr, qf3j2y) and publish and adapt them all at once

After nmze72, `Posix.dupPrivate` is `IO (Except UInt32 UInt32)` and `Posix.dup2`
is `IO (Except UInt32 Unit)`; before, `IO UInt32` and `IO Unit`. Publication is
gated: it is outward, and the rr2 item is in another repository's queue. By the
policy (Rule 6, libraries and their consumers) the tag `pin/<sha12>` goes on a
candidate only after the consumer's checks passed against it, and rr2 integrates
pin and adaptation in one commit. cl4upm and pye4nf push `main` and a tag
without this consumer check; a push of a head that holds nmze72 publishes it too.

Seen in rr2 at 044928815d44 (`git grep -nE 'Posix\.(dupPrivate|dup2)' -- '*.lean'`):

    Rr2/Agent.lean:365:to a close-on-exec copy (`Posix.dupPrivate`), so `PROGRAM` never holds it.
    Rr2/Agent.lean:377:    let status ← Posix.dupPrivate n.toUInt32
    Rr2/Agent.lean:2298:      let p ← Posix.dupPrivate fd
    Rr2/Run.lean:869:  Posix.dup2 (← Posix.handleFd null) 1
    Tests/Limits.lean:118:    let w ← Posix.dupPrivate inW
    Tests/StandIn.lean:369:      Posix.dup2 1 2
    Tests/StandIn.lean:1114:      Posix.dup2 1 2
    Tests/StandIn.lean:1164:    Posix.dup2 w Proc.notifierHeldFd

`Rr2/Agent.lean:2296` relies on a thrown error from `dupPrivate` (`catch e`),
which the binding never threw: the new `.error` is what that branch needs.
No `dupPrivate` or `dup2` in the `*.lean` files of ffprogress (d4b1ab6703d8) and
lean-tui (0bb5309869ff) (`git grep -cE '\b(dupPrivate|dup2)\b' -- '*.lean'`, no
output); no checkout of rr was found at `~/personal_projects/rr`.

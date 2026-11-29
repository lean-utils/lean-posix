lean-posix: AuditToken's retry recipe can give up on, or never end for, a child that execs

Question: should AuditToken's recipe for an unreaped child keep the two limits it states, or change?
Options: accept both limits as stated | recommend `kill` by pid for an unreaped child when the token gives EPERM twice or keeps being ESRCH

The doc comment of `AuditToken` (`Posix/Process.lean`, commit acfbdef of item dl6pfd) states both limits. Two EPERM in a row from one token end the recipe, so a caller would give up on a child it may signal; this was not seen for an execing child and is not ruled out (`docs/decisions/0007-kill-session-by-token.md`: in 10 cases of 10 the second send said ESRCH). A child that execs without a pause can keep the recipe's retries going, since each ESRCH or lookup EAGAIN is followed by another call and the recipe has no bound; read in the recipe's text (consult round 20261129-013836-4f19), not reproduced. An unreaped child keeps its pid, so by that doc `kill` by pid reaches it; whether a signal by pid sent during an exec always reaches the new program was not measured. The item `alityj` accepts the like limit of `killSession` (hrvtk6), not these of the recipe. Verify: read the last paragraph of `AuditToken`'s doc comment.

Premise checked at commit acfbdef: the comment's own words, "A child that execs without a pause can keep it going. Two EPERM in a row from one token of an execing child were not seen and are not ruled out".

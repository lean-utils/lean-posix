lean-posix: one wait does not reap a child that called PT_TRACE_ME

Question: what becomes of this proposal?
Options: drop it and keep the documented behaviour | keep it as a proposal

Was asked: should one `waitOutcome` or `waitpid` call reap a child that called PT_TRACE_ME?
Offered: keep the documented behaviour | wait a second time inside the call and give the exit once it is reaped

Seen in item fm6pjj on macOS 27.2: the exit of a child that called PT_TRACE_ME is given to two waits of its parent, and only the second reaps it. This held for a child that stopped and was continued, and for one that never stopped (a standalone C probe with fork and waitpid: two waits succeed, the third gives ECHILD). A signal's end was not tried to completion.

So a caller that waits once, through `waitpid` or `waitOutcome`, leaves such a child unreaped until it waits again or exits. The doc comment of `waitOutcome` (`Posix/Spawn.lean`) says so, and the section `traced` of `Tests/Main.lean` asserts it (`lake test`, check "macOS gives a traced child's exit to a second wait too, which reaps it").

A second wait inside the call would change what the call returns on and leaves behind (a public contract). A child cannot be told apart from an untraced one by the first report alone, and a second wait on an untraced child gives ECHILD; the cause in the kernel was not checked against XNU's source.

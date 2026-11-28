lean-posix: installHandlers unblocks signals a program blocked on purpose

Question: which signals should installHandlers unblock in the calling thread?
Options: only those the hand-over blocked, carried in the wire | the whole held set, as now | none, since the constructor already unblocks after a hand-over

Item 3pbobp's text says `installHandlers` unblocks the set, and it does
(`install` in `c/term.c`), in every program, handed over or not. Both models of
round 20261128-170609-8add objected: a program that blocks SIGUSR1 for `sigwait`
and calls `installHandlers` has it unblocked, and it then ends the process.
Changing it changes `TermOp`'s contract.

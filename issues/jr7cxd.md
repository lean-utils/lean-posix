lean-posix: installHandlers unblocks signals a program blocked on purpose

Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): `installHandlers` unblocks nothing, since the constructor already unblocks after a hand-over. Do izq5r3 first. Not chosen: unblocking only what the hand-over blocked; the whole held set, as now.

Item 3pbobp's text says `installHandlers` unblocks the set, and it does
(`install` in `c/term.c`), in every program, handed over or not. Both models of
round 20261128-170609-8add objected: a program that blocks SIGUSR1 for `sigwait`
and calls `installHandlers` has it unblocked, and it then ends the process.
Changing it changes `TermOp`'s contract.

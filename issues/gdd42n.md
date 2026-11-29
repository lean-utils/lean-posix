lean-posix: delete the theorem TermOp.code_no_signal, which guards nothing

Question: what becomes of this proposal?
Options: drop it and keep the theorem and the assertion | keep it as a proposal

Was asked: should the private theorem `TermOp.code_no_signal` and `_Static_assert(NSIG == 32)` be deleted?
Offered: delete both and the matching clause of AGENTS.project.md | keep them

Finding A6 of the code audit of 2026-11-29, the part of item umtuc6 its run left out: removing a theorem touches "theorem statements", which AGENTS.project.md and the owner-gated list leave to the owner, and the item asked to check that rule first.

Checked at commit 33f8782 (`grep -n 'code_no_signal\|no signal' Posix/Term.lean AGENTS.project.md c/term.c`):

    Posix/Term.lean:268:private theorem TermOp.code_no_signal (op : TermOp) : ¬ (1 ≤ op.code ∧ op.code ≤ 31) := by
    AGENTS.project.md:166:  to the module, with theorems that they are distinct and no signal's),

The assertion is in `c/term.c`, above `lean_posix_term_ctl` (`_Static_assert(NSIG == 32, "signal numbers are 1 to 31")`), with a comment saying the theorem counts on it. `termCtlRaw` and `TermOp.code` are private, a signal reaches only `handler`, and the C gives 1 for a number no op encodes, so no dispatch depends on the ops' numbers differing from signal numbers. `TermOp.code_injective` stays. The theorem came with commit 9e5dff0 (item gaqolj).

Check: `lake test`.

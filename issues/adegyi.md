lean-posix: a signal a Lean program blocks in main still ends it through the first thread after installHandlers

Question: should a Lean program that blocks an ending signal, to take it by `sigwait`, get a way in lean-posix to keep a signal sent to the process from ending it?
Options: no, keep it as the documented limit | add a way to block signals in every thread before Lean's runtime starts | let `installHandlers` be told which signals to leave to the program

Seen in item jr7cxd (commit 7d87a3b on rr2/jr7cxd, round 20261129-010339-34ab).
`installHandlers` no longer changes a mask, but a block made in `main` covers
that thread and those it makes after. Lean's first thread waits with the mask the
program started with, and may be given a signal sent to the process
(`docs/decisions/0004-hand-over-signals.md`, "Context": a SIGTERM blocked only in
the calling thread ran its handler on the first thread, macOS 27,
nightly-2026-11-19). The doc comment of `TermOp.installHandlers` in
`Posix/Term.lean` states this. Not reproduced here with `sigwait` itself; the
test added by jr7cxd reads the calling thread's mask only.

The second and third options are new public interfaces and need the owner's
approval. Under the third, a signal left at its default still ends the process,
with the terminal not restored, so by itself it does not meet the aim.

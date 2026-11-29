# One `termCtl` call at a time

## Context

`lean_posix_term_ctl`'s ops (`c/term.c`) read and write state held once per
process: in statics, the saved terminal, the "entered" and "handed" flags, the
mouse mode, `posted` (the descriptor of the kqueue that records signals) and
`caught[]` (the signals it records); and, in `reenter`, SIGTTOU's disposition.
Nothing ordered two threads calling `termCtl` at once: `takeHanded` could pass
its check while an `enter` then wrote the saved terminal, and copy over it with
the handler able to read it (item xw3g5g).

## Decision

The user's, 2026-11-29 (consult round 20261129-021553-b066): serialise by a
static mutex in `c/term.c`, taken only around the dispatch in
`lean_posix_term_ctl`; it covers `posted` and `caught[]` too. No signal path
takes it, and no interface or return value changes. Tested with two threads
under `-fsanitize=thread` where that works, while the job that sends SIGTERM to a
`reenter` stopped in the background keeps ending by the signal. So the mutex does
not hold off an ending signal's handler; that the stopped job ends is checked by
that job (`term-ttou`, `Tests/term_job.c`).

The run's choice: the ThreadSanitizer test (`Tests/term_threads.c`) is part of
`lake test`, built with the clang `xcrun --find clang` finds, as the Lean
toolchain's has no ThreadSanitizer runtime. Where that clang cannot build it,
`lake test` fails; the test is not skipped. This takes "where that works" as: on
the one platform the library supports, with a build requirement it already has
(Xcode or the Command Line Tools).

## Alternatives

- A busy flag: not chosen by the user.
- A documented rule only: not chosen by the user.

## Consequences

A call waits while another holds the mutex, one blocked in a write the terminal
does not accept included, so a `leave` on another thread does not restore the
terminal or end those writes meanwhile (`termCtl`'s doc comment). The mutex
orders no signal handler, `execResume` or the constructor against a call. `lake
test` needs a clang with ThreadSanitizer from `xcrun`.

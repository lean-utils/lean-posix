# 0003: `reenter` keeps the kernel's stop and checks sent signals before each change of mode

Date: 2026-11-28 (item wd54aa)

## Context

The settled design (rr2's item icsium; consult rounds 20261128-155702-ebc2 and
20261128-161002-996d): `termCtl (.reenter mouse)` sets raw mode with
`tcsetattr`, SIGTTOU at its default, so in the background the kernel stops the
process until the next `fg`, EINTR retried. Acceptance also requires that
SIGTERM to a stopped background job ends it by SIGTERM, the screen left.

Observed on macOS 27, with `Tests/term_job.c`:

- A Lean program's `main` runs on a thread of its own (`lean_run_main`), so a
  signal sent to the process need not reach the thread that is in `reenter`.
- With a plain retry loop, SIGTERM and SIGCONT to the stopped job left it stopped
  by SIGTTOU again: the retry's `tcsetattr` stopped it before the signal's
  handler ended the process.
- A background `tcsetattr` that stopped the process gives EINTR to its caller
  when the process is continued (a probe that exited at EINTR); the kernel does
  not restart it by itself.

## Options

- A: `reenter` stops itself (`raise(SIGTTOU)`) after checking the foreground, and
  reads a kqueue that records ending signals and SIGCONT.
- B: the plain retry loop; ending a stopped background job then takes a second
  continue.
- C: block SIGTERM in every thread but the loop's, set up before Lean starts a
  thread.
- A, simplified: the kernel's stop inside `tcsetattr` stays; before each call a
  kqueue that records ending signals as they are sent is read, and one that ends
  the process ends it there.

## Choice

A, simplified. It is the settled design plus the check between retries: the stop
is the kernel's (of the whole process group), EIO for an orphaned group is the
kernel's, and no thread's mask is touched outside `reenter`.

## Votes

Round 20261128-164134-81c2, asked with A as implemented then:

- fable: A, with the check inside the retry loop, and A, simplified, if a probe
  confirmed the EINTR return (it did).
- sol: C. Its reason, avoiding the race between `reenter`'s own foreground check
  and its own stop, does not apply to the simplified loop, which has neither. C
  needs every executable to set a signal mask before the Lean runtime starts,
  which the library cannot do after the fact.

## Limits

Stated in `TermOp`'s doc comment: a signal sent between the check and a change of
mode that stops the process, a kqueue that could not be made, and a stop inside
another call on the terminal leave the process stopped until it is continued
once more. A signal handled on another thread while `reenter` (or `enter`)
changes the mode or writes may end the process with the terminal raw.

## Which signals the kqueue records (2026-11-29, item gcygzj)

Decided by the coordinator and the models (round 20261129-000501-655d): only
the signals that got the handler, updated at each `installHandlers`. The kernel
records an ignored signal too, so a SIGPIPE raised while Lean had it ignored
ended the process at a `reenter` after `defaultPipe`. Not chosen: keeping that
as a documented limit. A signal left at its default without the handler is no
longer recorded: it is left to the kernel, and the check between retries does
not cover it. Undone by reverting the commit that adds this section.

## Undo

Revert the commit that adds this file.

# 0022: the handler sets the default after the restore, not as the signal arrives

Date: 2026-11-29 (item oobgwq)

## Context

`handler` (`c/term.c`) was installed with SA_RESETHAND, so from the signal's
delivery its action was the default (but for SIGILL and SIGTRAP, which macOS does
not reset): the same signal sent again before `leave`
had put the mode back ended the process with the terminal raw
(`0012-restore-before-write.md` left this). Reproduced before the change
(`signal-in-restore` in `Tests/term_job.c`).

## Decision

No SA_RESETHAND. `handler`'s `signal(sig, SIG_DFL)` comes between the restore of
the mode and the write (`leave`), so a resend before the restore restores again,
and a resend or a SIGPIPE during the write ends the process with the mode put
back. Decided by the user (round 20261129-021553-b066).

The handler also keeps a `signal(sig, SIG_DFL)` right before `raise`: with no
screen to leave nothing else sets the default (`term-not-entered`), and it undoes
a `forward` that `execResume` installed before it, as the one call there did
before.

## Alternatives

Dropping the flag alone, which recurses on a broken pipe; keeping the limit
(round 20261129-021553-b066).

## Consequences

The signal sent again before the default is set runs the handler again, nested on
the same alternate stack when the same thread is given it. A fault inside the
handler before then runs it again instead of ending the process at once. Nothing
bounds the nesting but the time between a delivery and the default being set: a
fault that recurs, or the signal repeated without pause, can overflow the
alternate stack, and the process may then end by another signal. The stack
`ensure_altstack` gives a thread is `malloc`ed, with no guard page, so an overflow
may instead, or first, write over other memory.

Measured on macOS 27 arm64 by a diagnostic loop, not a test: a pty job in the full
screen, sent SIGTERM by `kill` without pause until it ended, 100 runs of each.

| `c/term.c` | ended by SIGTERM, mode back | ended by SIGTERM, raw | ended by SIGILL, mode back | ended by SIGILL, raw |
| --- | --- | --- | --- | --- |
| with SA_RESETHAND | 12 | 88 | 0 | 0 |
| this change | 63 | 0 | 28 | 9 |

## Undo

Revert the commit that adds this file.

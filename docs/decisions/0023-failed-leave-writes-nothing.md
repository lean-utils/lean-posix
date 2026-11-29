# 0023: a `leave` whose restore fails writes nothing

Date: 2026-11-29 (item hvhja4)

## Context

`leave` (`c/term.c`) wrote what leaves the screen also when its restore of the
mode failed (`0011-leave-keeps-on-failure.md`). The terminal was then on the
main screen, raw, while the full screen counted as entered: `handOver` gave 0
and a successor drew on the main screen, and the next successful `leave` or
handler wrote the sequence a second time. The successor's case was found by
reading the source; the `leave-refused` jobs of `Tests/term_job.c`, one of which
hands such a screen over, now require that a refused `leave` writes nothing.

## Decision

An explicit `termCtl .leave` whose restore fails writes nothing, gives the errno
and keeps the terminal as found. The paths that end the process (the handler, the
`reenter` that ends it for a recorded signal, `execResume` ending it for a handler
on another thread) still write what leaves the screen. Decided by the user (round
20261129-021553-b066).

## Alternatives

Keeping the write (round 20261129-021553-b066).

## Consequences

After a failed `leave` the screen and its count agree, so a hand-over passes on a
screen that is entered. A caller that ignores the errno and ends with no signal
now leaves the terminal in the full screen, its mode not put back. That needs no
fault of the terminal: a `leave` in the background that SIGTTOU stops fails with
EINTR once continued, so the caller has to call it again. An ending path that
writes after a failed restore and does not end the process (another thread having
changed the signal) still leaves the screen counted as entered although it has
been left.

## Undo

Revert the commit that adds this file.

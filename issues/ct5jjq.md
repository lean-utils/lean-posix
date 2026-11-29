term: an ending path that does not end the process after a refused restore leaves a left screen counted as entered

Question: what becomes of this proposal?
Options: drop it and keep the documented behaviour | keep it as a proposal

Was asked: should the handler, `end_if_sent` and `execResume`'s ending branch keep this state when their signal does not end the process after a refused restore?
Offered: keep it, documented in docs/decisions/0023 | mark the screen not entered once what leaves it is written (loses a later restore of the saved mode) | have them take the screen again

Seen in item hvhja4 (round 20261129-123036-7bbe, fable), read from the source, not run. `c/term.c`, `leave` with `last` set: when `tcsetattr` fails it writes the leave sequence and keeps `on` set. If the following `raise` returns (another thread changed that signal's action meanwhile; `handler`, `end_if_sent`), the process goes on with the screen left but counted as entered: `handOver` gives 0, and a later successful `leave` or handler writes the sequence again. Needs both a refused restore and that race.
Check: a job of `Tests/term_job.c` with `LEAN_POSIX_TEST_REFUSE_COOKED` and `LEAN_POSIX_TEST_LEAVE_IN_WRITE`, which makes the `raise` do nothing.
